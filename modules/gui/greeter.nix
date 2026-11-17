{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.ocf.gui.greeter;
in
{
  options.ocf.gui.greeter = {
    enable = lib.mkEnableOption "ocf greeter";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.ocf-greeter;
      defaultText = lib.literalExpression "pkgs.ocf-greeter";
      description = "The ocf-greeter package to use.";
    };

    backgroundImage = lib.mkOption {
      type = lib.types.path;
      description = "background image for the login screen";
    };

    outOfOrderImage = lib.mkOption {
      type = lib.types.path;
      description = "out of order background image for the login screen";
    };

    defaultSession = lib.mkOption {
      type = lib.types.str;
      description = "the default session to select in the dropdown";
    };

    displayScale = lib.mkOption {
      type = lib.types.float;
      default = 1.0;
      description = "the display scale to pass to cage";
    };
  };

  # use unstable greetd module to have correct pam settings (inheriting `login` modules)
  # FIXME: remove after 26.11 upgrade
  disabledModules = [
    "services/display-managers/greetd.nix"
  ];
  imports = [
    "${inputs.nixpkgs-unstable}/nixos/modules/services/display-managers/greetd.nix"
  ];

  config = lib.mkIf (cfg.enable && config.ocf.gui.enable) (
    let
      kanshi-conf = pkgs.writeText "kanshi-conf" ''
        profile {
          output * enable scale ${lib.strings.floatToString cfg.displayScale}
        }
      '';
      display-scale = pkgs.writeShellScript "display-scale" ''
        ${lib.getExe pkgs.kanshi} --config ${kanshi-conf} &
        exec "$@"
      '';
      greeterCommand = lib.escapeShellArgs [
        (lib.getExe pkgs.cage)
        "-s"
        "--"
        display-scale
        (lib.getExe cfg.package)
        "${config.services.displayManager.sessionData.desktops}/share/wayland-sessions"
        cfg.defaultSession
      ];
    in
    {
      environment.etc = {
        "ocf-greeter/background.png".source = cfg.backgroundImage;
        "ocf-greeter/out-of-order.png".source = cfg.outOfOrderImage;
      };

      services.greetd = {
        enable = true;
        settings.default_session.command = greeterCommand;
      };
    }
  );
}
