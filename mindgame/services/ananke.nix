# Runs under the interactive user rather than redline's dedicated `ai` user: mindgame is a personal
# desktop. Per-service ports are loopback-only; everything goes through the OpenAI-compatible port
# instead.
{ config, pkgs, ... }:

let
  ai = import ../../common/ai-inference/lib { inherit pkgs; };
  inherit (ai) ninferAll;

  models = "${config.users.users.${config.mainUser}.home}/ai";

  mkLlama = ai.mkLlamaModel "${models}/gguf";

  ninferImage = ai.mkSourceImage {
    name = "ninfer-all";
    src = ninferAll.source;
    # Its Dockerfile builds every supported architecture by default; only the 5090's is needed.
    buildArgs.ARCHS = "120a";
  };
  mkNinfer = ai.mkNinferModel {
    image = ninferImage.tag;
    directory = "${models}/ninfer";
  };

  basalt = import ../../common/ai-inference/lib/basalt.nix { inherit config pkgs ai; };
  mkBasalt = basalt.mkModel "${models}/basalt";

  qwen3827 =
    variant:
    mkNinfer (
      {
        model = "qwen3.8-27b";
        quant = "nvfp4";
        artifact = "qwen3_8_27b_nvfp4.ninfer";
        upstreamModel = "qwen3.8-27b";
        spec = "mtp";
      }
      // variant
    );

  qwen38fn =
    variant:
    mkBasalt (
      {
        model = "qwen3.8-flash-next";
        quant = "iq3s";
        pack = "Qwen3.8-FN-GSQ-RCO-IQ3_S.basalt";
        upstreamModel = "qwen3.8-flash-next-iq3s";
      }
      // variant
    );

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
in
{
  services.ananke.user = config.mainUser;

  ai.containerImages = [
    basalt.image
    ninferImage
  ];

  # perGpuMib pledges are round(measured peak + 500, 100) MiB. Peaks were measured 2026-12-09 on the
  # pinned basalt build: every lane at ~0.9x its context (worst case), vision included where the
  # variant takes it.
  ai.ananke.models = [
    (qwen3827 {
      context = 180224;
      c = 1;
      perGpuMib = 28200;
    })
    # 3 lanes x 50,000 fills the 150,000-token KV pool exactly — the pool that
    # passes ninfer's startup capacity check with the desktop holding VRAM
    # (180,224 failed at every lane count tried).
    (qwen3827 {
      context = 50000;
      c = 3;
      perGpuMib = 28200;
    })
    (qwen3827 {
      context = 122880;
      c = 1;
      vision = true;
      extra = "vision";
      perGpuMib = 26200;
    })
    (mkNinfer {
      model = "swift-1.5-qwen3.8-27b";
      quant = "iq3s";
      context = 45056;
      c = 8;
      kv = "rk8v4";
      artifact = "swift15_iq3s_mtp.ninfer";
      upstreamModel = "swift-1.5-qwen3.8-27b-gsq-rco-iq3s";
      gdnStateFp16 = true;
      perGpuMib = 24600;
      spec = "mtp";
    })
    (mkNinfer (
      ninferAll.inkling2Mini
      // {
        context = 114688;
        c = 8;
        kv = "rk4v4";
        perGpuMib = 28200;
      }
    ))

    (qwen38fn {
      context = 45056;
      c = 6;
      perGpuMib = 26400;
    })
    (qwen38fn {
      context = 33792;
      c = 8;
      perGpuMib = 27800;
    })
    (mkBasalt {
      model = "swift-1.5-flash-next";
      quant = "iq3s";
      context = 98304;
      c = 3;
      pack = "Swift-1.5-FN-GSQ-RCO-IQ3_S.basalt";
      upstreamModel = "swift-1.5-flash-next-iq3s";
      perGpuMib = 26300;
    })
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
