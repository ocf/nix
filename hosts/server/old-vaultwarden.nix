{
  config,
  lib,
  pkgs,
  ...
}:

{
  imports = [ ../../hardware/virtualized.nix ];

  ocf.network = {
    enable = true;
    lastOctet = 242;
  };

  disko.devices = {
    disk = {
      main = {
        device = "/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi0";
        type = "disk";
        content = {
          type = "gpt";
          partitions = {
            ESP = {
              size = "1G";
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
                mountOptions = [ "umask=0077" ];
              };
            };
            root = {
              size = "100%";
              content = {
                type = "filesystem";
                format = "ext4";
                mountpoint = "/";
              };
            };
          };
        };
      };
    };
  };

  services.postgresql = {
    package = pkgs.postgresql_15;
  };

  services.vaultwarden = {
    enable = true;
    domain = "${config.networking.hostName}.ocf.berkeley.edu";
    dbBackend = "postgresql";
    configurePostgres = true;
    configureNginx = true;
    config = {
      ROCKET_ADDRESS = "127.0.0.1";
      ROCKET_PORT = 8222;
      SIGNUPS_ALLOWD = false;
    };
    environmentFile = "/secrets/vaultwarden-env";
  };

  ocf.acme.extraCerts = [ config.services.vaultwarden.domain ];

  users.users."nginx".extraGroups = [ "acme" ];

  services.nginx.virtualHosts.${config.services.vaultwarden.domain} = {
    useACMEHost = config.services.vaultwarden.domain;
  };

  networking.firewall.allowedTCPPorts = [
    80
    443
  ];

  nixpkgs.hostPlatform = "x86_64-linux";

  system.stateVersion = "26.05";
}
