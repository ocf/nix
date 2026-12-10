{
  pkgs,
  lib,
  config,
  ...
}:

let
  cfg = config.ocf.matrix;
in
{
  options.ocf.matrix.discord-bridge = {
    enable = lib.mkEnableOption "Matrix Discord bridge";
  };

  config = lib.mkIf cfg.discord-bridge.enable {
    services.mautrix-discord = {
      enable = true;

      settings = {
        homeserver = {
          address = "https://${cfg.baseUrl}";
          domain = cfg.serverName;
        };

        bridge = {
          permissions = {
            "*" = "relay";
            ${cfg.serverName} = "user";
            "@admin:${cfg.serverName}" = "admin";
          };
        };
      };
    };

    nixpkgs.config.allowInsecurePredicate =
      pkg:
      builtins.elem (lib.getName pkg) [
        "olm"
      ];
  };
}
