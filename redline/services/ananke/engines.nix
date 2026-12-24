# The Strata-family engines, built in place under `directory` and run as host processes across both
# GPUs. Each is a Python server in front of a native engine that it starts from a JSON config.
{
  pkgs,
  directory,
  ai,
}:
let
  inherit (pkgs) lib;
  toolchain = import ./engine-toolchain.nix { inherit pkgs; };

  python = pkgs.python3.withPackages (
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
  libraryPath = "/run/opengl-driver/lib:${
    lib.makeLibraryPath [
      pkgs.stdenv.cc.cc.lib
      pkgs.zlib
    ]
  }";

  # Ceiling on any one card's pledge. The driver keeps ~432 MiB of each 24576
  # MiB 3090 for itself, leaving ~24143 MiB, and ananke refuses a pledge above
  # that even on an idle card. Models whose peak+500 lands past the ceiling
  # pledge this instead; every measured peak still sits below it.
  maxPledgeMib = 24000;

  # These engines fill both cards, so each pledges the ceiling on both.
  mkEngine =
    {
      engine,
      model,
      quant ? null,
      runtime ? null,
      context,
      c ? 1,
      vision ? false,
      description,
      # What the server calls the model.
      upstreamModel,
      server,
      # runtime directory -> the server's configuration
      serverConfig,
      # runtime directory -> shell to run before the server
      setup ? (_: ""),
      # RAM pledge, for engines that keep experts there.
      cpuMib ? null,
      stopGrace ? null,
    }:
    let
      name = ai.serviceName {
        inherit
          model
          quant
          runtime
          c
          context
          ;
      };
      runtimeDir = "${directory}/ananke-runtime/${engine}/${name}";
      configFile = pkgs.writeText "${name}.json" (
        builtins.toJSON (
          {
            model_name = upstreamModel;
            log = "${runtimeDir}/engine.log";
          }
          // serverConfig runtimeDir
        )
      );
      start = pkgs.writeShellScript "${name}-start" ''
        set -eu
        mkdir -p ${lib.escapeShellArg runtimeDir}
        ${setup runtimeDir}export LD_LIBRARY_PATH="${libraryPath}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
        exec ${python}/bin/python ${server} --engine strata --config ${configFile} --host 127.0.0.1 --port "$1"
      '';
    in
    {
      inherit name;
      service =
        port:
        ai.mkCommandService {
          inherit
            name
            port
            description
            upstreamModel
            ;
          command = [
            start
            "\${port}"
          ];
          devices = {
            placement = if cpuMib != null then "hybrid" else "gpu-only";
            placement_override = {
              "gpu:0" = maxPledgeMib;
              "gpu:1" = maxPledgeMib;
            }
            // lib.optionalAttrs (cpuMib != null) { cpu = cpuMib; };
          };
          reserveGb = 48;
        }
        // lib.optionalAttrs (stopGrace != null) { stop_grace = stopGrace; };
      client = ai.mkClient {
        contextWindow = context;
        supportsVision = vision;
      };
    };
