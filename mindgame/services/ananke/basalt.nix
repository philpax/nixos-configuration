# Basalt, a Strata fork that serves Qwen3.8-Flash-Next and Inkling 2 Mini on Blackwell with the
# experts the GPU does not hold in pinned RAM.
#
# 0.7.0 removes fixed parallel slots in favor of continuous batching; max-running caps concurrent
# requests while each keeps its full context.
{
  config,
  pkgs,
  ai,
}:
let
  image = ai.mkSourceImage {
    name = "basalt";
    # Basalt ships a Dockerfile now, but ours stays: it drops the CUDA forward-compatibility
    # libraries that break CUDA on GeForce cards, and keeps `bin/basalt` as the entrypoint that the
    # services' argv assumes.
    #
    # Pinned 2026-12-09 (master a26a40e8): carries #1864 — "no early DFlash 2
    # commit with rotated K/V", fixing q4_0/nvfp4 KV stalling on the first
    # request, which the nvfp4-KV qwen4 variants hit as a stall-watchdog
    # crash loop ("engine exited code 70") on fresh starts.
    src =
      pkgs.runCommand "basalt-context"
        {
          src = pkgs.fetchFromGitHub {
            owner = "jesdga95";
            repo = "basalt";
            rev = "a26a40e8b6ada83f375556c59f328935cac219a8";
            hash = "sha256-ZNROq/Bxq5eqV4i12AJ75+wy41TJR3C0i3i9d7m3jJ8=";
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
