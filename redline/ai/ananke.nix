{ config, pkgs, ... }:

let
  folders = import ../folders.nix;
  lib = pkgs.lib;
  anankeLib = import ../../common-all/ananke-lib.nix { inherit lib; };
  inherit (anankeLib) flagArgs;
  ninferAll = import ../../common-all/ninfer-all.nix { inherit pkgs; };
  inherit (import ../../common-all/container-images.nix { inherit pkgs lib; })
    mkOverlayImage mkPulledImage mkImageService;

  llmDir = folders.ai.llm;
  vllmDir = folders.ai.vllm;
  anankeDir = folders.ai.ananke;
  aiRuntimeUid = config.users.users.ai.uid;
  aiRuntimeDir = "${folders.ai.base}/ananke-runtime";
  strataDir = "${folders.ai.base}/strata-src";
  strataData = "${folders.ai.base}/strata";
  engineToolchain = import ./engine-toolchain.nix { inherit pkgs; };
  strataEngine = engineToolchain.wrap { name = "strata-engine"; exe = "${strataDir}/engine/strata"; };
  strataVisionEngine = engineToolchain.wrap { name = "strata-vision-engine"; exe = "${strataDir}/engine/strata-vision"; };
  strataPython = pkgs.python3.withPackages (p: with p; [ jinja2 numpy regex pyyaml tqdm requests pillow psutil ]);
  mkStrataStart = m:
    let
      runtime = "${aiRuntimeDir}/strata/${m.name}";
      configFile = pkgs.writeText "${m.name}.json" (builtins.toJSON ({
    exe = toString strataEngine;
    cwd = strataDir;
    tokenizer = "${strataData}/packs/coder-iq1_m/tokenizer";
    model_name = "qwen3.8-flash-next-coder-iq1_m";
    cors_origins = [ "*" ];
    allowed_hosts = [ "*" ];
    log = "${runtime}/engine.log";
    gpu = [ 0 1 ];
    replicas = 2;
  } // lib.optionalAttrs (m ? parallelPerReplica) {
    parallel = m.parallelPerReplica;
  } // {
    args = [
      "--pack" "${strataData}/packs/coder-iq1_m"
      "--native" "${strataData}/models/coder-IQ1_M/Qwen3.8-Flash-Next-GSQ-RCO-IQ1_M-00001-of-00002.gguf"
      "--ple-gguf" "${strataData}/models/coder-IQ1_M/Qwen3.8-Flash-Next-GSQ-RCO-IQ1_M-00002-of-00002.gguf"
      "--expert-profile" "${strataDir}/data/expert-profile-coder.bin"
      "--expert-cache" "auto" "--prefill" "auto" "--spec" "4" "--spec-min-p" "0.5"
      "--mtp" "${strataData}/mtp/rt" "--max-context" (toString m.maxContext) "--kv" "int8"
      "--ple-io" "ram" "--kv-resident" "32768" "--vision" "--vram-reserve-mib" "700"
      "--shared-expert-arena" "${runtime}/experts"
    ];
    vision = {
      exe = toString strataVisionEngine;
      mmproj = "${strataData}/models/mmproj-Qwen3.8-Flash-Next-BF16.gguf";
      model = "${strataData}/models/coder-IQ1_M/Qwen3.8-Flash-Next-GSQ-RCO-IQ1_M-00001-of-00002.gguf";
      gpu = true;
      max_tokens = 1024;
    };
      }));
    in pkgs.writeShellScript "${m.name}-start" ''
      set -eu
      mkdir -p ${lib.escapeShellArg runtime}
      rm -f ${lib.escapeShellArg "${runtime}/experts"}
      export STRATA_REPLICA_START=serial
      export LD_LIBRARY_PATH="/run/opengl-driver/lib:${lib.makeLibraryPath [ pkgs.stdenv.cc.cc.lib pkgs.zlib ]}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
      exec ${strataPython}/bin/python ${strataDir}/serve/server.py --engine strata --config ${configFile} --host 127.0.0.1 --port "$1"
    '';

  mayaDir = "${folders.ai.base}/maya-src";
  mayaData = "${folders.ai.base}/maya-data/models/Maya-M";
  # Maya's ELF interpreter is the system glibc, older than the one it links against.
  mayaEngine = engineToolchain.wrap { name = "maya-engine"; exe = "${mayaDir}/build/maya"; loader = true; };
  mkMayaStart = m:
    let
      runtime = "${aiRuntimeDir}/maya/${m.name}";
      configFile = pkgs.writeText "${m.name}.json" (builtins.toJSON {
    exe = toString mayaEngine;
    cwd = mayaDir;
    tokenizer = "${mayaData}/pack/tokenizer";
    model_name = "glm-5.3-flash";
    cors_origins = [ "*" ];
    log = "${runtime}/engine.log";
    gpu = [ 0 1 ];
    env = { MAYA_GLM_RAM_GB = "80"; } // lib.optionalAttrs (m ? parallel) {
      MAYA_GLM_SEQ_CTX = toString m.maxContext;
    };
    sampling = { temperature = 1.0; top_p = 0.95; };
    reasoning_effort = "max";
    args = [
      "--glm-pack" "${mayaData}/pack"
      "--max-context" (toString m.maxContext)
      "--expert-cache" "auto" "--prefill" "auto" "--kv-streaming" "on"
      "--expert-profile" "${mayaDir}/data/expert-profile-glm.bin"
    ] ++ lib.optionals (m ? parallel) [ "--parallel" (toString m.parallel) ];
      });
    in pkgs.writeShellScript "${m.name}-start" ''
      set -eu
      mkdir -p ${lib.escapeShellArg runtime}
      export LD_LIBRARY_PATH="/run/opengl-driver/lib:${lib.makeLibraryPath [ pkgs.stdenv.cc.cc.lib pkgs.zlib ]}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
      exec ${strataPython}/bin/python ${mayaDir}/serve/server.py --engine strata --config ${configFile} --host 127.0.0.1 --port "$1"
    '';

  xolotlDir = "${folders.ai.base}/xolotl-src";
  xolotlEngine = engineToolchain.wrap { name = "xolotl-engine"; exe = "${xolotlDir}/build-ds41-nix/ds41_generate"; };
  xolotlData = "${folders.ai.base}/xolotl-data";
  mkXolotlStart = m:
    let
      runtime = "${aiRuntimeDir}/xolotl/${m.name}";
      configFile = pkgs.writeText "${m.name}.json" (builtins.toJSON {
        exe = toString xolotlEngine;
        cwd = xolotlDir;
        tokenizer = "${xolotlData}/model/tokenizer";
        model_name = "deepseek-v41-flash-1017-xq-v4";
        log = "${runtime}/engine.log";
        args = [
          "-m" "${xolotlData}/model/v4/V41-XQ-1017-v4.gguf"
          "--backend" "cuda" "--experts" "gpu"
          "--engram" "${xolotlData}/engram"
          "--rank" "${xolotlData}/model/v4/rank-1017-v4.bin"
          "--ctx" (toString m.maxContext) "--stop" "1"
          "--arena-gib" "150" "--kv-fp4"
          "--route-bias" "0.5" "--route-bias-file" "0.3" "--route-bias-remote" "0.5"
          "--remote-device" "1" "--remote-reserve-gib" "0.6" "--tier-batch-pcie" "0.5"
        ];
        env = {
          CUDA_DEVICE_ORDER = "PCI_BUS_ID";
          CUDA_VISIBLE_DEVICES = "0,1";
          STRATA_NO_LARGEPAGES = "1";
          STRATA_SERVE_DSPARK = "${xolotlData}/model/V41-MTP-Vision-1017.Q2_K.gguf";
        };
        sampling = { temperature = 1.0; top_p = 1.0; };
      });
    in pkgs.writeShellScript "${m.name}-start" ''
      set -eu
      mkdir -p ${lib.escapeShellArg runtime}
      export STRATA_TEXT_LOG=0
      export LD_LIBRARY_PATH="/run/opengl-driver/lib:${lib.makeLibraryPath [ pkgs.stdenv.cc.cc.lib pkgs.zlib ]}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
      exec ${strataPython}/bin/python ${xolotlDir}/tools/v41/serve/serve_ds41.py --engine strata --config ${configFile} --host 127.0.0.1 --port "$1"
    '';

  ninferContext = 45056;
  ninferConcurrency = 7;
  # Swift 1.5's long-context profile: rk4v4's 17,920 B/token (against
  # rk8v4's 26,112) is what makes five full 96K lanes fit on a 24 GiB 3090.
  # The 45K/7-way pair below stays as the throughput profile; ananke evicts
  # whichever Swift profile is idle when the other starts.
  ninferLongContext = 98304;
  ninferLongConcurrency = 5;
  # Inkling 2 Mini's per-lane ceiling with seven lanes on a 24 GiB 3090,
  # measured on 2026-11-23 against release 2026-11-23.7 (c3e6ea1):
  # 80,896 starts at runtime 7.94 GiB with 251 MiB free; seven concurrent
  # 128-token requests decode at 25.1 tok/s each (172.4 aggregate). The
  # eight-lane profile caps at 65,472 and decodes 23.2 each (181.1), so
  # this trades two sessions and 4.8% aggregate for 23.6% more context.
  # 81,120 starts but is a fragile page-group edge (81,088 fails). The
  # family keeps its own per-sequence cache, so `--kv-capacity` is not
  # used; `--max-context` is the per-lane ceiling. `--no-prefix-reuse`
  # reaches 90,112, but every turn would re-prefill the whole prompt.
  inklingContext = 80896;
  inklingConcurrency = 7;
  ninferImage = mkPulledImage {
    name = "ninfer-all";
    ref = ninferAll.images.cuda12_9.ref;
    digest = ninferAll.images.cuda12_9.digest;
  };

  openaiPort = anankeLib.ports.openai;
  managementPort = anankeLib.ports.management;
  comfyuiPort = 8188;
  llmBasePort = 8200;

  # Overlay source for every patched vLLM image. Pinned to club-3090's
  # 2026-05-31 v0.22.0 cut, which is the commit each overlay was rebased
  # against; bumping it means re-checking that all of them still apply.
  club3090 = pkgs.fetchFromGitHub {
    owner = "noonghunna";
    repo = "club-3090";
    rev = "b2d7d8fb7f1d04584ef5ff5376723478d6851f9a";
    hash = "sha256-FD7to76mRZBWgNbmHjZsaiZI8zTnWNDJ8a7XsKmsyuk=";
  };
  club3090Patch = model: patch: "${club3090}/models/${model}/vllm/patches/${patch}";

  # Every vLLM overlay is a patch directory whose install.sh detects an
  # already-patched image and no-ops, and fails loud on a rejected hunk. A
  # patch that stops applying breaks the build rather than yielding a
  # quietly unpatched image.
  installPatch = src: dest: { inherit src dest; install = true; };

  # Gemma 4 MTP streaming multi-tool-call fix (vLLM PR #42006). Stock
  # v0.22.0 drops the arguments of every tool call but the last when
  # streaming. Both 31B duals carry it.
  gemma4Pr42006 = installPatch
    (club3090Patch "gemma-4-31b" "vllm-pr42006-v0.22.0")
    "/etc/club3090/pr42006";

  vllmImages = {
    # No overlays; the AWQ build runs on stock v0.20.0.
    gemma4_26b = mkOverlayImage {
      name = "vllm_gemma4_26b";
      base = "vllm/vllm-openai:v0.20.0";
    };

    # Adds the froggeric chat template (fixes seven default-template bugs)
    # and PR #37750, which gives every torch.cuda.Event an explicit
    # `device=`. Without the latter, TP=2 deterministically kills rank 1
    # mid-decode on this rig — upstream vllm-project/vllm#41190.
    qwen36_27b = mkOverlayImage {
      name = "vllm_qwen36_27b";
      base = "vllm/vllm-openai:v0.22.0";
      overlays = [
        {
          src = "${club3090Patch "qwen3.6-27b" "froggeric-chat-template"}/chat_template.jinja";
          dest = "/etc/qwen-froggeric-chat-template.jinja";
        }
        (installPatch ./vllm-patches/vllm-pr37750-v0.22.0 "/etc/club3090/pr37750")
      ];
    };

    # BF16 KV: ~131K default context, ~196K pool ceiling.
    gemma4_31b_mtp = mkOverlayImage {
      name = "vllm_gemma4_31b_mtp";
      base = "vllm/vllm-openai:v0.22.0";
      overlays = [ gemma4Pr42006 ];
    };

    # INT8 per-token-head KV via PR #40391, which pads Gemma 4's global-layer
    # KV spec so page sizes unify across its two head_dims. Roughly twice the
    # BF16 pool, so 262K native context fits.
    gemma4_31b_int8 = mkOverlayImage {
      name = "vllm_gemma4_31b_int8";
      base = "vllm/vllm-openai:v0.22.0";
      overlays = [
        (installPatch
          (club3090Patch "gemma-4-31b" "vllm-pr40391-v0.22.0")
          "/etc/club3090/pr40391")
        gemma4Pr42006
      ];
    };

    # v0.22.0 serves this natively via `--runner pooling`; no overlays.
    jina_embed_v5_small = mkOverlayImage {
      name = "vllm_jina_embed_v5_small";
      base = "vllm/vllm-openai:v0.22.0";
    };
  };

  # vLLM writes model downloads and compile caches back to these, so they
  # are read-write. tmpfiles creates them: ananke does not create mount
  # sources, and Docker makes a missing one root-owned.
  hfCache = "${vllmDir}/huggingface";
  vllmCache = name: "${vllmDir}/cache/${name}";
  vllmMounts = name: [
    { source = hfCache; target = "/root/.cache/huggingface"; }
    {
      source = "${vllmCache name}/torch_compile";
      target = "/root/.cache/vllm/torch_compile_cache";
    }
    { source = "${vllmCache name}/triton"; target = "/root/.triton/cache"; }
  ];

  # Shared by every vLLM service bar the 26B, which ran without any of it.
  # `--ipc=host` is set on the container, so they use the host's /dev/shm
  # and need no shm sizing of their own.
  vllmBaseEnv = {
    VLLM_WORKER_MULTIPROC_METHOD = "spawn";
    VLLM_NO_USAGE_STATS = "1";
    OMP_NUM_THREADS = "1";
  };

  # Google's recommended sampling for Gemma 4, and Qwen's for Qwen 3.6.
  # Baked in so clients that send no sampling params still get sane values.
  gemma4Sampling = builtins.toJSON {
    temperature = 1.0;
    top_p = 0.95;
    top_k = 64;
    min_p = 0.0;
    repetition_penalty = 1.0;
  };
  qwen36Sampling = builtins.toJSON {
    temperature = 0.6;
    top_p = 0.95;
    top_k = 20;
    min_p = 0.0;
    repetition_penalty = 1.0;
  };

  # Shared by both Gemma 4 31B duals: same weights, same drafter, same
  # parsers. They differ only in KV dtype and the context that buys.
  gemma4_31bArgs = flagArgs {
    "--model" = "Intel/gemma-4-31B-it-int4-AutoRound";
    "--served-model-name" = "gemma-4-31b-autoround";
    "--tensor-parallel-size" = 2;
    # PCIe-only rig, so the custom all-reduce path is off.
    "--disable-custom-all-reduce" = true;
    "--gpu-memory-utilization" = "0.95";
    "--max-num-seqs" = 4;
    "--max-num-batched-tokens" = 4096;
    "--trust-remote-code" = true;
    "--enable-auto-tool-choice" = true;
    "--tool-call-parser" = "gemma4";
    # Routes Gemma 4's thought trace into `reasoning_content` rather than
    # letting it leak into `content`. No-ops when thinking is off.
    "--reasoning-parser" = "gemma4";
    "--chat-template" = "/vllm-workspace/examples/tool_chat_template_gemma4.jinja";
    "--speculative-config" = builtins.toJSON {
      model = "google/gemma-4-31B-it-assistant";
      num_speculative_tokens = 4;
    };
    "--override-generation-config" = gemma4Sampling;
  };

  gemma4_31bEnv = vllmBaseEnv // {
    TRITON_CACHE_DIR = "/root/.triton/cache";
    NCCL_CUMEM_ENABLE = "0";
    NCCL_P2P_DISABLE = "1";
    PYTORCH_CUDA_ALLOC_CONF = "expandable_segments:True,max_split_size_mb:512";
    VLLM_ALLOW_LONG_MAX_MODEL_LEN = "1";
  };

  # Every vLLM container binds this inside its own network namespace;
  # ananke publishes the loopback port it allocated onto it.
  vllmContainerPort = 8000;

  # ComfyUI Podman container always listens on 8188; ananke proxies the
  # public port to a loopback port the start script binds for it.
  comfyuiContainerPort = 8188;
  comfyuiShared = import ../../common-all/comfyui.nix {
    inherit pkgs;
    comfyuiDir = folders.ai.comfyui;
    port = comfyuiContainerPort;
  };

  # Order determines port (llmBasePort + index). `kind` is missing or
  # "llama-cpp" for local serving; `kind = "vllm"` fronts a vLLM
  # container instead via a `template = "command"` service.
  #
  # `extras` holds ad-hoc ananke service keys (sampling, extra_args,
  # override_tensor, threads, flash_attn, cache_type_*, lifecycle,
  # placement, etc.). Everything in extras is merged into the final
  # service attrset verbatim, so keys must match ananke's config schema.

  # Gemma 4 sampling + chat-template knobs. Applied to every Gemma 4
  # variant; follows Google's recommended defaults.
  gemma4Extras = {
    context = 262144;
    flash_attn = true;
    cache_type_k = "q8_0";
    cache_type_v = "q8_0";
    sampling = {
      temperature = 1.0;
      top_p = 0.95;
      top_k = 64;
    };
    extra_args = [
      "--chat-template-kwargs"
      (builtins.toJSON { enable_thinking = true; })
    ];
  };

  # Qwen 3.6 shared knobs. Both models carry an embedded MTP head, so we
  # enable multi-token-prediction speculative decoding (composes with
  # parallel > 1 and mmproj). parallel = 2 splits the context budget
  # across slots. Context left unspecified to allow optimising
  # for what each model can handle within the VRAM.
  qwen36Extras = {
    flash_attn = true;
    cache_type_k = "q8_0";
    cache_type_v = "q8_0";
    parallel = 2;
    spec_type = "draft-mtp";
    spec_draft_n_max = 2;
    devices = { split = "tensor"; };
    sampling = {
      temperature = 0.6;
      top_p = 0.95;
      top_k = 20;
      min_p = 0.0;
      repeat_penalty = 1.0;
    };
    extra_args = [
      "--chat-template-kwargs"
      (builtins.toJSON { enable_thinking = true; preserve_thinking = true; })
    ];
  };

  # Models listed under /askchorus in paxcord's commands.lua. Ananke
  # stores this under `metadata.discord_visible` per-service; paxcord's
  # Lua runtime filters `llm.models` by the flag when building the
  # askchorus rotation.
  discordVisible = { metadata.discord_visible = true; };

  # Only one service carries `metadata.resident = true` (the default
  # model — see defaultModel below), with its metadata written inline.

  models = [
    # Qwen family.
    {
      name = "qwen3-4b-instruct-q5kxl-c1-8k";
      file = "unsloth/Qwen3-4B-Instruct-2507-GGUF/Qwen3-4B-Instruct-2507-UD-Q5_K_XL.gguf";
      extras = { context = 8192; } // discordVisible;
    }
    {
      name = "qwen3.6-35b-a3b-q5kxl-mtp2-q8kv-c2-262k";
      file = "unsloth/Qwen3.6-35B-A3B-GGUF/Qwen3.6-35B-A3B-UD-Q5_K_XL.gguf";
      mmproj = "unsloth/Qwen3.6-35B-A3B-GGUF/mmproj-F16.gguf";
      # Double the context so both parallel slots keep the full 262144;
      # the A3B's lighter KV leaves room for this where the 27B can't.
      extras = qwen36Extras // { context = 524288; } // discordVisible;
    }
    {
      name = "qwen3.6-27b-q5kxl-mtp2-q8kv-c2-180k";
      file = "unsloth/Qwen3.6-27B-GGUF/Qwen3.6-27B-UD-Q5_K_XL.gguf";
      mmproj = "unsloth/Qwen3.6-27B-GGUF/mmproj-F16.gguf";
      extras = qwen36Extras // { context = 2*180*1000; } // discordVisible;
      client = {
        class = "medium";
        reasoning = { type = "none"; };
      };
    }

    # Gemma family.
    {
      name = "gemma-3-27b-it-abliterated-q4km-c1-8k";
      file = "mlabonne/gemma-3-27b-it-abliterated-GGUF/gemma-3-27b-it-abliterated.q4_k_m.gguf";
      extras = { context = 8192; } // discordVisible;
    }
    {
      name = "gemma-3-glitter-27b-q5km-c1-8k";
      file = "mradermacher/Gemma-3-Glitter-27B-i1-GGUF/Gemma-3-Glitter-27B.i1-Q5_K_M.gguf";
      extras = { context = 8192; } // discordVisible;
    }
    {
      name = "gemma-4-31b-it-q4kxl-q8kv-c1-262k";
      file = "unsloth/gemma-4-31B-it-GGUF/gemma-4-31B-it-UD-Q4_K_XL.gguf";
      mmproj = "unsloth/gemma-4-31B-it-GGUF/mmproj-F16.gguf";
      extras = gemma4Extras // discordVisible;
    }
    # QAT build with a tuned 2×3090 MTP config from the model.
    {
      name = "gemma-4-31b-it-qat-q4kxl-mtp2-f16kv-c4-240k";
      file = "unsloth/gemma-4-31B-it-qat-GGUF/gemma-4-31B-it-qat-UD-Q4_K_XL.gguf";
      mmproj = "unsloth/gemma-4-31B-it-qat-GGUF/mmproj-F16.gguf";
      extras = {
        context = 240000;
        flash_attn = true;
        cache_type_k = "f16";
        cache_type_v = "f16";
        parallel = 4;
        kv_unified = true;
        # Stability mitigation for the rare prompt-cache/checkpoint crash
        # race; see RECOMMENDED.md. ananke already supervises + restarts.
        cache_idle_slots = false;
        spec_type = "draft-mtp";
        spec_draft_n_max = 2;
        draft_model = "${llmDir}/unsloth/gemma-4-31B-it-qat-GGUF/mtp-gemma-4-31B-it.gguf";
        devices = { split = "tensor"; };
        # -n: server-side generation cap. With kv_unified the 4 slots share one
        # context-sized pool, and uncapped runaway generations can exhaust it,
        # which llama-server handles by asserting (observed 2026-06-12, see
        # the model dir's bench/TRIALS.md). 16384 is far above any sane reply.
        #
        # --cache-ram 0: disable the host-RAM prompt cache. Measured in prod
        # (2026-06-12): 0.8-2.6 GiB state copies froze the whole server for
        # ~18% of wall time (30s per 3min under 4-way load), while the
        # post-#24411 checkpoint-skip semantics defeat most cross-slot
        # restores anyway. Conversations at our sizes re-prefill faster than
        # the cache round-trips, without blocking other slots. Slot-local KV
        # reuse and SWA checkpoints are unaffected.
        extra_args = [ "-n" "16384" "--cache-ram" "0" "--slot-prompt-similarity" "0.5" ];
        sampling = {
          temperature = 1.0;
          top_k = 64;
          top_p = 0.95;
          min_p = 0.05;
          repeat_penalty = 1.0;
        };
        metadata = {
          discord_visible = true;
          resident = true;
        };
      };
      client = {
        class = "medium";
        reasoning = { type = "none"; };
      };
    }
    {
      name = "gemma-4-26b-a4b-it-q4kxl-q8kv-c1-262k";
      file = "unsloth/gemma-4-26B-A4B-it-GGUF/gemma-4-26B-A4B-it-UD-Q4_K_XL.gguf";
      mmproj = "unsloth/gemma-4-26B-A4B-it-GGUF/mmproj-F16.gguf";
      extras = gemma4Extras // discordVisible;
    }
    {
      name = "gemma-4-e4b-it-q5kxl-q8kv-c1-262k";
      file = "unsloth/gemma-4-E4B-it-GGUF/gemma-4-E4B-it-UD-Q5_K_XL.gguf";
      mmproj = "unsloth/gemma-4-E4B-it-GGUF/mmproj-F16.gguf";
      extras = gemma4Extras;
    }

    # Mistral family.
    {
      name = "magidonia-24b-v4.3-q5km-c1-8k";
      file = "bartowski/TheDrummer_Magidonia-24B-v4.3-GGUF/TheDrummer_Magidonia-24B-v4.3-Q5_K_M.gguf";
      extras = { context = 8192; };
    }

    # Talkie family. Dense 13B (talkie arch) with full MHA — the estimator
    # treats it as llama-family. Native context tops out at 2048.
    {
      name = "talkie-1930-13b-it-q6k-c1-2k";
      file = "mradermacher/talkie-1930-13b-it-hf-GGUF/talkie-1930-13b-it-hf.Q6_K.gguf";
      extras = { context = 2048; } // discordVisible;
    }

    # vLLM-served models. `kind = "vllm"` emits a `template = "command"`
    # service whose workload is a container ananke drives itself, plus an
    # `openai_proxy` block so the model shows up in /v1/models alongside
    # the llama.cpp ones. The exposed (`-vllm` suffixed) name is what
    # clients address; `--served-model-name` is the upstream rewrite
    # target.
    #
    # `image` comes from `vllmImages` above, tagged with the hash of its
    # own definition, so a service can only ever reference an image built
    # from the config that describes it.
    {
      kind = "vllm";
      name = "qwen3.6-27b-autoround-vllm-mtp3-fp8-c2-262k";
      image = vllmImages.qwen36_27b;
      cacheName = "qwen36_27b";
      upstream_model = "qwen3.6-27b-autoround";
      vram_gb = 44;
      per_gpu_mib = 22000;
      description = "Qwen 3.6 27B served by vLLM (TP=2, AutoRound int4).";
      env = vllmBaseEnv // {
        NCCL_CUMEM_ENABLE = "1";
        NCCL_P2P_DISABLE = "1";
        VLLM_USE_FLASHINFER_SAMPLER = "1";
        PYTORCH_CUDA_ALLOC_CONF = "max_split_size_mb:512";
      };
      args = flagArgs {
        "--model" = "Lorbus/Qwen3.6-27B-int4-AutoRound";
        "--served-model-name" = "qwen3.6-27b-autoround";
        "--quantization" = "auto_round";
        "--dtype" = "float16";
        "--tensor-parallel-size" = 2;
        "--disable-custom-all-reduce" = true;
        "--max-model-len" = 262144;
        "--gpu-memory-utilization" = "0.92";
        "--max-num-seqs" = 2;
        "--max-num-batched-tokens" = 8192;
        "--kv-cache-dtype" = "fp8_e5m2";
        "--trust-remote-code" = true;
        "--chat-template" = "/etc/qwen-froggeric-chat-template.jinja";
        "--default-chat-template-kwargs" = builtins.toJSON { enable_thinking = false; };
        "--reasoning-parser" = "qwen3";
        "--enable-auto-tool-choice" = true;
        "--tool-call-parser" = "qwen3_coder";
        "--enable-prefix-caching" = true;
        "--enable-chunked-prefill" = true;
        "--safetensors-load-strategy" = "lazy";
        "--speculative-config" = builtins.toJSON {
          method = "mtp";
          num_speculative_tokens = 3;
        };
        "--override-generation-config" = qwen36Sampling;
      };
    }
    {
      kind = "vllm";
      name = "gemma-4-26b-a4b-it-awq4-vllm-c128-32k";
      image = vllmImages.gemma4_26b;
      cacheName = "gemma4_26b";
      upstream_model = "cyankiwi/gemma-4-26B-A4B-it-AWQ-4bit";
      vram_gb = 46;
      per_gpu_mib = 23000;
      description = "Gemma 4 26B (A4B) served by vLLM (TP=2, AWQ 4-bit).";
      # Ran with no environment of its own, and Triton's default cache dir
      # is already the mounted /root/.triton/cache.
      env = { };
      # This one takes the model positionally rather than through `--model`.
      args = [ "cyankiwi/gemma-4-26B-A4B-it-AWQ-4bit" ] ++ flagArgs {
        "--tensor-parallel-size" = 2;
        "--max-model-len" = 32768;
        "--limit-mm-per-prompt" = builtins.toJSON { image = 0; audio = 0; };
        "--enable-prefix-caching" = true;
        "--max-num-batched-tokens" = 4096;
        "--gpu-memory-utilization" = "0.9";
        "--max-num-seqs" = 128;
        "--safetensors-load-strategy" = "lazy";
        "--default-chat-template-kwargs" = builtins.toJSON { enable_thinking = false; };
      };
    }
    # Gemma 4 31B has two vLLM variants (after club-3090's 2026-05-31
    # v0.22.0 cut at commit b2d7d8f) — both AutoRound INT4 weights +
    # MTP n=4 on stable v0.22.0; pick by context budget. Both carry
    # PR #42006 (Gemma 4 streaming multi-tool-call fix) as a shared
    # build-time overlay:
    #   mtp:  BF16 KV, 131K default ctx (BF16 pool ~196K tok ceiling).
    #         Stable long-ctx path; the int8 sibling is the fuller-ctx
    #         option.
    #   int8: INT8 per-token-head KV via vendored PR #40391 (lean
    #         ~240-line diff-apply, not 7-file copy), 262K native
    #         default (INT8 PTH pool ~354K-455K tok). Long-ctx path.
    #
    # BF16 KV is pinned on the `mtp` variant because the alternatives don't
    # work here: fp8_e5m2 fails an allowlist assert in gemma4_mm.py, fp8_e4m3
    # needs a Triton kernel that wants sm_89+ (these are Ampere sm_86), and
    # int8_per_token_head is exactly what the `int8` sibling's PR #40391
    # overlay exists to enable.
    {
      kind = "vllm";
      name = "gemma-4-31b-it-autoround-vllm-mtp4-bf16-c4-131k";
      image = vllmImages.gemma4_31b_mtp;
      cacheName = "gemma4_31b_mtp";
      upstream_model = "gemma-4-31b-autoround";
      vram_gb = 45;
      per_gpu_mib = 22500;
      description = "Gemma 4 31B served by vLLM (TP=2, AutoRound int4, MTP drafter n=4, BF16 KV).";
      env = gemma4_31bEnv;
      # 131K leaves ~65K of pool headroom against the ~196K BF16 ceiling.
      args = gemma4_31bArgs ++ [ "--max-model-len" "131072" ];
    }
    {
      kind = "vllm";
      name = "gemma-4-31b-it-autoround-vllm-mtp4-int8pth-c4-262k";
      image = vllmImages.gemma4_31b_int8;
      cacheName = "gemma4_31b_int8";
      upstream_model = "gemma-4-31b-autoround";
      vram_gb = 45;
      per_gpu_mib = 22500;
      description = "Gemma 4 31B served by vLLM (TP=2, AutoRound int4, MTP drafter n=4, INT8 PTH KV — long-context variant).";
      env = gemma4_31bEnv;
      # The INT8 PTH pool is roughly twice the BF16 one, so the model's
      # native 262144 fits with room for short-request concurrency.
      args = gemma4_31bArgs ++ flagArgs {
        "--max-model-len" = 262144;
        "--kv-cache-dtype" = "int8_per_token_head";
      };
    }
    # Embedding service. Pinned to GPU 1 alone (gpu_indices = [ 1 ]);
    # ananke injects `--device nvidia.com/gpu=1` from that same list, so
    # its pledge and the container's reality cannot disagree.
    # modality = "embedding" is a first-class field in ananke's
    # config (parsed into ananke_api::Modality, propagated through
    # /v1/models + /api/services, rendered as a badge in the
    # ServicesTable + ServiceDetail).
    #
    # The model itself is tiny (~1.3 GiB bf16, Qwen3-0.6B backbone); the
    # footprint is almost all KV pool (~110 KiB/token). Capping inputs at
    # 16384 needs ~1.7 GiB KV → util 0.16 (~3.9 GiB total) per the script's
    # two-point calibration, vs the 32K/util-0.25 (~7 GiB) default.
    #
    # That cap dates from co-tenanting GPU 1 with the 200K-context
    # qwen3.6-27b-lowvram-vllm variant, which was pruned in #22. The
    # surviving qwen3.6-27b-vllm pledges 22000 MiB/GPU, so it and the
    # embedder no longer fit on GPU 1 together — ananke evicts one for the
    # other rather than co-scheduling them. The 16384/0.16 sizing is
    # therefore conservative rather than required; raising it toward the
    # 32K/util-0.25 default is now free, at the cost of giving up any
    # future co-tenancy path.
    {
      kind = "vllm";
      name = "jina-embeddings-v5-text-small-retrieval-bf16-vllm-c1-16k";
      image = vllmImages.jina_embed_v5_small;
      cacheName = "jina_embed_v5_small";
      upstream_model = "jina-embeddings-v5-text-small-retrieval";
      vram_gb = 4;
      per_gpu_mib = 4000;
      gpu_indices = [ 1 ];
      modality = "embedding";
      description = "Jina v5 text-small (retrieval merged adapter) served by vLLM (pooling runner, 1024-dim, 16K ctx — sized to co-run with qwen 200K). GPU 1 only.";
      env = vllmBaseEnv // {
        TRITON_CACHE_DIR = "/root/.triton/cache";
        PYTORCH_CUDA_ALLOC_CONF = "expandable_segments:True,max_split_size_mb:512";
      };
      # `--runner pooling` loads the model in embedding mode; without it
      # vLLM tries the Qwen3-0.6B backbone as a generation model.
      args = flagArgs {
        "--model" = "jinaai/jina-embeddings-v5-text-small-retrieval";
        "--served-model-name" = "jina-embeddings-v5-text-small-retrieval";
        "--runner" = "pooling";
        "--dtype" = "bfloat16";
        "--max-model-len" = 16384;
        "--gpu-memory-utilization" = "0.16";
        "--trust-remote-code" = true;
      };
    }

    {
      kind = "strata";
      name = "qwen3.8-flash-next-coder-iq1m-strata-c2-131k";
      maxContext = 131072;
      vision = true;
      client = {
        class = "medium";
        reasoning = { type = "thinking"; };
        max_output_tokens = 32768;
      };
    }
    {
      kind = "maya";
      name = "glm-5.3-flash-maya-m-c1-262k";
      maxContext = 262144;
      vision = false;
      client = {
        class = "medium";
        reasoning = { type = "thinking"; };
        max_output_tokens = 32768;
      };
    }

    # LFM2.5 embedder (llama.cpp-served, 1024-dim). The model's trained
    # max_seq_length is 512 tokens — longer inputs are rejected by the
    # server's physical batch limit, which is the correct behaviour (route
    # long documents to the jina embedder instead). Context is 4 slots ×
    # 512 so concurrent indexing requests don't queue. ~0.7 GiB on one card.
    {
      name = "lfm2.5-embedding-350m-q8-c1-2k";
      file = "LiquidAI/LFM2.5-Embedding-350M-GGUF/LFM2.5-Embedding-350M-Q8_0.gguf";
      extras = {
        context = 2048;
        modality = "embedding";
      };
    }

    # Strata slots are per replica; each service uses both GPUs.
    {
      kind = "strata";
      name = "qwen3.8-flash-next-coder-iq1m-strata-c10-48k";
      maxContext = 49152;
      parallelPerReplica = 5;
      vision = true;
      client = {
        class = "medium";
        reasoning = { type = "thinking"; };
        max_output_tokens = 32768;
      };
    }
    {
      kind = "strata";
      name = "qwen3.8-flash-next-coder-iq1m-strata-c8-64k";
      maxContext = 65536;
      parallelPerReplica = 4;
      vision = true;
      client = {
        class = "medium";
        reasoning = { type = "thinking"; };
        max_output_tokens = 32768;
      };
    }
    {
      kind = "strata";
      name = "qwen3.8-flash-next-coder-iq1m-strata-c4-64k";
      maxContext = 65536;
      parallelPerReplica = 2;
      vision = true;
      client = {
        class = "medium";
        reasoning = { type = "thinking"; };
        max_output_tokens = 32768;
      };
    }

    {
      kind = "maya";
      name = "glm-5.3-flash-maya-m-c2-64k";
      maxContext = 65536;
      parallel = 2;
      vision = false;
      client = {
        class = "medium";
        reasoning = { type = "thinking"; };
        max_output_tokens = 32768;
      };
    }

    {
      kind = "xolotl";
      name = "deepseek-v4.1-flash-1017-xq-v4-c1-64k";
      maxContext = 65536;
      vision = false;
      client = {
        class = "medium";
        reasoning = { type = "thinking"; };
        max_output_tokens = 32768;
      };
    }
    {
      kind = "ninfer";
      name = "swift-1.5-qwen3.8-27b-iq3s-ninfer-mtp3-rk8v4-gpu0-c7-45k";
      gpuIndex = 0;
      description = "Swift 1.5 Qwen3.8 27B IQ3_S, seven 45K lanes on GPU 0.";
      upstreamModel = "swift-1.5-qwen3.8-27b-gsq-rco-iq3s";
      artifact = "swift15_iq3s_mtp.ninfer";
      vramGb = 23;
      perGpuMib = 23000;
      maxContext = ninferContext;
      kvCapacity = ninferContext * ninferConcurrency;
      maxConcurrency = ninferConcurrency;
      kvDtype = "rk8v4";
      gdnStateFp16 = true;
      spec = "mtp";
      draftTokens = 3;
      vision = false;
      client = { class = "medium"; reasoning = { type = "thinking"; }; max_output_tokens = 32768; };
    }
    {
      kind = "ninfer";
      name = "swift-1.5-qwen3.8-27b-iq3s-ninfer-mtp3-rk8v4-gpu1-c7-45k";
      gpuIndex = 1;
      description = "Swift 1.5 Qwen3.8 27B IQ3_S, seven 45K lanes on GPU 1.";
      upstreamModel = "swift-1.5-qwen3.8-27b-gsq-rco-iq3s";
      artifact = "swift15_iq3s_mtp.ninfer";
      vramGb = 23;
      perGpuMib = 23000;
      maxContext = ninferContext;
      kvCapacity = ninferContext * ninferConcurrency;
      maxConcurrency = ninferConcurrency;
      kvDtype = "rk8v4";
      gdnStateFp16 = true;
      spec = "mtp";
      draftTokens = 3;
      vision = false;
      client = { class = "medium"; reasoning = { type = "thinking"; }; max_output_tokens = 32768; };
    }
    {
      kind = "ninfer";
      name = "swift-1.5-qwen3.8-27b-iq3s-ninfer-mtp3-rk4v4-gpu0-c${toString ninferLongConcurrency}-${toString (builtins.div (ninferLongContext + 1023) 1024)}k";
      gpuIndex = 0;
      description = "Swift 1.5 Qwen3.8 27B IQ3_S, five 96K lanes on GPU 0 (rk4v4 KV).";
      upstreamModel = "swift-1.5-qwen3.8-27b-gsq-rco-iq3s";
      artifact = "swift15_iq3s_mtp.ninfer";
      vramGb = 23;
      perGpuMib = 23600;
      maxContext = ninferLongContext;
      kvCapacity = ninferLongContext * ninferLongConcurrency;
      maxConcurrency = ninferLongConcurrency;
      kvDtype = "rk4v4";
      gdnStateFp16 = true;
      spec = "mtp";
      draftTokens = 3;
      vision = false;
      client = { class = "medium"; reasoning = { type = "thinking"; }; max_output_tokens = 32768; };
    }
    {
      kind = "ninfer";
      name = "swift-1.5-qwen3.8-27b-iq3s-ninfer-mtp3-rk4v4-gpu1-c${toString ninferLongConcurrency}-${toString (builtins.div (ninferLongContext + 1023) 1024)}k";
      gpuIndex = 1;
      description = "Swift 1.5 Qwen3.8 27B IQ3_S, five 96K lanes on GPU 1 (rk4v4 KV).";
      upstreamModel = "swift-1.5-qwen3.8-27b-gsq-rco-iq3s";
      artifact = "swift15_iq3s_mtp.ninfer";
      vramGb = 23;
      perGpuMib = 23600;
      maxContext = ninferLongContext;
      kvCapacity = ninferLongContext * ninferLongConcurrency;
      maxConcurrency = ninferLongConcurrency;
      kvDtype = "rk4v4";
      gdnStateFp16 = true;
      spec = "mtp";
      draftTokens = 3;
      vision = false;
      client = { class = "medium"; reasoning = { type = "thinking"; }; max_output_tokens = 32768; };
    }
    # Inkling 2 Mini (26.4B-A3.4B, 24 layers run as 48 visits) at UD-IQ4_XS.
    # The artifact keeps 14.6 GiB of weights on the card; rk4v4 stores a
    # token's full attention K/V in 8.75 KiB, and the sliding visits' rings
    # stay F16 at 224 MiB a sequence. `--spec none`: DSpark only drafts one
    # request at a time, so batch work runs without it. One lane set per GPU
    # because the engine caps a server at eight concurrent sequences; seven
    # is the context/speed point measured below. This
    # family allocates its own cache per sequence, so `kvCapacity = null`
    # leaves `--kv-capacity` off; `maxContext` is the per-lane ceiling.
    {
      kind = "ninfer";
      name = "inkling-2-mini-iq4xs-ninfer-rk4v4-gpu0-c${toString inklingConcurrency}-${toString (builtins.div (inklingContext + 1023) 1024)}k";
      gpuIndex = 0;
      description = "Inkling 2 Mini (UD-IQ4_XS) served by ninfer-all (${toString inklingContext} ctx x7 lanes, rk4v4, text-only). GPU 0.";
      upstreamModel = ninferAll.inkling2Mini.modelId;
      modelId = ninferAll.inkling2Mini.modelId;
      artifact = ninferAll.inkling2Mini.artifact;
      vramGb = 23;
      perGpuMib = 24000;
      maxContext = inklingContext;
      kvCapacity = null;
      maxConcurrency = inklingConcurrency;
      kvDtype = "rk4v4";
      spec = "none";
      vision = false;
      client = { class = "medium"; reasoning = { type = "thinking"; }; max_output_tokens = 32768; };
    }
    {
      kind = "ninfer";
      name = "inkling-2-mini-iq4xs-ninfer-rk4v4-gpu1-c${toString inklingConcurrency}-${toString (builtins.div (inklingContext + 1023) 1024)}k";
      gpuIndex = 1;
      description = "Inkling 2 Mini (UD-IQ4_XS) served by ninfer-all (${toString inklingContext} ctx x7 lanes, rk4v4, text-only). GPU 1.";
      upstreamModel = ninferAll.inkling2Mini.modelId;
      modelId = ninferAll.inkling2Mini.modelId;
      artifact = ninferAll.inkling2Mini.artifact;
      vramGb = 23;
      perGpuMib = 24000;
      maxContext = inklingContext;
      kvCapacity = null;
      maxConcurrency = inklingConcurrency;
      kvDtype = "rk4v4";
      spec = "none";
      vision = false;
      client = { class = "medium"; reasoning = { type = "thinking"; }; max_output_tokens = 32768; };
    }

    # Qwen4-35B-A3B (GSQ-RCO IQ3_S, DFlash2). One artifact, five profiles;
    # each reserves both cards, so ananke evicts between them. The rk4v4
    # profiles halve KV for 2.1M-token pools at a measured +0.5% PPL at 16K.
    {
      kind = "ninfer";
      name = "qwen4-35b-a3b-iq3s-dflash2-c1-1m";
      description = "Qwen4-35B-A3B IQ3_S, 1x1M lane, DFlash2 4/0.7, TP2, vision.";
      upstreamModel = "qwen4-35b-a3b-iq3s-dflash2-c1-1m";
      modelId = "qwen4-35b-a3b-iq3s-dflash2-c1-1m";
      artifact = "Qwen4-35B-A3B-GSQ-RCO-IQ3_S-ninfer-v3.ninfer";
      ngramTable = "Qwen4-35B-A3B-ngram-table-IQ4_NL-ninfer-v3.ninfer";
      gpuIndices = [ 0 1 ];
      tensorParallel = true;
      vramGb = 48;
      perGpuMib = 24000;
      maxContext = 1048576;
      kvCapacity = 1048576;
      maxConcurrency = 1;
      kvDtype = "int8";
      spec = "dflash2";
      draftTokens = 4;
      draftMinP = 0.7;
      vision = true;
      gdnStateFp16 = true;
      client = { class = "large"; reasoning = { type = "thinking"; }; max_output_tokens = 32768; };
    }
    {
      kind = "ninfer";
      name = "qwen4-35b-a3b-iq3s-dflash2-rk4v4-c2-1m";
      description = "Qwen4-35B-A3B IQ3_S, 2x1M lanes, DFlash2 4/0.7, rk4v4, TP2, vision.";
      upstreamModel = "qwen4-35b-a3b-iq3s-dflash2-rk4v4-c2-1m";
      modelId = "qwen4-35b-a3b-iq3s-dflash2-rk4v4-c2-1m";
      artifact = "Qwen4-35B-A3B-GSQ-RCO-IQ3_S-ninfer-v3.ninfer";
      ngramTable = "Qwen4-35B-A3B-ngram-table-IQ4_NL-ninfer-v3.ninfer";
      gpuIndices = [ 0 1 ];
      tensorParallel = true;
      vramGb = 48;
      perGpuMib = 24000;
      maxContext = 1048576;
      kvCapacity = 2097152;
      maxConcurrency = 2;
      kvDtype = "rk4v4";
      spec = "dflash2";
      draftTokens = 4;
      draftMinP = 0.7;
      vision = true;
      gdnStateFp16 = true;
      client = { class = "large"; reasoning = { type = "thinking"; }; max_output_tokens = 32768; };
    }
    {
      kind = "ninfer";
      name = "qwen4-35b-a3b-iq3s-dflash2-c4-262k";
      description = "Qwen4-35B-A3B IQ3_S, 4x262K lanes, DFlash2 4/0.7, TP2, vision.";
      upstreamModel = "qwen4-35b-a3b-iq3s-dflash2-c4-262k";
      modelId = "qwen4-35b-a3b-iq3s-dflash2-c4-262k";
      artifact = "Qwen4-35B-A3B-GSQ-RCO-IQ3_S-ninfer-v3.ninfer";
      ngramTable = "Qwen4-35B-A3B-ngram-table-IQ4_NL-ninfer-v3.ninfer";
      gpuIndices = [ 0 1 ];
      tensorParallel = true;
      vramGb = 48;
      perGpuMib = 24000;
      maxContext = 262144;
      kvCapacity = 1048576;
      maxConcurrency = 4;
      kvDtype = "int8";
      spec = "dflash2";
      draftTokens = 4;
      draftMinP = 0.7;
      vision = true;
      gdnStateFp16 = true;
      client = { class = "large"; reasoning = { type = "thinking"; }; max_output_tokens = 32768; };
    }
    {
      kind = "ninfer";
      name = "qwen4-35b-a3b-iq3s-dflash2-c8-131k";
      description = "Qwen4-35B-A3B IQ3_S, 8x131K lanes, DFlash2 4/0.7, TP2, vision.";
      upstreamModel = "qwen4-35b-a3b-iq3s-dflash2-c8-131k";
      modelId = "qwen4-35b-a3b-iq3s-dflash2-c8-131k";
      artifact = "Qwen4-35B-A3B-GSQ-RCO-IQ3_S-ninfer-v3.ninfer";
      ngramTable = "Qwen4-35B-A3B-ngram-table-IQ4_NL-ninfer-v3.ninfer";
      gpuIndices = [ 0 1 ];
      tensorParallel = true;
      vramGb = 48;
      perGpuMib = 24000;
      maxContext = 131072;
      kvCapacity = 1048576;
      maxConcurrency = 8;
      kvDtype = "int8";
      spec = "dflash2";
      draftTokens = 4;
      draftMinP = 0.7;
      vision = true;
      gdnStateFp16 = true;
      client = { class = "large"; reasoning = { type = "thinking"; }; max_output_tokens = 32768; };
    }
    {
      kind = "ninfer";
      name = "qwen4-35b-a3b-iq3s-dflash2-rk4v4-c8-262k";
      description = "Qwen4-35B-A3B IQ3_S, 8x262K lanes, DFlash2 4/0.7, rk4v4, TP2, vision.";
      upstreamModel = "qwen4-35b-a3b-iq3s-dflash2-rk4v4-c8-262k";
      modelId = "qwen4-35b-a3b-iq3s-dflash2-rk4v4-c8-262k";
      artifact = "Qwen4-35B-A3B-GSQ-RCO-IQ3_S-ninfer-v3.ninfer";
      ngramTable = "Qwen4-35B-A3B-ngram-table-IQ4_NL-ninfer-v3.ninfer";
      gpuIndices = [ 0 1 ];
      tensorParallel = true;
      vramGb = 48;
      perGpuMib = 24000;
      maxContext = 262144;
      kvCapacity = 2097152;
      maxConcurrency = 8;
      kvDtype = "rk4v4";
      spec = "dflash2";
      draftTokens = 4;
      draftMinP = 0.7;
      vision = true;
      gdnStateFp16 = true;
      client = { class = "large"; reasoning = { type = "thinking"; }; max_output_tokens = 32768; };
    }
  ];

  # Bind per-service reverse proxies on 0.0.0.0 too, so clients can reach
  # a model directly via `<host>:<port>` instead of just the multiplexer.
  inherit (anankeLib.mkAnankeConfig {
    inherit pkgs openaiPort managementPort anankeDir;
    allowExternalServices = true;
    services = anankeLib.mkIndexedServices {
      basePort = llmBasePort;
      inherit models;
      builders.llama-cpp = port: m: anankeLib.mkLlmService {
        inherit (m) name;
        inherit port;
        model = "${llmDir}/${m.file}";
        mmproj = if m ? mmproj then "${llmDir}/${m.mmproj}" else null;
        extra = { jinja = true; } // (m.extras or { });
      };
      # ananke drives the container itself, so the lifecycle, logs,
      # cleanup, and crash recovery are its rather than a shell script's.
      #
      # Bridge networking with a fixed container port: every vLLM image's
      # entrypoint binds `${listen_host}:${listen_port}`, which resolves to
      # `0.0.0.0:8000` inside, and ananke publishes the allocated loopback
      # port onto it.
      builders.strata = port: m: {
        template = "command";
        inherit (m) name;
        inherit port;
        description = "Qwen3.8 Flash Next Coder on two Strata replicas.";
        command = [ (mkStrataStart m) "\${port}" ];
        idle_timeout = "10m";
        priority = 70;
        allocation = { mode = "static"; reserve_gb = 48; };
        devices = {
          placement = "gpu-only";
          placement_override = { "gpu:0" = 24000; "gpu:1" = 24000; };
        };
        health = { http = "/health"; timeout = "10m"; };
        openai_proxy.upstream_model = "qwen3.8-flash-next-coder-iq1_m";
      };
      builders.maya = port: m: {
        template = "command";
        inherit (m) name;
        inherit port;
        description = "GLM-5.3 Flash Maya-M on two GPUs (experimental).";
        command = [ (mkMayaStart m) "\${port}" ];
        idle_timeout = "10m";
        stop_grace = "120s";
        priority = 70;
        allocation = { mode = "static"; reserve_gb = 48; };
        devices = {
          placement = "hybrid";
          placement_override = { "gpu:0" = 24000; "gpu:1" = 24000; cpu = 95000; };
        };
        health = { http = "/health"; timeout = "10m"; };
        openai_proxy.upstream_model = "glm-5.3-flash";
      };
      builders.xolotl = port: m: {
        template = "command";
        inherit (m) name;
        inherit port;
        description = "DeepSeek V4.1 Flash 1017 XQ V4 on two GPUs.";
        command = [ (mkXolotlStart m) "\${port}" ];
        idle_timeout = "10m";
        stop_grace = "120s";
        priority = 70;
        allocation = { mode = "static"; reserve_gb = 48; };
        devices = {
          placement = "hybrid";
          placement_override = { "gpu:0" = 24000; "gpu:1" = 24000; cpu = 180000; };
        };
        health = { http = "/health"; timeout = "10m"; };
        openai_proxy.upstream_model = "deepseek-v41-flash-1017-xq-v4";
      };
      builders.ninfer = port: m: anankeLib.mkContainerCommandService {
        inherit (m) name description upstreamModel vramGb perGpuMib;
        inherit port;
        image = ninferImage.tag;
        gpuIndices = m.gpuIndices or [ m.gpuIndex ];
        command = [ "serve" "/artifacts/${m.artifact}" ] ++ flagArgs ({
          "--host" = "\${listen_host}";
          "--port" = "\${listen_port}";
          "--devices" = if m.tensorParallel or false
                        then lib.concatMapStringsSep "," toString (m.gpuIndices or [ m.gpuIndex ])
                        else null;
          "--tensor-parallel" = m.tensorParallel or false;
          "--tensor-split" = m.tensorSplit or null;
          "--max-context" = m.maxContext;
          "--kv-capacity" = m.kvCapacity or (m.maxContext * (m.maxConcurrency or 1));
          "--max-concurrency" = m.maxConcurrency or 1;
          "--kv-dtype" = m.kvDtype or "rk8v4";
          "--model-id" = m.modelId or null;
          "--vision" = m.vision or false;
          "--ngram-table" = if m ? ngramTable then "/artifacts/${m.ngramTable}" else null;
          "--ngram-residency" = m.ngramResidency or (if m ? ngramTable then "disk" else null);
          "--spec" = m.spec or "mtp";
          "--gdn-state-fp16" = m.gdnStateFp16 or false;
        } // lib.optionalAttrs ((m.spec or "mtp") != "none") {
          "--draft-tokens" = m.draftTokens or 3;
          "--draft-min-p" = m.draftMinP or null;
          "--lm-head-draft" = m.lmHeadDraft or ((m.spec or "mtp") == "mtp");
        });
        network = "host";
        mounts = [ (anankeLib.roMount "${folders.ai.base}/ninfer-all-data" "/artifacts") ];
      };
      builders.vllm = port: m: anankeLib.mkContainerCommandService {
        inherit (m) name description;
        inherit port;
        image = m.image.tag;
        # vLLM keeps the longer idle window; the 10m default is for the
        # ninfer/basalt/llama.cpp runtimes.
        idleTimeout = "60m";
        # The image declares its own ENTRYPOINT, so the argv is flags only.
        command = m.args ++ flagArgs {
          "--host" = "\${listen_host}";
          "--port" = "\${listen_port}";
        };
        network = "bridge";
        containerPort = vllmContainerPort;
        # vLLM's workers communicate through shared memory, which needs the
        # host's /dev/shm rather than the 64 MB default.
        ipc = "host";
        mounts = vllmMounts m.cacheName;
        inherit (m) env;
        upstreamModel = m.upstream_model;
        vramGb = m.vram_gb;
        perGpuMib = m.per_gpu_mib;
        gpuIndices = m.gpu_indices or [ 0 1 ];
        modality = m.modality or null;
      };
    } ++ [
      # `${port}` is the loopback port ananke allocates, passed through
      # to `podman run -p` onto the container's fixed 8188. Dynamic VRAM
      # so other models can share the pool while ComfyUI is idle.
      {
        template = "command";
        name = "comfyui";
        port = comfyuiPort;
        command = [
          "${comfyuiShared.comfyuiStartScript}/bin/comfyui-start"
          "--foreground"
          "--port"
          "\${port}"
        ];
        shutdown_command = [
          "${comfyuiShared.comfyuiStopScript}/bin/comfyui-stop"
        ];
        idle_timeout = "30m";
        allocation = {
          mode = "dynamic";
          min_vram_gb = 2.0;
          max_vram_gb = 20.0;
        };
        # The rootless container is launched by the ai-owned ananke service;
        # its cgroup remains in that delegated user tree. The old Docker
        # cgroup_parent was a root-only path and is intentionally omitted.
        health = {
          http = "/system_stats";
        };
      }
    ];
  }) configFile;

  firewallPorts =
    [ openaiPort managementPort comfyuiPort ]
    ++ (lib.imap0 (i: _: llmBasePort + i) models);

  # The single resident model is the default LLM for everything else;
  # findSingle enforces exactly-one at eval time (paxcord checks at runtime).
  defaultModel =
    (lib.findSingle (m: m.extras.metadata.resident or false)
      (throw "ananke: no model carries metadata.resident = true")
      (throw "ananke: multiple models carry metadata.resident = true")
      models).name;

  # The subset of `models` exposed to makima/Polytoken clients, projected into
  # the client-facing shape by `anankeLib.mkClientModel` (which derives
  # `context_window` and `supports_vision` from the runtime fields). Consumed
  # by `update-ai.py` via `nix eval`.
  clientModels = builtins.map anankeLib.mkClientModel (builtins.filter (m: m ? client) models);
