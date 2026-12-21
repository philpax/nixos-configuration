# Constructors for the models in `ai.ananke.models`. Each returns
#   name      its Ananke service name, <model>-<quant>-<runtime>-<spec>-<kv>-<extra>-gpuN-cN-<ctx>
#   service   port -> its entry in Ananke's service list
#   client    what Makima and Polytoken need to know about it; null hides it from them
#   metadata  what it tells Ananke's own consumers (llama.cpp models only)
# A machine with its own engine builds the same shape from the helpers here.
{ lib }:
let
  # Decimal thousands up to 1M, then whole millions (1048576 -> 1m, 262144 -> 262k).
  ctxLabel = n: if n >= 1000000 then "${toString (n / 1000000)}m" else "${toString (n / 1000)}k";

  # int8 is the default and omitted; NVFP4 is spelled `nvfp4kv` so it does not collide with the
  # weight-quant token.
  kvLabel =
    kv:
    {
      int8 = null;
      nvfp4 = "nvfp4kv";
    }
    .${kv} or kv;
in
rec {
  serviceName =
    {
      model,
      quant ? null,
      runtime ? null,
      spec ? null,
      kv ? "int8",
      extra ? null,
      gpu ? null,
      c,
      context,
    }:
    lib.concatStringsSep "-" (
      lib.filter (part: part != null) [
        model
        quant
        runtime
        spec
        (kvLabel kv)
        extra
        (if gpu != null then "gpu${toString gpu}" else null)
        "c${toString c}"
        (ctxLabel context)
      ]
    );

  mkClient =
    {
      contextWindow,
      supportsVision,
      class ? "medium",
      reasoning ? "thinking",
      maxOutputTokens ? 32768,
    }:
    {
      context_window = contextWindow;
      supports_vision = supportsVision;
      inherit class;
      reasoning.type = reasoning;
    }
    // lib.optionalAttrs (maxOutputTokens != null) { max_output_tokens = maxOutputTokens; };

  # Projects `{ "--flag" = value; }` into argv. `true` emits a bare flag, `false`/`null` omits it,
  # anything else emits flag then value.
  flagArgs =
    flags:
    lib.concatLists (
      lib.mapAttrsToList (
        flag: value:
        if value == null || value == false then
          [ ]
        else if value == true then
          [ flag ]
        else
          [
            flag
            (toString value)
          ]
      ) flags
    );

  # A service whose process Ananke runs as `command`. The reservation in `devices` is fixed, so
  # `reserveGb` only has to be no smaller.
  mkCommandService =
    {
      name,
      port,
      description,
      command,
      upstreamModel,
      devices,
      reserveGb,
    }:
    {
      template = "command";
      inherit
        name
        port
        description
        command
        devices
        ;
      idle_timeout = "10m";
      # Above Ananke's default priority (50): these backends' cold start is expensive enough to be
      # worth protecting from eviction.
      priority = 70;
      allocation = {
        mode = "static";
        reserve_gb = reserveGb;
      };
      health = {
        http = "/health";
        timeout = "10m";
      };
      openai_proxy.upstream_model = upstreamModel;
    };

  # The same, in a container that Ananke drives itself. `command` is the in-container argv, and
  # should bind `${listen_host}` and `${listen_port}`: on the host network those are the loopback
  # address and the port Ananke allocated.
  mkContainerService =
    {
      name,
      port,
      image,
      command,
      upstreamModel,
      gpus ? [ 0 ],
      # One figure, or one per GPU in `gpus` for cards that carry unequal shares.
      perGpuMib,
      # Host directory -> where the container sees it, read-only.
      mounts,
    }:
    let
      pledges = lib.toList perGpuMib;
    in
    mkCommandService {
      inherit
        name
        port
        command
        upstreamModel
        ;
      description = name;
      devices = {
        placement = "gpu-only";
        placement_override = lib.listToAttrs (
          lib.zipListsWith (gpu: lib.nameValuePair "gpu:${toString gpu}") gpus pledges
        );
      };
      reserveGb = (lib.foldl' builtins.add 0 pledges + 1023) / 1024;
    }
    // {
      container = {
        inherit image;
        network = "host";
        runtime = "podman";
        # Expanded once per GPU Ananke picks, so the container sees exactly the devices reserved.
        gpu_device = "nvidia.com/gpu=\${id}";
        mounts = lib.mapAttrsToList (source: target: {
          inherit source target;
          read_only = true;
        }) mounts;
      };
    };

  # `directory` holds the GGUF files that `file` and `mmproj` are relative to. `extras` is merged
  # into the service verbatim, so its keys must match Ananke's schema.
  mkLlamaModel =
    directory:
    {
      model,
      quant,
      context,
      file,
      mmproj ? null,
      c ? 1,
      cache ? null,
      kv ? "int8",
      specN ? null,
      draftModel ? null,
      tensorSplit ? false,
      flashAttn ? false,
      metadata ? { },
      extras ? { },
      client ? null,
    }:
    let
      # `context` is split across the slots, unless they share one KV pool.
      slotContext = if extras.kv_unified or false then context else context / c;
      name = serviceName {
        inherit
          model
          quant
          kv
          c
          ;
        spec = if specN != null then "mtp${toString specN}" else null;
        context = slotContext;
      };
    in
    {
      inherit name metadata;
      service =
        port:
        {
          template = "llama-cpp";
          inherit name port context;
          model = "${directory}/${file}";
          idle_timeout = "10m";
          jinja = true;
        }
        // lib.optionalAttrs (mmproj != null) { mmproj = "${directory}/${mmproj}"; }
        // lib.optionalAttrs (c != 1) { parallel = c; }
        // lib.optionalAttrs (cache != null) {
          cache_type_k = cache;
          cache_type_v = cache;
        }
        // lib.optionalAttrs (specN != null) {
          spec_type = "draft-mtp";
          spec_draft_n_max = specN;
        }
        // lib.optionalAttrs (draftModel != null) { draft_model = "${directory}/${draftModel}"; }
        // lib.optionalAttrs tensorSplit { devices.split = "tensor"; }
        // lib.optionalAttrs flashAttn { flash_attn = true; }
        // lib.optionalAttrs (metadata != { }) { inherit metadata; }
        // extras;
      client =
        if client == null then
          null
        else
          mkClient (
            {
              contextWindow = slotContext;
              supportsVision = mmproj != null;
            }
            // client
          );
    };

  # `image` is the ninfer-all image tag; `directory` holds the artifacts. `context` is what each of
  # the `c` lanes can reach, and `kvCapacity` the one paged pool they share: null for families that
  # keep their own per-sequence cache.
  mkNinferModel =
    { image, directory }:
    {
      model,
      quant,
      context,
      c,
      kv ? "int8",
      kvCapacity ? context * c,
      artifact,
      # The name the artifact gives the model. Without one, the server is told to call it `modelId`,
      # or the service's own name.
      upstreamModel ? null,
      modelId ? null,
      # `gpu` puts a card in the name, for pairs of the same model; `gpus` spans several.
      gpu ? null,
      gpus ? [ (if gpu != null then gpu else 0) ],
      # Explicit per-device shares for `--tensor-parallel`, e.g. "1,1". Without one the
      # memory plan picks the split, which mis-measures transfers that stage through host
      # memory on cards without peer access.
      tensorSplit ? null,
      perGpuMib,
      spec ? "none",
      draftTokens ? 3,
      draftMinP ? null,
      lookupNgram ? null,
      vision ? false,
      visionResidency ? null,
      expertResidency ? null,
      embeddingResidency ? null,
      gdnStateFp16 ? false,
      ngramTable ? null,
      runtime ? "ninfer",
      extra ? null,
      client ? { },
    }:
    let
      name = serviceName {
        inherit
          model
          quant
          runtime
          kv
          extra
          gpu
          c
          context
          ;
        spec =
          {
            none = null;
            mtp = "mtp${toString draftTokens}";
          }
          .${spec} or spec;
      };
      tensorParallel = builtins.length gpus > 1;
      servedAs = if modelId != null then modelId else name;
    in
    {
      inherit name;
      service =
        port:
        mkContainerService {
          inherit
            name
            port
            image
            gpus
            perGpuMib
            ;
          upstreamModel = if upstreamModel != null then upstreamModel else servedAs;
          mounts.${directory} = "/artifacts";
          command = [
            "serve"
            "/artifacts/${artifact}"
          ]
          ++ flagArgs (
            {
              "--host" = "\${listen_host}";
              "--port" = "\${listen_port}";
              "--devices" = if tensorParallel then lib.concatMapStringsSep "," toString gpus else null;
              "--tensor-parallel" = tensorParallel;
              "--tensor-split" = tensorSplit;
              "--max-context" = context;
              "--kv-capacity" = kvCapacity;
              "--max-concurrency" = c;
              "--kv-dtype" = kv;
              "--model-id" = if upstreamModel == null then servedAs else null;
              "--vision" = vision;
              "--vision-residency" = visionResidency;
              "--expert-residency" = expertResidency;
              "--embedding-residency" = embeddingResidency;
              "--ngram-table" = if ngramTable != null then "/artifacts/${ngramTable}" else null;
              "--ngram-residency" = if ngramTable != null then "disk" else null;
              "--spec" = spec;
              "--gdn-state-fp16" = gdnStateFp16;
            }
            # ninfer rejects draft flags without a --spec that drafts.
            // lib.optionalAttrs (spec != "none") {
              "--draft-tokens" = draftTokens;
              "--draft-min-p" = draftMinP;
              "--lookup-ngram" = lookupNgram;
              "--lm-head-draft" = spec == "mtp";
            }
          );
        };
      client = mkClient (
        {
          contextWindow = context;
          supportsVision = vision;
        }
        // client
      );
    };
}
