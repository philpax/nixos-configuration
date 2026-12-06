# Shared helpers for machines running a hand-built ananke checkout
# (https://github.com/philpax/ananke). Used by redline/ai/ananke.nix and
# mindgame/services/ananke.nix.
{ lib }:
let
  # The `[service.container]` block, shared by `mkContainerCommandService`
  # and by `llama-cpp` services passing one through `extra`.
  mkContainerBlock =
    { image
    , network ? "host"
    , containerPort ? null
    , ipc ? null
    , mounts ? [ ]
    , envPassthrough ? [ ]
      # Expanded once per GPU ananke's placement picks, so the container
      # sees exactly the devices the allocator reserved for it.
    , gpuDevice ? "nvidia.com/gpu=\${id}"
    , runtime ? "podman"
    }:
    { inherit image network runtime; }
    // lib.optionalAttrs (gpuDevice != null) { gpu_device = gpuDevice; }
    // lib.optionalAttrs (containerPort != null) { container_port = containerPort; }
    // lib.optionalAttrs (ipc != null) { inherit ipc; }
    // lib.optionalAttrs (mounts != [ ]) { inherit mounts; }
    // lib.optionalAttrs (envPassthrough != [ ]) { env_passthrough = envPassthrough; };

  # A read-only bind mount, the shape model and artifact mounts want.
  roMount = source: target: { inherit source target; read_only = true; };
  # Canonical client-facing metadata. A model is exposed to makima/Polytoken
  # only when its entry carries a `client` attr; `update-ai.py` reads it
  # through `mkClientModel`.
  mkClient =
    { class ? "medium"
    , reasoning ? "thinking"
    , maxOutputTokens ? 32768
    }:
    {
      inherit class;
      reasoning = { type = reasoning; };
    }
    // lib.optionalAttrs (maxOutputTokens != null) { max_output_tokens = maxOutputTokens; };

  # Canonical service id:
  # <model>-<quant>-<runtime>-<spec>-<kv>-<extra>-gpuN-cN-<ctx>.
  # The context label is derived from the token count: decimal thousands up
  # to 1M, then whole millions (1048576 -> 1m, 262144 -> 262k).
  ctxLabel = n:
    if n >= 1000000
    then "${toString (builtins.div n 1000000)}m"
    else "${toString (builtins.div n 1000)}k";

  # KV token for names: int8 is the default and omitted; NVFP4 is spelled
  # `nvfp4kv` so it does not collide with the weight-quant token.
  kvLabel = kv:
    if kv == null || kv == "int8" then null
    else if kv == "nvfp4" then "nvfp4kv"
    else kv;

  serviceName =
    { model
    , quant ? null
    , runtime ? null
    , spec ? null
    , kv ? null
    , extra ? null
    , gpu ? null
    , c
    , context
    }:
    lib.concatStringsSep "-" (builtins.filter (x: x != null) [
      model quant runtime spec kv extra
      (if gpu != null then "gpu${toString gpu}" else null)
      "c${toString c}"
      (ctxLabel context)
    ]);

  # Shared ninfer id. Swift/Inkling append the GPU; Qwen4 omits kv=int8.
  ninferName =
    { model, quant, context, c, kv, spec ? "none", draftTokens ? 3
    , gpu ? null, extra ? null, runtime ? "ninfer"
    }:
    serviceName {
      inherit model quant c context gpu extra runtime;
      kv = kvLabel kv;
      spec =
        if spec == "none" then null
        else if spec == "mtp" then "mtp${toString draftTokens}"
        else spec;
    };

  # Kinds whose client context is a per-request ceiling rather than a
  # llama.cpp context divided across slots.
  engineKinds = [ "ninfer" "strata" "maya" "xolotl" "basalt" ];

  # llama.cpp entry. `extras` carries only the model-specific knobs; context,
  # parallelism, cache type, MTP and the tensor split are folded in.
  mkLlamaModel =
    { model
    , quant
    , context
    , file
    , mmproj ? null
    , c ? 1
    , parallel ? c
    , cache ? null
    , kv ? null
    , specN ? null
    , draftModel ? null
    , tensorSplit ? false
    , flashAttn ? false
    , discord ? false
    , metadata ? null
    , extras ? { }
    , client ? null
    }:
    let
      spec = if specN != null then "mtp${toString specN}" else null;
      nameContext = if (extras.kv_unified or false) then context else context / parallel;
      name = serviceName { inherit model quant kv spec c; context = nameContext; };
    in
    {
      kind = "llama-cpp";
      inherit name file;
      extras =
        { inherit context; }
        // lib.optionalAttrs (parallel != 1) { inherit parallel; }
        // lib.optionalAttrs (cache != null) { cache_type_k = cache; cache_type_v = cache; }
        // lib.optionalAttrs (specN != null) {
          spec_type = "draft-mtp";
          spec_draft_n_max = specN;
        }
        // lib.optionalAttrs (draftModel != null) { draft_model = draftModel; }
        // lib.optionalAttrs tensorSplit { devices = { split = "tensor"; }; }
        // lib.optionalAttrs flashAttn { flash_attn = true; }
        // lib.optionalAttrs (metadata != null) { inherit metadata; }
        // lib.optionalAttrs (metadata == null && discord) {
          metadata = { discord_visible = true; };
        }
        // extras;
    }
    // lib.optionalAttrs (mmproj != null) { inherit mmproj; }
    // lib.optionalAttrs (client != null) { client = mkClient client; };

  # vLLM entry. The image, args and env stay per-model.
  mkVllmModel =
    { model
    , quant
    , context
    , c
    , spec ? null
    , kv ? null
    , image
    , cacheName
    , upstreamModel
    , args
    , vramGb
    , perGpuMib
    , gpuIndices ? [ 0 1 ]
    , env ? { }
    , modality ? null
    , client ? null
    }:
    let name = serviceName { inherit model quant spec kv c context; runtime = "vllm"; }; in
    {
      kind = "vllm";
      inherit name image cacheName args env;
      description = name;
      upstream_model = upstreamModel;
      vram_gb = vramGb;
      per_gpu_mib = perGpuMib;
      gpu_indices = gpuIndices;
    }
    // lib.optionalAttrs (modality != null) { inherit modality; }
    // lib.optionalAttrs (client != null) { client = mkClient client; };