in
{
  inherit maxPledgeMib;

  mkStrata =
    { context, c }:
    let
      source = "${directory}/strata-src";
      data = "${directory}/strata";
      gguf =
        part: "${data}/models/coder-IQ1_M/Qwen3.8-Flash-Next-GSQ-RCO-IQ1_M-0000${part}-of-00002.gguf";
      replicas = 2;
    in
    mkEngine {
      engine = "strata";
      runtime = "strata";
      model = "qwen3.8-flash-next-coder";
      quant = "iq1m";
      inherit context c;
      vision = true;
      description = "Qwen3.8 Flash Next Coder on two Strata replicas.";
      upstreamModel = "qwen3.8-flash-next-coder-iq1_m";
      server = "${source}/serve/server.py";
      setup = runtimeDir: ''
        rm -f ${lib.escapeShellArg "${runtimeDir}/experts"}
        export STRATA_REPLICA_START=serial
      '';
      serverConfig =
        runtimeDir:
        {
          exe = toString (
            toolchain.wrap {
              name = "strata-engine";
              exe = "${source}/engine/strata";
            }
          );
          cwd = source;
          tokenizer = "${data}/packs/coder-iq1_m/tokenizer";
          cors_origins = [ "*" ];
          allowed_hosts = [ "*" ];
          gpu = [
            0
            1
          ];
          inherit replicas;
          args = [
            "--pack"
            "${data}/packs/coder-iq1_m"
            "--native"
            (gguf "1")
            "--ple-gguf"
            (gguf "2")
            "--expert-profile"
            "${source}/data/expert-profile-coder.bin"
            "--expert-cache"
            "auto"
            "--prefill"
            "auto"
            "--spec"
            "4"
            "--spec-min-p"
            "0.5"
            "--mtp"
            "${data}/mtp/rt"
            "--max-context"
            (toString context)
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
            "${runtimeDir}/experts"
          ];
          vision = {
            exe = toString (
              toolchain.wrap {
                name = "strata-vision-engine";
                exe = "${source}/engine/strata-vision";
              }
            );
            mmproj = "${data}/models/mmproj-Qwen3.8-Flash-Next-BF16.gguf";
            model = gguf "1";
            gpu = true;
            max_tokens = 1024;
          };
        }
        // lib.optionalAttrs (c > replicas) { parallel = c / replicas; };
    };

  mkMaya =
    {
      context,
      c ? 1,
    }:
    let
      source = "${directory}/maya-src";
      data = "${directory}/maya-data/models/Maya-M";
    in
    mkEngine {
      engine = "maya";
      model = "glm-5.3-flash-maya-m";
      inherit context c;
      description = "GLM-5.3 Flash Maya-M on two GPUs (experimental).";
      upstreamModel = "glm-5.3-flash";
      server = "${source}/serve/server.py";
      cpuMib = 95000;
      stopGrace = "120s";
      serverConfig = _: {
        exe = toString (
          toolchain.wrap {
            name = "maya-engine";
            exe = "${source}/build/maya";
            # Maya's ELF interpreter is the system glibc, older than the one it links against.
            loader = true;
          }
        );
        cwd = source;
        tokenizer = "${data}/pack/tokenizer";
        cors_origins = [ "*" ];
        gpu = [
          0
          1
        ];
        env = {
          MAYA_GLM_RAM_GB = "80";
        }
        // lib.optionalAttrs (c > 1) { MAYA_GLM_SEQ_CTX = toString context; };
        sampling = {
          temperature = 1.0;
          top_p = 0.95;
        };
        reasoning_effort = "max";
        args = [
          "--glm-pack"
          "${data}/pack"
          "--max-context"
          (toString context)
          "--expert-cache"
          "auto"
          "--prefill"
          "auto"
          "--kv-streaming"
          "on"
          "--expert-profile"
          "${source}/data/expert-profile-glm.bin"
        ]
        ++ lib.optionals (c > 1) [
          "--parallel"
          (toString c)
        ];
      };
    };

  mkXolotl =
    { context }:
    let
      source = "${directory}/xolotl-src";
      model = "${directory}/xolotl-data/model";
    in
    mkEngine {
      engine = "xolotl";
      model = "deepseek-v4.1-flash-1017-xq-v4";
      inherit context;
      description = "DeepSeek V4.1 Flash 1017 XQ V4 on two GPUs.";
      upstreamModel = "deepseek-v41-flash-1017-xq-v4";
      server = "${source}/tools/v41/serve/serve_ds41.py";
      cpuMib = 180000;
      stopGrace = "120s";
      setup = _: ''
        export STRATA_TEXT_LOG=0
      '';
      serverConfig = _: {
        exe = toString (
          toolchain.wrap {
            name = "xolotl-engine";
            exe = "${source}/build-ds41-nix/ds41_generate";
          }
        );
        cwd = source;
        tokenizer = "${model}/tokenizer";
        args = [
          "-m"
          "${model}/v4/V41-XQ-1017-v4.gguf"
          "--backend"
          "cuda"
          "--experts"
          "gpu"
          "--engram"
          "${directory}/xolotl-data/engram"
          "--rank"
          "${model}/v4/rank-1017-v4.bin"
          "--ctx"
          (toString context)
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
          STRATA_SERVE_DSPARK = "${model}/V41-MTP-Vision-1017.Q2_K.gguf";
        };
        sampling = {
          temperature = 1.0;
          top_p = 1.0;
        };
      };
    };
}
