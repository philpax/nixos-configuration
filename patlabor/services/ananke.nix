# Runs under the interactive user rather than redline's dedicated `ai` user: patlabor is a personal
# laptop. The dGPU has to be in Hybrid mode (`gfx perf`) for Ananke to start Basalt; the boot
# policy leaves it Integrated.
{ config, pkgs, ... }:

let
  ai = import ../../common/ai-inference/lib { inherit pkgs; };
  models = "${config.users.users.${config.mainUser}.home}/ai";

  # Only Qwen4-35B-A3B is served here, so leave Inkling 2 out of the image build.
  basalt = import ../../common/ai-inference/lib/basalt.nix {
    inherit config pkgs ai;
    models = "qwen4exp";
  };
  mkBasalt = basalt.mkModel "${models}/basalt";

  # Qwen4-35B-A3B on the 12 GB card. NVFP4 KV keeps the pool small enough to
  # start with a 300 MiB VRAM reserve (Basalt's lowered reserve for cards with
  # few expert slots). The pool grows with the conversation and shrinks the GPU
  # expert cache as it fills; the experts that do not fit stay in pinned host
  # RAM. The three entries trade per-session context for concurrency.
  qwen4 =
    variant:
    mkBasalt (
      {
        model = "qwen4-35b-a3b";
        quant = "nvfp4";
        pack = "Qwen4-35B-A3B-NVFP4.basalt";
        upstreamModel = "qwen4-35b-a3b";
        kv = "nvfp4";
        vision = "dynamic";
        runtime = null;
        drafter = "dflash2";
        perGpuMib = 11200;
        vramReserveMib = 300;
        client.class = "large";
      }
      // variant
    );
in
{
  services.ananke.user = config.mainUser;

  ai.containerImages = [ basalt.image ];

  ai.ananke.models = [
    (qwen4 {
      context = 1048576;
      c = 1;
    })
    (qwen4 {
      context = 524288;
      c = 2;
    })
    (qwen4 {
      context = 262144;
      c = 4;
    })
  ];
}
