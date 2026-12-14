# The ananke daemon, for every machine that serves models. A machine sets
# `services.ananke.user` and `services.ananke.settings.service`, plus
# `ai.ananke.clientModels`. common-all/ananke-lib.nix has the builders for both.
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
    clientModels = lib.mkOption {
      type = lib.types.listOf lib.types.attrs;
      readOnly = true;
      description = "Models exposed to makima/Polytoken clients, with context_window and supports_vision derived from the runtime config. Consumed by update-ai.py.";
    };
  };

  config = {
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
      };
    };

    # For `anankectl`.
    environment.systemPackages = [ config.services.ananke.package ];

    networking.firewall.allowedTCPPorts = [
      cfg.openaiPort
      cfg.managementPort
    ];
  };
}
