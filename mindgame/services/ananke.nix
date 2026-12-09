# Runs under the interactive user rather than redline's dedicated `ai`
# user — mindgame is a personal desktop.
#
# Every service runs its workload in a container ananke drives itself
# (`[service.container]`): ananke creates, starts, follows logs, reads the
# exit status, signals, removes, and reconciles leftovers on restart.
{ config, pkgs, ... }:

let
  lib = pkgs.lib;
  anankeLib = import ../../common-all/ananke-lib.nix { inherit lib; };
  inherit (anankeLib) flagArgs roMount;
  ninferAll = import ../../common-all/ninfer-all.nix { inherit pkgs; };
  inherit (import ../../common-all/container-images.nix { inherit pkgs lib; })
    mkSourceImage mkImageService;

  home = config.users.users.${config.mainUser}.home;
  anankeDir = "${home}/programming/ananke";

  ggufDir = "${home}/ai/gguf";

  # Where ninfer's artifacts land inside the container.
  artifactsIn = "/artifacts";

  images = {
    # iamwavecut/ninfer-all, the line that carries the `gguf_blocks_v1`
    # loader GGUF-repackaged artifacts (the Swift GSQ-RCO series) need.
    # Upstream ninfer cannot load those. The Ryan-gsq fork the Swift card
    # names also can, but predates the fix for creating its cuBLAS handle
    # under graph capture, so wide verify graphs fail at startup there.
    #
    # Its Dockerfile builds every supported architecture by default; only the
    # 5090's is needed. The entrypoint selects the build and takes `serve`
    # rather than the binary's name. The revision is shared with redline via
    # common-all/ninfer-all.nix.
    ninferAll = mkSourceImage {
      name = "ninfer-all";
      src = ninferAll.source;
      buildArgs = { ARCHS = "120a"; };
    } // { serveCommand = [ "serve" ]; };

    # Basalt, a Strata fork that serves Qwen3.8-Flash-Next and Inkling 2
    # Mini on Blackwell with the experts the GPU does not hold in pinned RAM.
    # It ships a Dockerfile now, but ours stays: it drops the CUDA
    # forward-compatibility libraries that break CUDA on GeForce cards and
    # keeps `bin/basalt` as the entrypoint the services' argv assumes.
    #
    # 0.7.0 removes fixed parallel slots in favor of continuous batching;
    # max-running caps concurrent requests while each keeps its full context.
    basalt = mkSourceImage {
      name = "basalt";
      # Pinned 2026-12-09 (master a26a40e8): carries #1864 — "no early DFlash 2
      # commit with rotated K/V", fixing q4_0/nvfp4 KV stalling on the first
      # request, which the nvfp4-KV qwen4 variants hit as a stall-watchdog
      # crash loop ("engine exited code 70") on fresh starts.
      src = pkgs.runCommand "basalt-context" {
        src = pkgs.fetchFromGitHub {
          owner = "jesdga95";
          repo = "basalt";
          rev = "a26a40e8b6ada83f375556c59f328935cac219a8";
          hash = "sha256-ZNROq/Bxq5eqV4i12AJ75+wy41TJR3C0i3i9d7m3jJ8=";
        };
      } ''
        cp -r $src $out
        chmod u+w $out
        rm -f $out/Dockerfile
        cp ${./basalt.Dockerfile} $out/Dockerfile
      '';
    };
  };

  basaltIn = "/models";

  # The model roster, hoisted so both `mkAnankeConfig` (below) and
  # `clientModels` (further below) can reference it.
  mkNinfer =
    { model, quant, context, c, kv ? "int8", artifact, upstreamModel
    , spec ? "none", draftTokens ? 3, vision ? false
    , perGpuMib ? 26500, vramGb ? null
    , kvCapacity ? null
    , extraFlags ? { }
    , modelId ? null
    , extra ? null
    }:
    let
      name = anankeLib.ninferName { inherit model quant context c kv spec draftTokens extra; };
      # reserve_gb is bookkeeping while placement_override pins the GPU; derive
      # it so it can never sit below the pin.
      reserveGb = if vramGb != null then vramGb else (perGpuMib + 1023) / 1024;
    in
    {
      kind = "ninfer";
      inherit name artifact;
      upstreamModel = upstreamModel;
      vramGb = reserveGb;
      perGpuMib = perGpuMib;
      maxContext = context;
      spec = spec;
      draftTokens = draftTokens;
      vision = vision;
      extraFlags = extraFlags;
      description = name;
      client = anankeLib.mkClient { };
    }
    // lib.optionalAttrs (c != 1) { maxConcurrency = c; }
    // lib.optionalAttrs (kvCapacity != null) { inherit kvCapacity; }
    // lib.optionalAttrs (kv != "int8") { kvDtype = kv; }
    // lib.optionalAttrs (modelId != null) { inherit modelId; };

  mkBasalt =
    { model, quant, context, c, pack, upstreamModel
    , kv ? "int8"
    , vision ? false
    , perGpuMib ? 26500
    , vramGb ? null
    , vramReserveMib ? 1800
    , runtimeName ? "basalt"
    , extra ? null
    , client ? { }
    }:
    let
      name = anankeLib.serviceName {
        inherit model quant c context;
        runtime = runtimeName;
        kv = anankeLib.kvLabel kv;
        inherit extra;
      };
      # See mkNinfer: reserve_gb derived from the pin unless given explicitly.
      reserveGb = if vramGb != null then vramGb else (perGpuMib + 1023) / 1024;
    in
    {
      kind = "basalt";
      inherit name pack;
      upstreamModel = upstreamModel;
      vramGb = reserveGb;
      perGpuMib = perGpuMib;
      maxContext = context;
      maxRunning = c;
      kv = kv;
      vision = vision;
      vramReserveMib = vramReserveMib;
      description = name;
      client = anankeLib.mkClient client;
    };

  # Qwen3.8-27B NVFP4 and its Swift/Inkling siblings on GPU 0.
  qwen3827Base = {
    model = "qwen3.8-27b"; quant = "nvfp4";
    artifact = "qwen3_8_27b_nvfp4.ninfer"; upstreamModel = "qwen3.8-27b";
    spec = "mtp";
  };
  qwen3827Variants = [
    { context = 180224; c = 1; perGpuMib = 28200; }
    # 3 lanes x 50,000 fills the 150,000-token KV pool exactly — the pool that
    # passes ninfer's startup capacity check with the desktop holding VRAM
    # (180,224 failed at every lane count tried).
    { context = 50000; c = 3; kvCapacity = 150000; perGpuMib = 28200; }
    { context = 122880; c = 1; vision = true; extra = "vision"; perGpuMib = 26200; }
  ];
  qwen3827Models = map (v: mkNinfer (qwen3827Base // v)) qwen3827Variants;

  swiftNinfer = mkNinfer {
    model = "swift-1.5-qwen3.8-27b"; quant = "iq3s"; context = 45056; c = 8;
    kv = "rk8v4"; artifact = "swift15_iq3s_mtp.ninfer";
    upstreamModel = "swift-1.5-qwen3.8-27b-gsq-rco-iq3s";
    kvCapacity = 360448; extraFlags = { "--gdn-state-fp16" = true; };
    perGpuMib = 24600;
    spec = "mtp";
  };
  inklingNinfer = mkNinfer {
    model = "inkling-2-mini"; quant = "iq4xs"; context = 114688; c = 8;
    kv = "rk4v4"; artifact = ninferAll.inkling2Mini.artifact;
    upstreamModel = "inkling-2-mini"; modelId = "inkling-2-mini";
    kvCapacity = 917504; perGpuMib = 28200;
  };
  ninferModels = qwen3827Models ++ [ swiftNinfer inklingNinfer ];

  # Basalt keeps the experts the card cannot hold in pinned RAM; maxRunning
  # caps concurrent requests while each keeps its full context.
  qwen38fnBase = {
    model = "qwen3.8-flash-next"; quant = "iq3s";
    pack = "Qwen3.8-FN-GSQ-RCO-IQ3_S.basalt";
    upstreamModel = "qwen3.8-flash-next-iq3s";
  };
  qwen38fnVariants = [
    { context = 45056; c = 6; perGpuMib = 26400; }
    { context = 33792; c = 8; perGpuMib = 27800; }
  ];
  qwen38fnModels = map (v: mkBasalt (qwen38fnBase // v)) qwen38fnVariants;

  swiftFn = mkBasalt {
    model = "swift-1.5-flash-next"; quant = "iq3s"; context = 98304; c = 3;
    pack = "Swift-1.5-FN-GSQ-RCO-IQ3_S.basalt";
    upstreamModel = "swift-1.5-flash-next-iq3s";
    perGpuMib = 26300;
  };
  inklingQ8 = mkBasalt {
    model = "inkling-2-mini"; quant = "q8"; context = 262144; c = 1;
    pack = "Inkling-2-Mini-NVFP4-q8.basalt"; upstreamModel = "inkling-2-mini";
    kv = "fp8"; vision = "dynamic"; extra = "vision";
    perGpuMib = 23000;
  };

  # The useful operating range is 1-4 streams; aggregate decode plateaus
  # around four lanes while lower concurrency keeps per-stream speed high.
  qwen4Base = {
    model = "qwen4-35b-a3b"; quant = "nvfp4";
    pack = "Qwen4-35B-A3B-NVFP4.basalt"; upstreamModel = "qwen4-35b-a3b";
    vision = "dynamic";
    runtimeName = null; client = { class = "large"; };
  };
  # Pledges are round(measured peak + 500, 100) MiB; mkNinfer/mkBasalt derive
  # vramGb = ceil(perGpuMib/1024) unless given explicitly.
  # Peaks measured 2026-12-09 on the pinned basalt build: maxRunning lanes x
  # ~0.9x lane context (worst case), vision included where the variant takes it.
  qwen4Variants = [
    { context = 1048576; c = 1; kv = "int8"; vramReserveMib = 4096; perGpuMib = 24300; }
    { context = 1048576; c = 2; kv = "nvfp4"; perGpuMib = 26300; }
    { context = 720896; c = 4; kv = "nvfp4"; perGpuMib = 26300; }
    { context = 442368; c = 4; kv = "int8"; perGpuMib = 26700; }
  ];
  mkQwen4Basalt = p: mkBasalt (qwen4Base // p);
  qwen4Models = map mkQwen4Basalt qwen4Variants;

  basaltModels = qwen38fnModels ++ [ swiftFn inklingQ8 ] ++ qwen4Models;

  # One-slot QAT build; q8_0 KV fits beside the desktop's shared card.
  llamaModels = [
    (anankeLib.mkLlamaModel {
      model = "gemma-4-31b-it-qat"; quant = "q4kxl"; context = 120000;
      file = "unsloth/gemma-4-31B-it-qat-GGUF/gemma-4-31B-it-qat-UD-Q4_K_XL.gguf";
      mmproj = "unsloth/gemma-4-31B-it-qat-GGUF/mmproj-F16.gguf";
      cache = "q8_0"; kv = "q8kv"; specN = 2; flashAttn = true;
      draftModel = "${ggufDir}/unsloth/gemma-4-31B-it-qat-GGUF/mtp-gemma-4-31B-it.gguf";
      extras = {
        cache_idle_slots = false;
        extra_args = [ "-n" "16384" "--cache-ram" "0" ];
        # The estimator reserves ~25,743 MiB on gpu:0; the measured peak under
        # load is 27,804. Headroom pins the effective reservation to 28,300
        # without bypassing the estimator.
        devices = { gpu_headroom_mb = 2557; };
        sampling = {
          temperature = 1.0;
          top_k = 64;
          top_p = 0.95;
          min_p = 0.05;
          repeat_penalty = 1.0;
        };
      };
      client = { class = "medium"; reasoning = "none"; maxOutputTokens = null; };
    })
  ];

  models = ninferModels ++ basaltModels ++ llamaModels;


  inherit (anankeLib.mkAnankeConfig {
    inherit pkgs anankeDir;
    openaiPort = anankeLib.ports.openai;
    managementPort = anankeLib.ports.management;
    services = anankeLib.mkIndexedServices {
      basePort = 8200;
      builders = {
        llama-cpp = port: m: anankeLib.mkLlmService {
          inherit (m) name;
          inherit port;
          model = "${ggufDir}/${m.file}";
          mmproj = if m ? mmproj then "${ggufDir}/${m.mmproj}" else null;
          extra = { jinja = true; } // m.extras;
        };
        ninfer = port: m: anankeLib.mkContainerCommandService {
          inherit (m) name vramGb perGpuMib description upstreamModel;
          inherit port;
          image = images.ninferAll.tag;
          # Podman is the default; a model can still opt into another runtime
          # when an external compatibility workflow requires it.
          runtime = m.runtime or "podman";
          # Replaces the image's CMD, so the executable leads.
          # `--kv-capacity` defaults to `maxContext` (the per-session ceiling)
          # so the static reservation stays honest, but a model may raise it to
          # share a larger pool across concurrent lanes — ninfer's KV cache is a
          # single paged pool sized by `--kv-capacity`, independent of
          # `--max-concurrency` (which only sets the lane count).
          command = images.ninferAll.serveCommand
            ++ [ "${artifactsIn}/${m.artifact}" ] ++ flagArgs ({
            "--host" = "\${listen_host}";
            "--port" = "\${listen_port}";
            "--max-context" = m.maxContext;
            "--kv-capacity" = m.kvCapacity or m.maxContext;
            "--kv-dtype" = m.kvDtype or "int8";
            "--max-concurrency" = m.maxConcurrency or 1;
            "--vision" = m.vision;
            "--model-id" = m.modelId or null;
          } // lib.optionalAttrs (m.spec != "none") {
            # Upstream ninfer now rejects draft flags without an explicit
            # --spec (master as of 2026-12-09: "--draft-tokens ... require
            # --spec mtp|dflash|...").
            "--spec" = m.spec;
            "--draft-tokens" = m.draftTokens;
            "--lm-head-draft" = true;
          } // (m.extraFlags or { }));
          network = "host";
          mounts = [ (roMount "${home}/ai/ninfer" artifactsIn) ];
        };
        # `basalt serve` takes the server's options and passes every other
        # flag through to the engine.
        #
        # Basalt refuses a /v1 request from another page's origin unless the
        # Host or origin is allowed. ananke's UI runs on the management port
        # and the service itself binds loopback, so without these the panel
        # works locally but answers 403 from another machine.
        basalt = port: m: anankeLib.mkContainerCommandService {
          inherit (m) name vramGb perGpuMib description upstreamModel;
          inherit port;
          image = images.basalt.tag;
          # Podman is the native runtime; containers sharing the host network
          # must bind to the allocated loopback address and port.
          runtime = m.runtime or "podman";
          # FFmpeg is included in the Basalt image for Qwen4 video requests.
          command = [ "serve" ] ++ flagArgs {
            "--model" = "${basaltIn}/${m.pack}";
            "--alias" = m.upstreamModel;
            "--host" = "\${listen_host}";
            "--port" = "\${listen_port}";
            "--max-running" = m.maxRunning;
            "--max-context" = m.maxContext;
            "--kv" = m.kv;
            "--vision" = m.vision or false;
            "--vram-reserve-mib" = m.vramReserveMib;
            "--allowed-host" = config.networking.hostName;
            "--cors-origin" = "http://${config.networking.hostName}:${toString anankeLib.ports.management}";
          };
          network = "host";
          mounts = [ (roMount "${home}/ai/basalt" basaltIn) ];
        };
      };
      inherit models;
    };
  }) configFile;

  # The subset of `models` exposed to makima/Polytoken clients, projected into
  # the client-facing shape by `anankeLib.mkClientModel` (which derives
  # `context_window` and `supports_vision` from the runtime fields). Consumed
  # by `update-ai.py` via `nix eval`.
  clientModels = builtins.map anankeLib.mkClientModel (builtins.filter (m: m ? client) models);
in
{
  options.ai.ananke = {
    openaiPort = lib.mkOption {
      type = lib.types.port;
      default = anankeLib.ports.openai;
      readOnly = true;
      description = "Port ananke's OpenAI-compatible API listens on.";
    };
    managementPort = lib.mkOption {
      type = lib.types.port;
      default = anankeLib.ports.management;
      readOnly = true;
      description = "Port ananke's management API (including /metrics) listens on.";
    };
    clientModels = lib.mkOption {
      type = lib.types.listOf lib.types.attrs;
      readOnly = true;
      default = clientModels;
      description = "Models exposed to makima/Polytoken clients, with context_window and supports_vision derived from the runtime config. Consumed by update-ai.py.";
    };
  };

  config = {
    # Runs as the interactive user: Podman's store here is that user's
    # rootless one, and the canary's image has to land in it.
    systemd.services.container-images = mkImageService {
      images = lib.attrValues images;
      user = config.mainUser;
      environment = {
        HOME = config.users.users.${config.mainUser}.home;
      };
      wants = [ "network-online.target" ];
    };

    systemd.services.ananke = anankeLib.mkAnankeSystemdService {
      inherit pkgs anankeDir configFile;
      user = config.mainUser;
      group = "users";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      # ananke invokes Podman directly; no daemon is required.
      # The generated start wrapper derives XDG_RUNTIME_DIR from the service
      # process UID; the system-manager `%U` specifier would incorrectly be 0.
      environment = {
        HOME = config.users.users.${config.mainUser}.home;
        LD_LIBRARY_PATH = "/run/opengl-driver/lib";
      };
      path = [ config.ai.llamaCppCuda pkgs.podman pkgs.curl pkgs.bash ];
    };

    # Per-service ports are loopback-only (allowExternalServices defaults to
    # false); everything goes through openaiPort instead.
    networking.firewall.allowedTCPPorts = [ anankeLib.ports.openai anankeLib.ports.management ];
  };
}
