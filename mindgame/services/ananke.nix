# Runs under the interactive user rather than redline's dedicated `ai` user: mindgame is a personal
# desktop. Per-service ports are loopback-only; everything goes through the OpenAI-compatible port
# instead.
{ config, pkgs, ... }:

let
  ai = import ../../common/ai-inference/lib { inherit pkgs; };
  models = "${config.users.users.${config.mainUser}.home}/ai";

  mkLlama = ai.mkLlamaModel "${models}/gguf";

  basalt = import ../../common/ai-inference/lib/basalt.nix { inherit config pkgs ai; };
  mkBasalt = basalt.mkModel "${models}/basalt";

  # The useful operating range is 1-4 streams; aggregate decode plateaus
  # around four lanes while lower concurrency keeps per-stream speed high.
  qwen4 =
    variant:
    mkBasalt (
      {
        model = "qwen4-35b-a3b";
        quant = "nvfp4";
        pack = "Qwen4-35B-A3B-NVFP4.basalt";
        upstreamModel = "qwen4-35b-a3b";
        vision = "dynamic";
        runtime = null;
        client.class = "large";
      }
      // variant
    );

  museGlimmer =
    variant:
    mkBasalt (
      {
        model = "muse-glimmer-1.5-30b";
        quant = "nvfp4";
        pack = "Muse-Glimmer-1.5-30B-NVFP4.basalt";
        upstreamModel = "muse-glimmer-1.5-30b";
        vision = "dynamic";
        vramReserveMib = 1024;
        client.class = "large";
      }
      // variant
    );

  mistral =
    variant:
    mkBasalt (
      {
        model = "mistral-5-nano-preview";
        quant = "mxfp4";
        pack = "Mistral-5-Nano-Preview-MXFP4.basalt";
        upstreamModel = "mistral-5-nano-preview";
        kv = "fp8";
        vision = "dynamic";
        vramReserveMib = 1024;
        evictCache = true;
        client.class = "large";
      }
      // variant
    );
in
{
  services.ananke.user = config.mainUser;

  ai.containerImages = [
    basalt.image
  ];

  # perGpuMib pledges are round(measured peak + 500, 100) MiB. Peaks were measured 2026-12-09 on the
  # pinned basalt build: every lane at ~0.9x its context (worst case), vision included where the
  # variant takes it.
  ai.ananke.models = [
    (mkBasalt {
      model = "inkling-2-mini";
      quant = "q8";
      context = 262144;
      c = 1;
      pack = "Inkling-2-Mini-NVFP4-q8.basalt";
      upstreamModel = "inkling-2-mini";
      kv = "fp8";
      vision = "dynamic";
      extra = "vision";
      perGpuMib = 23000;
    })

    (qwen4 {
      context = 1048576;
      c = 1;
      vramReserveMib = 4096;
      perGpuMib = 24300;
    })
    (qwen4 {
      context = 1048576;
      c = 2;
      kv = "nvfp4";
      perGpuMib = 26300;
    })
    (qwen4 {
      context = 720896;
      c = 4;
      kv = "nvfp4";
      perGpuMib = 26300;
    })
    # For VR sessions: with Monado active the desktop holds ~9 GiB instead of
    # its standing ~4.3, leaving ~23 GiB free — below the 26,300 pledges of the
    # variants above. Measured 2026-12-18 with the compositor running: c4
    # 4x236k-token vision load peaked at 21,182 (idle 20,744), c2 2x472k at
    # 21,226 (idle 20,826), so both pledge 21,700. Load overhead stays flat up
    # to ~1.4M in-flight tokens; c4 442k lanes jump to +3.9 GiB and no longer
    # fit beside the compositor.
    (qwen4 {
      context = 262144;
      c = 4;
      kv = "nvfp4";
      perGpuMib = 21700;
    })
    (qwen4 {
      context = 524288;
      c = 2;
      kv = "nvfp4";
      perGpuMib = 21700;
    })
    (qwen4 {
      context = 442368;
      c = 4;
      perGpuMib = 26700;
    })

    # Muse Glimmer 1.5: dense, with its DFlash 2 drafter and vision in the pack.
    # Peaks were measured 2026-12-20 with --kv-pool at 0.9 x c x ctx tokens (the
    # c1-1m value validated against a full fill) plus vision and concurrent
    # requests: c2-1m nvfp4 26,194, c2-589k 26,426, c4-294k 26,836, c8-131k
    # 26,596, c1-442k 21,118. The c1-442k variant fits beside an active VR
    # compositor (~9 GiB desktop); the rest target the standing desktop.
    (museGlimmer {
      context = 1048576;
      c = 2;
      kv = "nvfp4";
      perGpuMib = 26700;
    })
    (museGlimmer {
      context = 589824;
      c = 2;
      perGpuMib = 26900;
    })
    (museGlimmer {
      context = 294912;
      c = 4;
      perGpuMib = 27300;
    })
    (museGlimmer {
      context = 131072;
      c = 8;
      perGpuMib = 27100;
    })
    (museGlimmer {
      context = 442368;
      c = 1;
      perGpuMib = 21600;
    })

    # Mistral 5 Nano Preview: 95B MoE, experts in RAM with copies in VRAM. Page
    # cache is evicted before start so all 512 experts fit in the RAM tier rather
    # than spilling to SSD. Peaks were measured 2026-12-21 at ~0.9 x c x ctx with
    # vision and explicit --expert-cache caps (blobs across 29 layers): c2-1m
    # 26,790 (3161), c2-589k 26,608 (5394), c4-294k 25,918 (5800), c8-131k
    # 26,074 (5858). Raising c2-1m to 153/layer pushed its peak to 28,478, so it
    # stays at 3161.
    (mistral {
      context = 1048576;
      c = 2;
      expertCache = 3161;
      perGpuMib = 27300;
    })
    (mistral {
      context = 589824;
      c = 2;
      expertCache = 5394;
      perGpuMib = 27100;
    })
    (mistral {
      context = 294912;
      c = 4;
      expertCache = 5800;
      perGpuMib = 26400;
    })
    (mistral {
      context = 131072;
      c = 8;
      expertCache = 5858;
      perGpuMib = 26600;
    })

    # One-slot QAT build; q8_0 KV fits beside the desktop's shared card.
    (mkLlama {
      model = "gemma-4-31b-it-qat";
      quant = "q4kxl";
      context = 120000;
      file = "unsloth/gemma-4-31B-it-qat-GGUF/gemma-4-31B-it-qat-UD-Q4_K_XL.gguf";
      mmproj = "unsloth/gemma-4-31B-it-qat-GGUF/mmproj-F16.gguf";
      draftModel = "unsloth/gemma-4-31B-it-qat-GGUF/mtp-gemma-4-31B-it.gguf";
      cache = "q8_0";
      kv = "q8kv";
      specN = 2;
      flashAttn = true;
      extras = {
        cache_idle_slots = false;
        extra_args = [
          "-n"
          "16384"
          "--cache-ram"
          "0"
        ];
        # The estimator reserves ~25,743 MiB on gpu:0; the measured peak under
        # load is 27,804. Headroom pins the effective reservation to 28,300
        # without bypassing the estimator.
        devices.gpu_headroom_mb = 2557;
        sampling = {
          temperature = 1.0;
          top_k = 64;
          top_p = 0.95;
          min_p = 0.05;
          repeat_penalty = 1.0;
        };
      };
      client = {
        reasoning = "none";
        maxOutputTokens = null;
      };
    })
  ];

  ai.comfyui.directory = "${config.users.users.${config.mainUser}.home}/comfyui";
}
