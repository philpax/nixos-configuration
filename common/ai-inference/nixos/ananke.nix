# The ananke daemon, for every machine that serves models. A machine sets `services.ananke.user` and
# lists its models in `ai.ananke.models`, built with ../lib.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  # Built from ananke's flake, tracking `main`; bump `rev` to update.
  ananke = builtins.getFlake "git+https://github.com/philpax/ananke?rev=59edbbc92516fe185ddea1939872d23361338117";

  cfg = config.ai.ananke;
in
{
  imports = [ ananke.nixosModules.default ];

  options.ai.ananke = {
    openaiPort = lib.mkOption {
      type = lib.types.port;
      default = 7070;
      readOnly = true;
      description = "Port ananke's OpenAI-compatible API listens on.";
    };
    managementPort = lib.mkOption {
      type = lib.types.port;
      default = 7071;
      readOnly = true;
      description = "Port ananke's management API (including /metrics) listens on.";
    };
    basePort = lib.mkOption {
      type = lib.types.port;
      default = 8200;
      readOnly = true;
      description = "Port of the first model's own service; the others follow in order.";
    };
    models = lib.mkOption {
      type = lib.types.listOf lib.types.raw;
      default = [ ];
      description = "Models to serve, from ../lib/models.nix. Their order determines their ports.";
    };
    clientModels = lib.mkOption {
      type = lib.types.listOf lib.types.attrs;
      readOnly = true;
      default = map (model: { inherit (model) name; } // model.client) (
        lib.filter (model: model.client != null) cfg.models
      );
      description = "What makima and Polytoken need to know about the models. Consumed by update-ai.py.";
    };
  };

  config = {
    # Ananke rejects its whole configuration over a repeated name, but only once it starts.
    assertions =
      let
        names = map (service: service.name) config.services.ananke.settings.service;
      in
      [
        {
          assertion = lib.allUnique names;
          message = "ai.ananke.models: more than one service is called ${
            lib.concatStringsSep ", " (lib.unique (lib.filter (name: lib.count (n: n == name) names > 1) names))
          }";
        }
      ];

    services.ananke = {
      enable = true;
      # ananke invokes Podman directly; no daemon is required.
      path = [
        config.ai.llamaCppCuda
        pkgs.podman
        pkgs.curl
        pkgs.bash
      ];
      settings = {
        daemon = {
          management_listen = "0.0.0.0:${toString cfg.managementPort}";
          allow_external_management = true;
        };
        openai_api.listen = "0.0.0.0:${toString cfg.openaiPort}";
        service = lib.imap0 (index: model: model.service (cfg.basePort + index)) cfg.models;
      };
    };

    environment.systemPackages = [
      config.services.ananke.package # For `anankectl`.
      config.ai.llamaCppCuda # Also on Ananke's path; here for interactive use.
    ];

    networking.firewall.allowedTCPPorts = [
      cfg.openaiPort
      cfg.managementPort
    ];
  };
}
