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
      set-scale = pkgs.writeShellScript "set-scale" ''
        ${lib.getExe pkgs.wlr-randr} --json | ${lib.getExe pkgs.jq} -r '.[] | [.name, (.modes[] | select(.current == true).height)] | @tsv' | while read -r name height; do
          if [ "$height" -ge 2160 ]; then
            scale="1.8"
          else
            scale="1.0"
          fi
          ${lib.getExe pkgs.wlr-randr} --output "$name" --scale "$scale"
        done
      '';
      kanshi-conf = pkgs.writeText "kanshi-conf" ''
        profile {
          output * enable
          exec ${set-scale}
        }
      '';
      display-scale = pkgs.writeShellScript "display-scale" ''
        ${lib.getExe pkgs.kanshi} --config ${kanshi-conf} &
        exec "$@"
      '';
      greeterCommand = lib.escapeShellArgs [
        (lib.getExe pkgs.cage)
        "-s" # allow tty switching
        "-m"
        "last" # show on last-connected monitor
        "--"
        display-scale
        (lib.getExe cfg.package)
        "--sessions-dir"
        "${config.services.displayManager.sessionData.desktops}/share/wayland-sessions"
        "--default-session"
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

      users.users.greeter = {
        home = "/var/lib/ocf-greeter";
        createHome = true;
      };
    }
  );
}
