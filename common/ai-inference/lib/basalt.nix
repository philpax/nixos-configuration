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
  models ? "qwen4exp;inkling2",
}:
let
  image = ai.mkSourceImage {
    name = "basalt";
    buildArgs = {
      BASALT_MODELS = models;
    };
    # Basalt ships a Dockerfile now, but ours stays: it drops the CUDA forward-compatibility
    # libraries that break CUDA on GeForce cards, and keeps `bin/basalt` as the entrypoint that the
    # services' argv assumes.
    #
    # Pinned 2026-12-17 (master edd27c74): Basalt 0.8.0 plus post-release fixes,
    # still carrying #1864 (no early DFlash 2 commit with rotated K/V). 0.8.0
    # builds the server's Python environment with uv from pyproject.toml/uv.lock
    # and drops requirements.txt and basalt-probe, which basalt.Dockerfile
    # follows; the flags the roster passes are unchanged.
    src =
      pkgs.runCommand "basalt-context"
        {
          src = pkgs.fetchFromGitHub {
            owner = "jesdga95";
            repo = "basalt";
            rev = "edd27c74d037d466b1b92578b0cae7a62101c5ce";
            hash = "sha256-uK2rhO5QBX7PL0KOa3wJP9ovFgiEFD5AwRCvE6+85Gk=";
          };
        }
        ''
          cp -r $src $out
          chmod u+w $out
          rm -f $out/Dockerfile
          cp ${./basalt.Dockerfile} $out/Dockerfile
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
          command = [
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