in
{
  # Expose ananke's port constants as read-only options so other modules
  # (e.g. grafana.nix) can reference them without hardcoding.
  options.ai.ananke = {
    openaiPort = lib.mkOption {
      type = lib.types.port;
      default = openaiPort;
      readOnly = true;
      description = "Port ananke's OpenAI-compatible API listens on.";
    };
    managementPort = lib.mkOption {
      type = lib.types.port;
      default = managementPort;
      readOnly = true;
      description = "Port ananke's management API (including /metrics) listens on.";
    };
    comfyuiPort = lib.mkOption {
      type = lib.types.port;
      default = comfyuiPort;
      readOnly = true;
      description = "Port ananke exposes ComfyUI on.";
    };
    llmBasePort = lib.mkOption {
      type = lib.types.port;
      default = llmBasePort;
      readOnly = true;
      description = "Base port for ananke's per-model LLM services (port = base + index).";
    };
    defaultModel = lib.mkOption {
      type = lib.types.str;
      default = defaultModel;
      readOnly = true;
      description = "Name of the model carrying metadata.resident = true — the default LLM for services that don't pick one explicitly.";
    };
    clientModels = lib.mkOption {
      type = lib.types.listOf lib.types.attrs;
      readOnly = true;
      default = clientModels;
      description = "Models exposed to makima/Polytoken clients, with context_window and supports_vision derived from the runtime config. Consumed by update-ai.py.";
    };
  };

  config = {
  # Rootless Podman keeps ComfyUI in the ai user's delegated cgroup tree.
  # Do not pass Docker's root-level --cgroup-parent path: it is not writable
  # from the ai user manager and would make the container fail to start.

  # The mount sources every vLLM service shares. ananke does not create
  # them, and Docker makes a missing bind source root-owned, which the
  # container then cannot write its compile caches into.
  systemd.tmpfiles.rules = lib.optionals config.redline.ssd0.enable
    ([ "d ${hfCache} 0755 ai ai - -" ]
      ++ lib.concatMap
        (m: [
          "d ${vllmCache m.cacheName} 0755 ai ai - -"
          "d ${vllmCache m.cacheName}/torch_compile 0755 ai ai - -"
          "d ${vllmCache m.cacheName}/triton 0755 ai ai - -"
        ])
        (lib.filter (m: (m.kind or "") == "vllm") models));

  systemd.services.container-images = mkImageService {
    images = lib.attrValues vllmImages ++ [ ninferImage ];
    user = "ai";
    runtimeUid = aiRuntimeUid;
    environment = {
      HOME = "/home/ai";
    };
    wants = [ "network-online.target" ];
  };

  systemd.services.ananke = anankeLib.mkAnankeSystemdService {
    inherit pkgs anankeDir configFile;
    user = "ai";
    group = "ai";
    runtimeUid = aiRuntimeUid;
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    environment = {
      HOME = "/home/ai";
      LD_LIBRARY_PATH = "/run/opengl-driver/lib";
    };
    path = [ config.ai.llamaCppCuda pkgs.podman pkgs.curl pkgs.bash ];
    # nvml-wrapper dlopen()s libnvidia-ml from the driver lib dir; without
    # this the daemon logs "NVML init failed" and falls back to CPU-only.
  };

  networking.firewall.allowedTCPPorts = firewallPorts;

  environment.systemPackages = [
    comfyuiShared.comfyuiRebuildScript
    comfyuiShared.comfyuiStartScript
    comfyuiShared.comfyuiStopScript
  ];
  };
}
