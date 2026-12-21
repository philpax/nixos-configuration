{
  config,
  lib,
  pkgs,
  ...
}:

let
  folders = import ../folders.nix;
  ai = import ../../common/ai-inference/lib { inherit pkgs; };
  inherit (ai) ninferAll;

  engines = import ./ananke/engines.nix {
    inherit pkgs ai;
    directory = folders.ai.base;
  };
  inherit (engines) maxPledgeMib;

  mkLlama = ai.mkLlamaModel folders.ai.llm;

  ninferImage = ai.mkPulledImage ({ name = "ninfer-all"; } // ninferAll.image);
  mkNinfer = ai.mkNinferModel {
    image = ninferImage.tag;
    directory = "${folders.ai.base}/ninfer-all-data";
  };
  # One copy per card.
  mkNinferPair =
    model:
    map (gpu: mkNinfer (model // { inherit gpu; })) [
      0
      1
    ];

  swift =
    variant:
    mkNinferPair (
      {
        model = "swift-1.5-qwen3.8-27b";
        quant = "iq3s";
        artifact = "swift15_iq3s_mtp.ninfer";
        upstreamModel = "swift-1.5-qwen3.8-27b-gsq-rco-iq3s";
        spec = "mtp";
        gdnStateFp16 = true;
      }
      // variant
    );

  # One IQ3_S artifact, tensor-parallel across both cards. rk4v4 halves KV for the 2.1M
  # pools at +0.5% PPL against BF16 at 16K (int8 is +0.09%).
  #
  # perGpuMib has one measured pledge per card, because the cards carry unequal shares: gpu0 holds
  # the logits/output buffer.
  qwen4 =
    variant:
    mkNinfer (
      {
        model = "qwen4-35b-a3b";
        quant = "iq3s";
        runtime = null;
        artifact = "Qwen4-35B-A3B-GSQ-RCO-IQ3_S-ninfer-v3.ninfer";
        ngramTable = "Qwen4-35B-A3B-ngram-table-IQ4_NL-ninfer-v3.ninfer";
        gpus = [
          0
          1
        ];
        spec = "dflash2";
        draftTokens = 4;
        draftMinP = 0.7;
        vision = true;
        gdnStateFp16 = true;
        client.class = "large";
      }
      // variant
    );

  # Muse Glimmer 1.5 30B is dense; each profile is one tensor-parallel copy over both
  # cards. TP decodes ~1.5x faster per stream than a single card (147.4 vs 95.8 tok/s)
  # and is the only way to reach the model's 1M position cap on these cards; the split is
  # pinned to 1,1 because the memory plan mis-measures the host-staged inter-card
  # transfers (no peer access). Vision runs from pinned host memory (overlay) to leave
  # the device 1.5 GiB more than the resident tower.
  museGlimmer =
    variant:
    mkNinfer (
      ninferAll.museGlimmer15
      // {
        gpus = [
          0
          1
        ];
        tensorSplit = "1,1";
        kvCapacity = null;
        vision = true;
        visionResidency = "overlay";
        spec = "none";
        client.class = "large";
      }
      // variant
    );

  # Mistral 5 Nano keeps 50.8 GiB of its weights (routed experts, image encoder blocks,
  # embedding and MTP) in pinned host RAM, so one copy tensor-parallel over both cards
  # shares that copy and splits the 512 routed experts between their expert caches.
  mistral =
    variant:
    mkNinfer (
      ninferAll.mistral5Nano
      // {
        gpus = [
          0
          1
        ];
        kv = "fp8";
        kvCapacity = null;
        expertResidency = "host";
        vision = true;
        visionResidency = "overlay";
        spec = "none";
        client.class = "large";
      }
      // variant
    );

  embeddingModel = mkLlama {
    model = "lfm2.5-embedding-350m";
    quant = "q8";
    context = 2048;
    file = "LiquidAI/LFM2.5-Embedding-350M-GGUF/LFM2.5-Embedding-350M-Q8_0.gguf";
    extras.modality = "embedding";
  };

  comfyuiPort = 8188;
