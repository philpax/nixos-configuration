# GPU transcription sidecar for AudioMuse-AI's lyrics pipeline: fills its
# external-lyrics-API slot so its internal CPU-bound Whisper decoder never
# runs. See services/whisper-lyrics/server.py for the protocol.
#
# The GPU work runs in a worker subprocess that is spawned on demand and
# reaped when idle, so the unit sits at zero VRAM between transcriptions.
#
# The model (~1.6GB) is downloaded from HuggingFace into the state dir on the
# first request, which therefore needs network and a few minutes.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  secrets = import ../secrets/audiomuse.nix;

  ctranslate2Cuda = pkgs.ctranslate2.override {
    withCUDA = true;
    withCuDNN = true;
  };
  pyEnv = pkgs.python3.withPackages (ps: [
    (ps.faster-whisper.override {
      ctranslate2 = ps.ctranslate2.override { ctranslate2-cpp = ctranslate2Cuda; };
    })
  ]);
in
{
  options.redline.whisperLyrics.port = lib.mkOption {
    type = lib.types.port;
    default = 8801;
    readOnly = true;
    description = "Port the lyrics transcription sidecar listens on; the audiomuse containers call it via host.containers.internal.";
  };

  config = {
    systemd.services.whisper-lyrics = {
      description = "faster-whisper lyrics transcription service";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];
      environment = {
        NAVIDROME_URL = "http://127.0.0.1:${toString config.services.navidrome.settings.Port}";
        NAVIDROME_USER = "audiomuse";
        NAVIDROME_PASSWORD = secrets.navidromePassword;
        API_KEY = secrets.lyricsApiKey;
        WHISPER_MODEL = "large-v3-turbo";
        PORT = toString config.redline.whisperLyrics.port;
        # Kill the GPU worker after five idle minutes, so the service holds no
        # VRAM between bursts; the next request respawns it (~2s model load).
        IDLE_TIMEOUT = "300";
        # GPU 1: audiomuse's own containers pin GPU 0 (flask) and alternate
        # workers; transcription is bursty and coexists fine with ComfyUI.
        CUDA_VISIBLE_DEVICES = "1";
        HF_HOME = "/var/lib/whisper-lyrics/hf";
        # libcuda (the driver stub) lives outside the nix store on NixOS.
        LD_LIBRARY_PATH = "/run/opengl-driver/lib";
      };
      serviceConfig = {
        ExecStart = "${pyEnv}/bin/python ${./whisper-lyrics/server.py}";
        DynamicUser = true;
        StateDirectory = "whisper-lyrics";
        Restart = "on-failure";
        RestartSec = 10;
        # The worker is a child process; stopping the unit takes the whole
        # cgroup, and a transcription in flight can hold it briefly.
        TimeoutStopSec = "2m";
      };
    };

    # Reached by the audiomuse containers via host.containers.internal, which
    # traverses the host firewall; the API key gates actual use.
    networking.firewall.allowedTCPPorts = [ config.redline.whisperLyrics.port ];
  };
}