in
{
  # Read-only bind mounts are shared with the hosts' model builders.
  inherit roMount;
  inherit mkClient serviceName kvLabel ninferName mkLlamaModel mkVllmModel;

  ports = {
    openai = 7070;
    management = 7071;
  };

  # A `template = "llama-cpp"` service. Fields besides model/mmproj vary
  # too much per model to name here, so they go through `extra` — including
  # `launcher` and `container`, which are mutually exclusive.
  mkLlmService =
    { name
    , port
    , model
    , mmproj ? null
    , extra ? { }
    , idleTimeout ? "10m"
    }:
    { template = "llama-cpp"; inherit name port model; idle_timeout = idleTimeout; }
    // lib.optionalAttrs (mmproj != null) { inherit mmproj; }
    // extra;

  # Assigns each `models` entry a port (`basePort + index`) and builds it
  # with the entry in `builders` named by its `kind`, defaulting to
  # `llama-cpp`.
  mkIndexedServices =
    { basePort
    , models
    , builders
    }:
    lib.imap0
      (index: m:
        let kind = m.kind or "llama-cpp"; in
        (builders.${kind} or (throw "no builder for kind `${kind}`"))
          (basePort + index)
          m)
      models;

  # Projects `{ "--flag" = value; }` into argv. `true` emits a bare flag,
  # `false`/`null` omits it, anything else emits flag then value. Attribute
  # order is alphabetical, which is why this suits named flags rather than
  # positional arguments.
  flagArgs = attrs:
    lib.concatLists (lib.mapAttrsToList
      (flag: value:
        if value == null || value == false then [ ]
        else if value == true then [ flag ]
        else [ flag (toString value) ])
      attrs);

  # Projects an ananke model entry into the client-facing shape consumed by
  # `update-ai.py`. A model is exposed to clients (makima/Polytoken) iff its
  # entry carries a `client` attr; this helper derives `context_window` and
  # `supports_vision` from the runtime fields rather than duplicating them,
  # then merges the per-model `client` overrides (class, roles, reasoning,
  # max_output_tokens).
  #
  # `context_window` derivation, by runtime kind:
  #   ninfer, strata, maya, xolotl, basalt → `maxContext` (the reservation is exact).
  #   llama-cpp → `context / parallel`, unless `kv_unified` (the slots
  #              share one KV pool, so the full context survives).
  # `supports_vision` derivation:
  #   ninfer, strata, maya, xolotl, basalt → the `vision` flag.
  #   llama-cpp → an `mmproj` is present.
  mkClientModel = m:
    let
      kind = m.kind or "llama-cpp";
      extras = m.extra or m.extras or { };
      totalContext =
        if builtins.elem kind engineKinds then m.maxContext
        else extras.context or (throw "mkClientModel: llama-cpp model `${m.name}` needs extras.context");
      parallel = extras.parallel or 1;
      kvUnified = extras.kv_unified or false;
      context_window =
        if kind == "llama-cpp" && !kvUnified then totalContext / parallel
        else totalContext;
      supports_vision =
        if builtins.elem kind engineKinds then m ? vision && m.vision != false && m.vision != null
        else m ? mmproj && m.mmproj != null;
    in
    {
      inherit (m) name;
      inherit context_window supports_vision;
    } // m.client;

  # `allowExternalServices` defaults to `false` (loopback-only per-service
  # reverse proxies): the openai_api multiplexer already routes by
  # `model` name internally, and those proxies carry no auth of their own.
  mkAnankeConfig =
    { pkgs
    , openaiPort
    , managementPort
    , anankeDir
    , services
    , allowExternalManagement ? true
    , allowExternalServices ? false
    }:
    let
      ananke_config = {
        daemon = {
          management_listen = "0.0.0.0:${toString managementPort}";
          allow_external_management = allowExternalManagement;
          allow_external_services = allowExternalServices;
          data_dir = "${anankeDir}/data";
        };
        openai_api.listen = "0.0.0.0:${toString openaiPort}";
        service = services;
      };
    in
    {
      inherit ananke_config;
      configFile = (pkgs.formats.toml { }).generate "ananke-config.toml" ananke_config;
    };

  # `template = "command"` service whose workload runs in a container
  # ananke drives itself. ananke owns the lifecycle, so there is no script,
  # no `shutdown_command`, and no shell to hand a `PATH` — `env` is only
  # what the workload itself reads.
  #
  # `command` is the in-container argv, and should bind `${listen_host}` and
  # `${listen_port}`. Under `network = "host"` those resolve to `127.0.0.1`
  # and the allocated port; under `bridge` to `0.0.0.0` and
  # `containerPort`, with ananke publishing
  # `127.0.0.1:<allocated>:<containerPort>`. Bridge requires both.
  mkContainerCommandService =
    { name
    , port
    , image
    , command
    , upstreamModel
    , vramGb
    , perGpuMib
    , gpuIndices ? [ 0 ]
    , network ? "host"
    , containerPort ? null
    , ipc ? null
    , mounts ? [ ]
    , env ? { }
    , envPassthrough ? [ ]
    , gpuDevice ? "nvidia.com/gpu=\${id}"
    , runtime ? "podman"
    , description ? null
    , modality ? null
    , idleTimeout ? "10m"
    # Above ananke's default priority (50) — these backends' cold start is
    # expensive enough to be worth protecting from eviction.
    , priority ? 70
    , healthTimeout ? "10m"
    }:
    let
      mkPlacementEntry = idx: lib.nameValuePair "gpu:${toString idx}" perGpuMib;
      placementOverride = lib.listToAttrs (map mkPlacementEntry gpuIndices);
    in
    {
      template = "command";
      inherit name port command;
      idle_timeout = idleTimeout;
      inherit priority;
      allocation = {
        mode = "static";
        reserve_gb = vramGb;
      };
      devices = {
        placement = "gpu-only";
        placement_override = placementOverride;
      };
      health = {
        http = "/health";
        timeout = healthTimeout;
      };
      openai_proxy = {
        upstream_model = upstreamModel;
      };
      container = mkContainerBlock {
        inherit image network containerPort ipc mounts envPassthrough gpuDevice runtime;
      };
    }
    # Elided when empty rather than emitted as a bare `[service.env]`.
    // lib.optionalAttrs (env != { }) { inherit env; }
    // lib.optionalAttrs (description != null) { inherit description; }
    // lib.optionalAttrs (modality != null) { inherit modality; };

  # `binaryPath` defaults to a cargo-built checkout — Nix wires up the
  # service but doesn't build ananke.
  mkAnankeSystemdService =
    { pkgs
    , anankeDir
    , configFile
    , user
    , group ? user
    , binaryPath ? "${anankeDir}/target/debug/ananke"
    , after ? [ "network.target" ]
    , wants ? [ ]
    , requires ? [ ]
    , path ? [ ]
    , environment ? { }
    , runtimeUid ? null
    }:
    let
      runtimeUnit = lib.optional (runtimeUid != null) "user@${toString runtimeUid}.service";
      startScript = pkgs.writeShellScript "ananke-start" ''
        set -euo pipefail
        export XDG_RUNTIME_DIR="/run/user/$(${pkgs.coreutils}/bin/id -u)"
        exec ${lib.escapeShellArg binaryPath} --config ${lib.escapeShellArg configFile}
      '';
    in
    {
      description = "Ananke";
      after = after ++ runtimeUnit;
      wants = wants ++ runtimeUnit;
      requires = requires ++ runtimeUnit;
      path = path ++ [ "/run/wrappers" ];
      inherit environment;
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        User = user;
        Group = group;
        WorkingDirectory = anankeDir;
        ExecStart = "${startScript}";
        Restart = "always";
        RestartSec = "10s";
      };
    };
}