in
{
  options.ai.ananke = {
    defaultModel = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      # findSingle enforces exactly-one at eval time (paxcord checks at runtime).
      default =
        (lib.findSingle (model: model.metadata.resident or false)
          (throw "ananke: no model carries metadata.resident = true")
          (throw "ananke: multiple models carry metadata.resident = true")
          config.ai.ananke.models
        ).name;
      description = "Name of the resident model: the default LLM for services that don't pick one explicitly.";
    };
    embeddingModel = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = embeddingModel.name;
      description = "Service name of the shared embedding model other services depend on.";
    };
  };

  config = {
    ai.containerImages = [ ninferImage ];

    # Single-GPU pledges are the measured min(round(peak+500,100), maxPledgeMib).
    ai.ananke.models = [
      # gemma keeps its estimator-driven allocation rather than a measured pledge:
      # the packer reservation already sits above the measured peak (31b ~22,938/
      # 21,477 vs peak 22,682/21,210; 26b ~23,628 vs peak 22,036), and the rolling
      # correction tracks observed usage. gpu_headroom_mb would only gate placement,
      # not move the ledger, so no per-service figure is set here.
      # kv_unified shares one 240K pool across four slots; -n caps runaway
      # generations and --cache-ram 0 disables the host prompt cache.
      (mkLlama {
        model = "gemma-4-31b-it-qat";
        quant = "q4kxl";
        context = 240000;
        c = 4;
        file = "unsloth/gemma-4-31B-it-qat-GGUF/gemma-4-31B-it-qat-UD-Q4_K_XL.gguf";
        mmproj = "unsloth/gemma-4-31B-it-qat-GGUF/mmproj-F16.gguf";
        draftModel = "unsloth/gemma-4-31B-it-qat-GGUF/mtp-gemma-4-31B-it.gguf";
        cache = "f16";
        kv = "f16kv";
        specN = 2;
        tensorSplit = true;
        flashAttn = true;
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
          reasoning = "none";
          maxOutputTokens = null;
        };
      })
      (mkLlama {
        model = "gemma-4-26b-a4b-it";
        quant = "q4kxl";
        context = 262144;
        file = "unsloth/gemma-4-26B-A4B-it-GGUF/gemma-4-26B-A4B-it-UD-Q4_K_XL.gguf";
        mmproj = "unsloth/gemma-4-26B-A4B-it-GGUF/mmproj-F16.gguf";
        cache = "q8_0";
        kv = "q8kv";
        flashAttn = true;
        metadata.discord_visible = true;
        # Google's recommended defaults.
        extras = {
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
      })

      (engines.mkStrata {
        context = 131072;
        c = 2;
      })
      (engines.mkMaya { context = 262144; })

      embeddingModel

      # Strata streams KV through host RAM, so the load delta over idle is small.
      # round(peak+500,100) gives 24400 for c10 and 24300 for the rest, so all of
      # them sit at the pledge ceiling.
      (engines.mkStrata {
        context = 49152;
        c = 10;
      })
      (engines.mkStrata {
        context = 65536;
        c = 8;
      })
      (engines.mkStrata {
        context = 65536;
        c = 4;
      })
      # Could not be re-measured: its pass-2 start was blocked by immich_ml holding
      # gpu:0, and it crashes under load on a CUDA launch failure — so it carries the
      # c1 figure, which measured clean.
      (engines.mkMaya {
        context = 65536;
        c = 2;
      })
      # Could not be measured: it fails to start (immich_ml holds gpu:0 and the 180 GB
      # CPU reservation leaves little slack).
      (engines.mkXolotl { context = 65536; })
    ]
    # The throughput profile, then the long-context one: rk4v4's 17,920 B/token (against
    # rk8v4's 26,112) is what makes five full 96K lanes fit on a 24 GiB 3090. Ananke evicts
    # whichever Swift profile is idle when the other starts.
    ++ swift {
      context = 45056;
      c = 7;
      kv = "rk8v4";
      perGpuMib = 23100;
    }
    ++ swift {
      context = 98304;
      c = 5;
      kv = "rk4v4";
      perGpuMib = 23300;
    }
    ++ mkNinferPair (
      ninferAll.inkling2Mini
      // {
        # Inkling 2 Mini's per-lane ceiling with seven lanes on a 24 GiB 3090,
        # measured on 2026-11-23 against release 2026-11-23.7 (c3e6ea1):
        # 80,896 starts at runtime 7.94 GiB with 251 MiB free; seven concurrent
        # 128-token requests decode at 25.1 tok/s each (172.4 aggregate). The
        # eight-lane profile caps at 65,472 and decodes 23.2 each (181.1), so
        # this trades two sessions and 4.8% aggregate for 23.6% more context.
        # 81,120 starts but is a fragile page-group edge (81,088 fails).
        # `--no-prefix-reuse` reaches 90,112, but every turn would re-prefill the
        # whole prompt.
        context = 80896;
        c = 7;
        kv = "rk4v4";
        # The family keeps its own per-sequence cache.
        kvCapacity = null;
        # round(peak+500,100) gives 24300, past the ceiling.
        perGpuMib = maxPledgeMib;
      }
    )
    ++ map qwen4 [
      {
        c = 1;
        context = 1048576;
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
        perGpuMib = [
          20300
          17300
        ];
      }
      {
        c = 8;
        context = 131072;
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
    ]
    # Muse Glimmer 1.5 30B, dense NVFP4 with its vision tower and DFlash2 drafter. One
    # tensor-parallel copy per profile over both cards, pinned to a 1,1 split; TP is the
    # only way to reach the model's 1M position cap here. Vision runs in overlay (host-
    # pinned tower blocks). The KV pool is explicit (max-context x max-concurrency) and
    # the three profiles sit on the memory frontier of the ~22.76 GiB per card the
    # planner budgets. The drafter caps --max-concurrency at 8, so only the 4-lane
    # profile carries one; the engine does not draft in multi-sequence decode anyway,
    # and omitting it on the mid and aggregate lanes frees ~2.2 GiB of GPU-0 weights
    # that buy their context and lanes. NVFP4 KV throughout (bf16 at 1M does not fit).
    # Pledges are round(peak+500,100) from measured idle/vision peaks, capped at
    # maxPledgeMib.
    # c4-1m is the deep lane: four 1M-context lanes with DFlash2 7 + lookup8 (88/267
    # accepted, 107.9 tok/s single-stream; 46.0 per lane batched, 159.4 wall / 184.2
    # sum). Peaks 22,272/18,906 MiB.
    # c9-655k is the mid-manifold: nine 640K-context lanes, no drafter (over the cap);
    # 40.3 tok/s per lane (285.3 wall / 363.1 sum), 51.2 single-stream plain. Peaks
    # 22,634/21,284 MiB.
    # c16-425k is the aggregate lane: 389.1 wall / 537.8 sum tok/s at 33.3 per lane over
    # 16x416K-context lanes; its token embedding sits in pinned host memory, which frees
    # ~0.7 GiB per card with no measurable TPS cost. Peaks 23,650/22,300 MiB.
    ++ map museGlimmer [
      {
        context = 1048576;
        c = 4;
        kv = "nvfp4";
        spec = "dflash2";
        draftTokens = 7;
        lookupNgram = 8;
        perGpuMib = [
          22800
          19400
        ];
      }
      {
        context = 655360;
        c = 9;
        kv = "nvfp4";
        perGpuMib = [
          23100
          21800
        ];
      }
      {
        context = 425984;
        c = 16;
        kv = "nvfp4";
        extra = "embhost";
        embeddingResidency = "host";
        perGpuMib = [
          maxPledgeMib
          22800
        ];
      }
    ]
    # Mistral 5 Nano Preview, MXFP4 95B MoE with host experts. Both cards carry one
    # tensor-parallel copy: the second card adds expert cache and bus bandwidth, not KV,
    # so each profile keeps 1,048,576 total context positions. The 57 GiB artifact pins
    # 50.8 GiB of weights (experts, image blocks, embedding, MTP) in host RAM (~60 GiB RSS).
    # Peaks at 0.9x per-lane fills and vision: c1-1m 23,826/23,594 MiB, c4-262k
    # 23,826/23,596, c8-131k 23,826/23,596; the elastic cache leaves ~500 MiB free on
    # each 3090, so all three reach the pledge ceiling. Full fills of 943,718 tokens took
    # 370s/299s/283s; expert cache hit rates 90.9/95.0/95.1%, with no file or SSD reads.
    # c1 uses MTP2 + lookup (65/77 drafts accepted, 169.6 tok/s single); c4/c8 omit the
    # drafter (150.2 and 168.7 tok/s aggregate at four and eight lanes).
    ++ map mistral [
      {
        context = 1048576;
        c = 1;
        spec = "mtp";
        draftTokens = 2;
        draftMinP = 0.5;
        lookupNgram = 8;
        perGpuMib = [
          maxPledgeMib
          maxPledgeMib
        ];
      }
      {
        context = 262144;
        c = 4;
        perGpuMib = [
          maxPledgeMib
          maxPledgeMib
        ];
      }
      {
        context = 131072;
        c = 8;
        perGpuMib = [
          maxPledgeMib
          maxPledgeMib
        ];
      }
    ];

    ai.comfyui.directory = folders.ai.comfyui;

    # Models and engines are read from ssd0.
    redline.ssd0.services = [ "ananke" ];

    services.ananke = {
      user = "ai";
      settings = {
        # Bind per-service reverse proxies on 0.0.0.0 too, so clients can reach
        # a model directly via `<host>:<port>` instead of just the multiplexer.
        daemon.allow_external_services = true;
        # After the models, whose ports follow from their order.
        service = lib.mkAfter [
          {
            template = "command";
            name = "comfyui";
            port = comfyuiPort;
            # `${port}` is the loopback port Ananke allocates for the container, and proxies.
            command = [
              "${config.ai.comfyui.start}/bin/comfyui-start"
              "--foreground"
              "--port"
              "\${port}"
            ];
            shutdown_command = [ "${config.ai.comfyui.stop}/bin/comfyui-stop" ];
            idle_timeout = "30m";
            # Dynamic VRAM so other models can share the pool while ComfyUI is idle.
            allocation = {
              mode = "dynamic";
              min_vram_gb = 2.0;
              max_vram_gb = 20.0;
            };
            health.http = "/system_stats";
          }
        ];
      };
    };

    networking.firewall.allowedTCPPorts = [
      comfyuiPort
    ]
    ++ lib.imap0 (index: _: config.ai.ananke.basePort + index) config.ai.ananke.models;
  };
}
