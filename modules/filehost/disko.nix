# ocfhomes zfs pool configuration

{ lib, pkgs, ... }:

{
  disko.devices = {
    disk = {
      ocfhomes0 = {
        device = "/dev/disk/by-id/nvme-SAMSUNG_MZQLB7T6HMLA-00007_S4BGNY0MC01130";
        type = "disk";
        content = {
          type = "zfs";
          pool = "ocfhomes";
        };
      };
      ocfhomes1 = {
        device = "/dev/disk/by-id/nvme-VO007680KYDNA_S70VNN0X905017";
        type = "disk";
        content = {
          type = "zfs";
          pool = "ocfhomes";
        };
      };
    };

    zpool.ocfhomes = {
      type = "zpool";
      mode = "mirror";
      options = {
        ashift = 12;
      };

      rootFsOptions = {
        compression = "zstd-19"; # FIXME: remove after rsync (once nfs reading from it)
        encryption = "on";
        keyformat = "passphrase";
        keylocation = config.age; # TODO
        acltype = "posix";
        xattr = "sa";
        mountpoint = "none";
      };

      datasets = {
        nfsstate = {
          type = "zfs_fs";
          mountpoint = "/var/lib/nfs";
          options = {
            refreservation = "128M";
            mountpoint = "legacy";
          };
        };
        home = {
          type = "zfs_fs";
          mountpoint = "/ocfhomes/home";
          options.mountpoint = "legacy";
        };
        services = {
          type = "zfs_fs";
          mountpoint = "/ocfhomes/services";
          options.mountpoint = "legacy";
        };
      };
    };
  };
}
