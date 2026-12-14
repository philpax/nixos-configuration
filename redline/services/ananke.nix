{ config, pkgs, ... }:

let
  folders = import ../folders.nix;
  inherit (pkgs) lib;
  anankeLib = import ../../common/ai-inference/lib/ananke.nix { inherit lib; };
  inherit (anankeLib) mkLlamaModel ninferName;
  inherit (anankeLib) flagArgs;
  ninferAll = import ../../common/ai-inference/lib/ninfer-all.nix { inherit pkgs; };
  inherit (import ../../common/ai-inference/lib/container-images.nix { inherit pkgs lib; })
    mkPulledImage
    mkImageService
    ;

  llmDir = folders.ai.llm;
  aiRuntimeUid = config.users.users.ai.uid;
  aiRuntimeDir = "${folders.ai.base}/ananke-runtime";
  strataDir = "${folders.ai.base}/strata-src";
  strataData = "${folders.ai.base}/strata";
  engineToolchain = import ./ananke/engine-toolchain.nix { inherit pkgs; };
  strataEngine = engineToolchain.wrap {
    name = "strata-engine";
    exe = "${strataDir}/engine/strata";
  };
  strataVisionEngine = engineToolchain.wrap {
    name = "strata-vision-engine";
    exe = "${strataDir}/engine/strata-vision";
  };
  strataPython = pkgs.python3.withPackages (
    p: with p; [
      jinja2
      numpy
      regex
      pyyaml
      tqdm
      requests
      pillow
      psutil
    ]
  );
  engineModelNames = {
    strata = "qwen3.8-flash-next-coder-iq1_m";
    maya = "glm-5.3-flash";
    xolotl = "deepseek-v41-flash-1017-xq-v4";
  };
  engineLdPath = "/run/opengl-driver/lib:${
    lib.makeLibraryPath [
      pkgs.stdenv.cc.cc.lib
      pkgs.zlib
    ]
  }";
  mkStrataStart =
    m:
    let
      runtime = "${aiRuntimeDir}/strata/${m.name}";
      configFile = pkgs.writeText "${m.name}.json" (
        builtins.toJSON (
          {
            exe = toString strataEngine;
            cwd = strataDir;
            tokenizer = "${strataData}/packs/coder-iq1_m/tokenizer";
            model_name = engineModelNames.strata;
            cors_origins = [ "*" ];
            allowed_hosts = [ "*" ];
            log = "${runtime}/engine.log";
            gpu = [
              0
              1
            ];
            replicas = 2;
          }
          // lib.optionalAttrs (m ? parallelPerReplica) {
            parallel = m.parallelPerReplica;
          }
          // {
            args = [
              "--pack"
              "${strataData}/packs/coder-iq1_m"
              "--native"
              "${strataData}/models/coder-IQ1_M/Qwen3.8-Flash-Next-GSQ-RCO-IQ1_M-00001-of-00002.gguf"
              "--ple-gguf"
              "${strataData}/models/coder-IQ1_M/Qwen3.8-Flash-Next-GSQ-RCO-IQ1_M-00002-of-00002.gguf"
              "--expert-profile"
              "${strataDir}/data/expert-profile-coder.bin"
              "--expert-cache"
              "auto"
              "--prefill"
              "auto"
              "--spec"
              "4"
              "--spec-min-p"
              "0.5"
              "--mtp"
              "${strataData}/mtp/rt"
              "--max-context"
              (toString m.maxContext)
              "--kv"
              "int8"
              "--ple-io"
              "ram"
              "--kv-resident"
              "32768"
              "--vision"
              "--vram-reserve-mib"
              "700"
              "--shared-expert-arena"
              "${runtime}/experts"
            ];
            vision = {
              exe = toString strataVisionEngine;
              mmproj = "${strataData}/models/mmproj-Qwen3.8-Flash-Next-BF16.gguf";
              model = "${strataData}/models/coder-IQ1_M/Qwen3.8-Flash-Next-GSQ-RCO-IQ1_M-00001-of-00002.gguf";
              gpu = true;
              max_tokens = 1024;
            };
          }
        )
      );
    in
    pkgs.writeShellScript "${m.name}-start" ''
      set -eu
      mkdir -p ${lib.escapeShellArg runtime}
      rm -f ${lib.escapeShellArg "${runtime}/experts"}
      export STRATA_REPLICA_START=serial
      export LD_LIBRARY_PATH="${engineLdPath}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
      exec ${strataPython}/bin/python ${strataDir}/serve/server.py --engine strata --config ${configFile} --host 127.0.0.1 --port "$1"
    '';

  mayaDir = "${folders.ai.base}/maya-src";
  mayaData = "${folders.ai.base}/maya-data/models/Maya-M";
  # Maya's ELF interpreter is the system glibc, older than the one it links against.
  mayaEngine = engineToolchain.wrap {
    name = "maya-engine";
    exe = "${mayaDir}/build/maya";
    loader = true;
  };
  mkMayaStart =
    m:
    let
      runtime = "${aiRuntimeDir}/maya/${m.name}";
      configFile = pkgs.writeText "${m.name}.json" (
        builtins.toJSON {
          exe = toString mayaEngine;
          cwd = mayaDir;
          tokenizer = "${mayaData}/pack/tokenizer";
          model_name = engineModelNames.maya;
          cors_origins = [ "*" ];
          log = "${runtime}/engine.log";
          gpu = [
            0
            1
          ];
          env = {
            MAYA_GLM_RAM_GB = "80";
          }
          // lib.optionalAttrs (m ? parallel) {
            MAYA_GLM_SEQ_CTX = toString m.maxContext;
          };
          sampling = {
            temperature = 1.0;
            top_p = 0.95;
          };
          reasoning_effort = "max";
          args = [
            "--glm-pack"
            "${mayaData}/pack"
            "--max-context"
            (toString m.maxContext)
            "--expert-cache"
            "auto"
            "--prefill"
            "auto"
            "--kv-streaming"
            "on"
            "--expert-profile"
            "${mayaDir}/data/expert-profile-glm.bin"
          ]
          ++ lib.optionals (m ? parallel) [
            "--parallel"
            (toString m.parallel)
          ];
        }
      );
    in
    pkgs.writeShellScript "${m.name}-start" ''
      set -eu
      mkdir -p ${lib.escapeShellArg runtime}
      export LD_LIBRARY_PATH="${engineLdPath}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
      exec ${strataPython}/bin/python ${mayaDir}/serve/server.py --engine strata --config ${configFile} --host 127.0.0.1 --port "$1"
    '';

  xolotlDir = "${folders.ai.base}/xolotl-src";
  xolotlEngine = engineToolchain.wrap {
    name = "xolotl-engine";
    exe = "${xolotlDir}/build-ds41-nix/ds41_generate";
  };
  xolotlData = "${folders.ai.base}/xolotl-data";
  mkXolotlStart =
    m:
    let
      runtime = "${aiRuntimeDir}/xolotl/${m.name}";
      configFile = pkgs.writeText "${m.name}.json" (
        builtins.toJSON {
          exe = toString xolotlEngine;
          cwd = xolotlDir;
          tokenizer = "${xolotlData}/model/tokenizer";
          model_name = engineModelNames.xolotl;
          log = "${runtime}/engine.log";
          args = [
            "-m"
            "${xolotlData}/model/v4/V41-XQ-1017-v4.gguf"
            "--backend"
            "cuda"
            "--experts"
            "gpu"
            "--engram"
            "${xolotlData}/engram"
            "--rank"
            "${xolotlData}/model/v4/rank-1017-v4.bin"
            "--ctx"
            (toString m.maxContext)
            "--stop"
            "1"
            "--arena-gib"
            "150"
            "--kv-fp4"
            "--route-bias"
            "0.5"
            "--route-bias-file"
            "0.3"
            "--route-bias-remote"
            "0.5"
            "--remote-device"
            "1"
            "--remote-reserve-gib"
            "0.6"
            "--tier-batch-pcie"
            "0.5"
          ];
          env = {
            CUDA_DEVICE_ORDER = "PCI_BUS_ID";
            CUDA_VISIBLE_DEVICES = "0,1";
            STRATA_NO_LARGEPAGES = "1";
            STRATA_SERVE_DSPARK = "${xolotlData}/model/V41-MTP-Vision-1017.Q2_K.gguf";
          };
          sampling = {
            temperature = 1.0;
            top_p = 1.0;
          };
        }
      );
    in
    pkgs.writeShellScript "${m.name}-start" ''
      set -eu
      mkdir -p ${lib.escapeShellArg runtime}
      export STRATA_TEXT_LOG=0
      export LD_LIBRARY_PATH="${engineLdPath}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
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

  comfyuiPort = 8188;
  llmBasePort = 8200;

  # ComfyUI Podman container always listens on 8188; ananke proxies the
  # public port to a loopback port the start script binds for it.
  comfyuiContainerPort = 8188;
  comfyuiShared = import ../../common/ai-inference/lib/comfyui.nix {
    inherit pkgs;
    comfyuiDir = folders.ai.comfyui;
    port = comfyuiContainerPort;
  };

  # Order determines port (llmBasePort + index). `kind` selects the
  # runtime builder; missing means llama-cpp.
  #
  # `extras` holds ad-hoc ananke service keys (sampling, extra_args,
  # override_tensor, threads, flash_attn, cache_type_*, lifecycle,
  # placement, etc.). Everything in extras is merged into the final
  # service attrset verbatim, so keys must match ananke's config schema.

  # Gemma 4 sampling + chat-template knobs. Applied to every Gemma 4
  # variant; follows Google's recommended defaults.
  gemma4Extras = {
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

  mkNinferSingle =
    {
      model,
      quant,
      context,
      c,
      kv,
      gpu,
      artifact,
      upstreamModel ? null,
      modelId ? null,
      perGpuMib,
      vramGb ? null,
      kvCapacity ? context * c,
      spec ? "none",
      draftTokens ? 3,
      vision ? false,
      gdnStateFp16 ? false,
    }:
    let
      name = ninferName {
        inherit
          model
          quant
          context
          c
          kv
          spec
          draftTokens
          gpu
          ;
      };
      reserveGb = if vramGb != null then vramGb else (perGpuMib + 1023) / 1024;
    in
    {
      kind = "ninfer";
      inherit name artifact;
      gpuIndex = gpu;
      description = name;
      inherit upstreamModel;
      vramGb = reserveGb;
      inherit perGpuMib;
      maxContext = context;
      inherit kvCapacity;
      maxConcurrency = c;
      kvDtype = kv;
      inherit gdnStateFp16;
      inherit spec;
      inherit draftTokens;
      inherit vision;
      client = anankeLib.mkClient { };
    }
    // lib.optionalAttrs (modelId != null) { inherit modelId; };

  mkNinferTp =
    {
      model,
      quant,
      context,
      c,
      kv,
      artifact,
      ngramTable,
      # Per-GPU pledge, indexed against gpuIndices ([0 1]); tensor-parallel
      # cards carry unequal shares, so this is a two-element list. Defaults to
      # the legacy symmetric figure until a measured per-GPU pledge is set.
      perGpuMib ? [
        24000
        24000
      ],
      vramGb ? null,
    }:
    let
      name = ninferName {
        inherit
          model
          quant
          context
          c
          kv
          ;
        spec = "dflash2";
        draftTokens = 4;
        runtime = null;
      };
      # Static reserve spans both cards: the sum of the per-GPU pledges.
      reserveGb =
        if vramGb != null then vramGb else ((builtins.foldl' (a: b: a + b) 0 perGpuMib) + 1023) / 1024;
    in
    {
      kind = "ninfer";
      inherit name artifact ngramTable;
      upstreamModel = name;
      modelId = name;
      gpuIndices = [
        0
        1
      ];
      tensorParallel = true;
      vramGb = reserveGb;
      inherit perGpuMib;
      maxContext = context;
      kvCapacity = context * c;
      maxConcurrency = c;
      kvDtype = kv;
      spec = "dflash2";
      draftTokens = 4;
      draftMinP = 0.7;
      vision = true;
      gdnStateFp16 = true;
      description = name;
      client = anankeLib.mkClient { class = "large"; };
    };

  mkStrata =
    {
      model,
      quant,
      context,
      c,
      vision ? true,
      vramMib ? [
        24000
        24000
      ],
    }:
    let
      name = anankeLib.serviceName {
        inherit
          model
          quant
          c
          context
          ;
        runtime = "strata";
      };
    in
    {
      kind = "strata";
      inherit name vramMib;
      maxContext = context;
      inherit vision;
      client = anankeLib.mkClient { };
    }
    // lib.optionalAttrs (c > 2) { parallelPerReplica = c / 2; };

  mkMaya =
    {
      model,
      context,
      c ? 1,
      vision ? false,
      vramMib ? [
        24000
        24000
      ],
    }:
    let
      name = anankeLib.serviceName { inherit model c context; };
    in
    {
      kind = "maya";
      inherit name vramMib;
      maxContext = context;
      inherit vision;
      client = anankeLib.mkClient { };
    }
    // lib.optionalAttrs (c > 1) { parallel = c; };

  mkXolotl =
    {
      model,
      context,
      c ? 1,
      vision ? false,
      vramMib ? [
        24000
        24000
      ],
    }:
    let
      name = anankeLib.serviceName { inherit model c context; };
    in
    {
      kind = "xolotl";
      inherit name vramMib;
      maxContext = context;
      inherit vision;
      client = anankeLib.mkClient { };
    };

  mkEngineService =
    {
      name,
      port,
      description,
      command,
      upstreamModel,
      placement,
      stopGrace ? null,
    }:
    {
      template = "command";
      inherit
        name
        port
        description
        command
        ;
      idle_timeout = "10m";
      priority = 70;
      allocation = {
        mode = "static";
        reserve_gb = 48;
      };
      devices = placement;
      health = {
        http = "/health";
        timeout = "10m";
      };
      openai_proxy.upstream_model = upstreamModel;
    }
    // lib.optionalAttrs (stopGrace != null) { stop_grace = stopGrace; };

  llamaModels = map mkLlamaModel [
    # gemma keeps its estimator-driven allocation rather than a measured pledge:
    # the packer reservation already sits above the measured peak (31b ~22,938/
    # 21,477 vs peak 22,682/21,210; 26b ~23,628 vs peak 22,036), and the rolling
    # correction tracks observed usage. gpu_headroom_mb would only gate placement,
    # not move the ledger, so no per-service figure is set here.
    # kv_unified shares one 240K pool across four slots; -n caps runaway
    # generations and --cache-ram 0 disables the host prompt cache.
    {
      model = "gemma-4-31b-it-qat";
      quant = "q4kxl";
      context = 240000;
      c = 4;
      file = "unsloth/gemma-4-31B-it-qat-GGUF/gemma-4-31B-it-qat-UD-Q4_K_XL.gguf";
      mmproj = "unsloth/gemma-4-31B-it-qat-GGUF/mmproj-F16.gguf";
      cache = "f16";
      kv = "f16kv";
      specN = 2;
      tensorSplit = true;
      flashAttn = true;
      draftModel = "${llmDir}/unsloth/gemma-4-31B-it-qat-GGUF/mtp-gemma-4-31B-it.gguf";
      metadata = {
        discord_visible = true;
        resident = true;
      };
      extras = {
        kv_unified = true;
        cache_idle_slots = false;
        extra_args = [
          "-n"
          "16384"
          "--cache-ram"
          "0"
          "--slot-prompt-similarity"
          "0.5"
        ];
        sampling = {
          temperature = 1.0;
          top_k = 64;
          top_p = 0.95;
          min_p = 0.05;
          repeat_penalty = 1.0;
        };
      };
      client = {
        class = "medium";
        reasoning = "none";
        maxOutputTokens = null;
      };
    }
    {
      model = "gemma-4-26b-a4b-it";
      quant = "q4kxl";
      context = 262144;
      file = "unsloth/gemma-4-26B-A4B-it-GGUF/gemma-4-26B-A4B-it-UD-Q4_K_XL.gguf";
      mmproj = "unsloth/gemma-4-26B-A4B-it-GGUF/mmproj-F16.gguf";
      cache = "q8_0";
      kv = "q8kv";
      flashAttn = true;
      discord = true;
      extras = gemma4Extras;
    }
  ];

  # Ceiling on any one card's pledge. The driver keeps ~432 MiB of each 24576
  # MiB 3090 for itself, leaving ~24143 MiB, and ananke refuses a pledge above
  # that even on an idle card. Models whose peak+500 lands past the ceiling
  # pledge this instead; every measured peak still sits below it.
  maxPledgeMib = 24000;

  strataCoder = {
    model = "qwen3.8-flash-next-coder";
    quant = "iq1m";
  };
  # vramMib: measured per-GPU pledges [gpu0, gpu1]. Strata streams KV through
  # host RAM, so the load delta over idle is small. round(peak+500,100) gives
  # 24400 for c10 and 24300 for the rest, so all of them sit at the ceiling.
  strataBase = strataCoder // {
    context = 131072;
    c = 2;
    vramMib = [
      maxPledgeMib
      maxPledgeMib
    ];
  };
  strataVariants = [
    {
      context = 49152;
      c = 10;
      vramMib = [
        maxPledgeMib
        maxPledgeMib
      ];
    }
    {
      context = 65536;
      c = 8;
      vramMib = [
        maxPledgeMib
        maxPledgeMib
      ];
    }
    {
      context = 65536;
      c = 4;
      vramMib = [
        maxPledgeMib
        maxPledgeMib
      ];
    }
  ];

  mayaBase = {
    model = "glm-5.3-flash-maya-m";
  };
  # c1-262k measured clean (peak+500). c2-65k could not be re-measured: its
  # pass-2 start was blocked by immich_ml holding gpu:0, and it crashes under
  # load on a CUDA launch failure — so it carries the c1 figure.
  mayaBaseProfile = mayaBase // {
    context = 262144;
    vramMib = [
      24000
      24000
    ];
  };
  mayaVariants = [
    {
      context = 65536;
      c = 2;
      vramMib = [
        24000
        24000
      ];
    }
  ];

  engineModels = [
    (mkStrata strataBase)
    (mkMaya mayaBaseProfile)
  ];

  lfmModel = mkLlamaModel {
    model = "lfm2.5-embedding-350m";
    quant = "q8";
    context = 2048;
    file = "LiquidAI/LFM2.5-Embedding-350M-GGUF/LFM2.5-Embedding-350M-Q8_0.gguf";
    extras = {
      modality = "embedding";
    };
  };

  strataModels = map (v: mkStrata (strataCoder // v)) strataVariants;
  mayaModels = map (v: mkMaya (mayaBase // v)) mayaVariants;

  # xolotl could not be measured: it fails to start (immich_ml holds gpu:0 and
  # the 180 GB CPU reservation leaves little slack). Keep the legacy pledge.
  xolotlModels = [
    (mkXolotl {
      model = "deepseek-v4.1-flash-1017-xq-v4";
      context = 65536;
      vramMib = [
        24000
        24000
      ];
    })
  ];

  # Swift/Inkling use one GPU each; these are paired per card. perGpuMib is the
  # measured pledge min(round(peak+500,100), maxPledgeMib); mkNinferSingle
  # derives vramGb from it.
  swiftBase = {
    model = "swift-1.5-qwen3.8-27b";
    quant = "iq3s";
    artifact = "swift15_iq3s_mtp.ninfer";
    upstreamModel = "swift-1.5-qwen3.8-27b-gsq-rco-iq3s";
    spec = "mtp";
    gdnStateFp16 = true;
  };
  swiftVariants = [
    {
      context = ninferContext;
      c = ninferConcurrency;
      kv = "rk8v4";
      perGpuMib = 23100;
    }
    {
      context = ninferLongContext;
      c = ninferLongConcurrency;
      kv = "rk4v4";
      perGpuMib = 23300;
    }
  ];
  swiftModels = lib.concatMap (
    v:
    map (gpu: mkNinferSingle (swiftBase // v // { inherit gpu; })) [
      0
      1
    ]
  ) swiftVariants;

  # round(peak+500,100) gives 24300, past the ceiling.
  inklingBase = {
    model = "inkling-2-mini";
    quant = "iq4xs";
    context = inklingContext;
    c = inklingConcurrency;
    kv = "rk4v4";
    perGpuMib = maxPledgeMib;
    artifact = ninferAll.inkling2Mini.artifact;
    upstreamModel = ninferAll.inkling2Mini.modelId;
    modelId = ninferAll.inkling2Mini.modelId;
    kvCapacity = null;
  };
  inklingModels = map (gpu: mkNinferSingle (inklingBase // { inherit gpu; })) [
    0
    1
  ];

  ninferSingleModels = swiftModels ++ inklingModels;

  # Qwen4 IQ3_S: one artifact, five profiles. rk4v4 halves KV for the 2.1M
  # pools at +0.5% PPL against BF16 at 16K (int8 is +0.09%).
  qwen4Base = {
    model = "qwen4-35b-a3b";
    quant = "iq3s";
    artifact = "Qwen4-35B-A3B-GSQ-RCO-IQ3_S-ninfer-v3.ninfer";
    ngramTable = "Qwen4-35B-A3B-ngram-table-IQ4_NL-ninfer-v3.ninfer";
  };
  # perGpuMib: measured per-GPU pledges [gpu0, gpu1]; the tensor-parallel cards
  # carry unequal shares (gpu0 holds the logits/output buffer). vramGb is derived
  # from the sum so the static reserve never sits below the placement pin.
  qwen4Models = [
    {
      c = 1;
      context = 1048576;
      kv = "int8";
      perGpuMib = [
        21400
        18500
      ];
    }
    {
      c = 2;
      context = 1048576;
      kv = "rk4v4";
      perGpuMib = [
        23200
        20200
      ];
    }
    {
      c = 4;
      context = 262144;
      kv = "int8";
      perGpuMib = [
        20300
        17300
      ];
    }
    {
      c = 8;
      context = 131072;
      kv = "int8";
      perGpuMib = [
        20700
        17600
      ];
    }
    {
      c = 8;
      context = 262144;
      kv = "rk4v4";
      perGpuMib = [
        22500
        19400
      ];
    }
  ];
  mkQwen4 = p: mkNinferTp (qwen4Base // p);
  ninferTpModels = map mkQwen4 qwen4Models;

  models =
    llamaModels
    ++ engineModels
    ++ [ lfmModel ]
    ++ strataModels
    ++ mayaModels
    ++ xolotlModels
    ++ ninferSingleModels
    ++ ninferTpModels;

  services =
    anankeLib.mkIndexedServices {
      basePort = llmBasePort;
      inherit models;
      builders.llama-cpp =
        port: m:
        anankeLib.mkLlmService {
          inherit (m) name;
          inherit port;
          model = "${llmDir}/${m.file}";
          mmproj = if m ? mmproj then "${llmDir}/${m.mmproj}" else null;
          extra = {
            jinja = true;
          }
          // m.extras;
        };
      # ananke drives the container itself, so the lifecycle, logs,
      # cleanup, and crash recovery are its rather than a shell script's.
      #
      # Bridge networking with a fixed container port: every vLLM image's
      # entrypoint binds `${listen_host}:${listen_port}`, which resolves to
      # `0.0.0.0:8000` inside, and ananke publishes the allocated loopback
      # port onto it.
      builders.strata =
        port: m:
        mkEngineService {
          inherit (m) name;
          inherit port;
          description = "Qwen3.8 Flash Next Coder on two Strata replicas.";
          command = [
            (mkStrataStart m)
            "\${port}"
          ];
          upstreamModel = engineModelNames.strata;
          placement = {
            placement = "gpu-only";
            placement_override = {
              "gpu:0" = builtins.elemAt m.vramMib 0;
              "gpu:1" = builtins.elemAt m.vramMib 1;
            };
          };
        };
      builders.maya =
        port: m:
        mkEngineService {
          inherit (m) name;
          inherit port;
          description = "GLM-5.3 Flash Maya-M on two GPUs (experimental).";
          command = [
            (mkMayaStart m)
            "\${port}"
          ];
          upstreamModel = engineModelNames.maya;
          stopGrace = "120s";
          placement = {
            placement = "hybrid";
            placement_override = {
              "gpu:0" = builtins.elemAt m.vramMib 0;
              "gpu:1" = builtins.elemAt m.vramMib 1;
              cpu = 95000;
            };
          };
        };
      builders.xolotl =
        port: m:
        mkEngineService {
          inherit (m) name;
          inherit port;
          description = "DeepSeek V4.1 Flash 1017 XQ V4 on two GPUs.";
          command = [
            (mkXolotlStart m)
            "\${port}"
          ];
          upstreamModel = engineModelNames.xolotl;
          stopGrace = "120s";
          placement = {
            placement = "hybrid";
            placement_override = {
              "gpu:0" = builtins.elemAt m.vramMib 0;
              "gpu:1" = builtins.elemAt m.vramMib 1;
              cpu = 180000;
            };
          };
        };
      builders.ninfer =
        port: m:
        anankeLib.mkContainerCommandService {
          inherit (m)
            name
            description
            upstreamModel
            vramGb
            perGpuMib
            ;
          inherit port;
          image = ninferImage.tag;
          gpuIndices = m.gpuIndices or [ m.gpuIndex ];
          command = [
            "serve"
            "/artifacts/${m.artifact}"
          ]
          ++ flagArgs (
            {
              "--host" = "\${listen_host}";
              "--port" = "\${listen_port}";
              "--devices" =
                if m.tensorParallel or false then
                  lib.concatMapStringsSep "," toString (m.gpuIndices or [ m.gpuIndex ])
                else
                  null;
              "--tensor-parallel" = m.tensorParallel or false;
              "--max-context" = m.maxContext;
              "--kv-capacity" = m.kvCapacity;
              "--max-concurrency" = m.maxConcurrency;
              "--kv-dtype" = m.kvDtype;
              "--model-id" = m.modelId or null;
              "--vision" = m.vision;
              "--ngram-table" = if m ? ngramTable then "/artifacts/${m.ngramTable}" else null;
              "--ngram-residency" = if m ? ngramTable then "disk" else null;
              "--spec" = m.spec;
              "--gdn-state-fp16" = m.gdnStateFp16;
            }
            // lib.optionalAttrs (m.spec != "none") {
              "--draft-tokens" = m.draftTokens;
              "--draft-min-p" = m.draftMinP or null;
              "--lm-head-draft" = m.spec == "mtp";
            }
          );
          network = "host";
          mounts = [ (anankeLib.roMount "${folders.ai.base}/ninfer-all-data" "/artifacts") ];
        };
    }
    ++ [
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

  firewallPorts = [ comfyuiPort ] ++ (lib.imap0 (i: _: llmBasePort + i) models);

  # The single resident model is the default LLM for everything else;
  # findSingle enforces exactly-one at eval time (paxcord checks at runtime).
  defaultModel =
    (lib.findSingle (m: m.extras.metadata.resident or false)
      (throw "ananke: no model carries metadata.resident = true")
      (throw "ananke: multiple models carry metadata.resident = true")
      models
    ).name;
in
{
  # This machine's additions to common/ai-inference/ananke.nix, as read-only options so
  # other modules (e.g. grafana.nix) can reference them without hardcoding.
  options.ai.ananke = {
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
    embeddingModel = lib.mkOption {
      type = lib.types.str;
      default = lfmModel.name;
      readOnly = true;
      description = "Service name of the shared embedding model other services depend on.";
    };
  };

  config = {
    # Rootless Podman keeps ComfyUI in the ai user's delegated cgroup tree.
    # Do not pass Docker's root-level --cgroup-parent path: it is not writable
    # from the ai user manager and would make the container fail to start.

    systemd.services.container-images = mkImageService {
      images = [ ninferImage ];
      user = "ai";
      runtimeUid = aiRuntimeUid;
      environment = {
        HOME = "/home/ai";
      };
      wants = [ "network-online.target" ];
    };

    services.ananke = {
      user = "ai";
      settings = {
        # Bind per-service reverse proxies on 0.0.0.0 too, so clients can reach
        # a model directly via `<host>:<port>` instead of just the multiplexer.
        daemon.allow_external_services = true;
        service = services;
      };
    };
    ai.ananke.clientModels = map anankeLib.mkClientModel (builtins.filter (m: m ? client) models);

    networking.firewall.allowedTCPPorts = firewallPorts;

    environment.systemPackages = [
      comfyuiShared.comfyuiRebuildScript
      comfyuiShared.comfyuiStartScript
      comfyuiShared.comfyuiStopScript
    ];
  };
}
