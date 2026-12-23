# Basalt, a Strata fork that serves Qwen3.8-Flash-Next, Qwen4-35B-A3B and Inkling 2 Mini on
# Blackwell with the experts the GPU does not hold in pinned RAM. Shared by every machine
# that serves it: the pin, container image and model constructor live here.
#
# 0.7.0 removes fixed parallel slots in favor of continuous batching; max-running caps concurrent
# requests while each keeps its full context.
{
  config,
  pkgs,
  ai,
  models ? "qwen4exp;inkling2;museglimmer;mistral5",
}:
let
  pins = import ../../../lib/pins.nix;
  image = ai.mkSourceImage {
    name = "basalt";
    buildArgs = {
      BASALT_MODELS = models;
    };
    # Basalt ships a Dockerfile now, but ours stays: it drops the CUDA forward-compatibility
    # libraries that break CUDA on GeForce cards, and keeps `bin/basalt` as the entrypoint that the
    # services' argv assumes.
    #
    # After moving the pin, check that the roster's flags still exist and measure its VRAM pledges
    # again: usage has moved by over 1 GiB between builds.
    src =
      pkgs.runCommand "basalt-context"
        {
          src = pins.source pkgs "basalt";
        }
        ''
          cp -r $src $out
          chmod u+w $out
          rm -f $out/Dockerfile
          cp ${./basalt.Dockerfile} $out/Dockerfile
          cp ${./basalt-entry.py} $out/basalt-entry.py
        '';
  };
in
{
  inherit image;

  mkModel =
    directory:
    {
      model,
      quant,
      context,
      c,
      pack,
      upstreamModel,
      kv ? "int8",
      vision ? false,
      perGpuMib,
      vramReserveMib ? 1800,
      # Total expert blobs kept resident in VRAM (`--expert-cache`); null leaves Basalt's auto cache.
      expertCache ? null,
      # Evict mounted model packs from page cache before start (Mistral's RAM expert tier).
      evictCache ? false,
      drafter ? null,
      ramReserveMib ? null,
      runtime ? "basalt",
      extra ? null,
      client ? { },
    }:
    let
      name = ai.serviceName {
        inherit
          model
          quant
          runtime
          kv
          extra
          c
          context
          ;
      };
      inherit (config.networking) hostName;
    in
    {
      inherit name;
      service =
        port:
        ai.mkContainerService {
          inherit
            name
            port
            upstreamModel
            perGpuMib
            ;
          image = image.tag;
          mounts.${directory} = "/models";
          # `basalt serve` takes the server's options and passes every other flag through to the
          # engine.
          command =
            (if evictCache then [ "--evict-page-cache" ] else [ ])
            ++ [
              "serve"
            ]
            ++ ai.flagArgs {
              "--model" = "/models/${pack}";
              "--alias" = upstreamModel;
              "--host" = "\${listen_host}";
              "--port" = "\${listen_port}";
              "--max-running" = c;
              "--max-context" = context;
              "--kv" = kv;
              "--vision" = vision;
              "--vram-reserve-mib" = vramReserveMib;
              "--expert-cache" = expertCache;
              "--drafter" = drafter;
              "--ram-reserve-mib" = ramReserveMib;
              # Basalt refuses a /v1 request from another page's origin unless the Host or origin is
              # allowed. Ananke's UI runs on the management port and the service itself binds
              # loopback, so without these the panel works locally but answers 403 from another
              # machine.
              "--allowed-host" = hostName;
              "--cors-origin" = "http://${hostName}:${toString config.ai.ananke.managementPort}";
            };
        };
      client = ai.mkClient (
        {
          contextWindow = context;
          supportsVision = vision != false;
        }
        // client
      );
    };
}
