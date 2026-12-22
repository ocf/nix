{ lib, pkgs, ... }:

{
  ocf.network = {
    enable = true;
    bond = {
      enable = true;
      interfaces = [
        "ens22f0np0"
        "enw22f1np1"
      ];
    };
    lastOctet = 111;
  };

  # nfs server should not be mounting nfs from itself
  ocf.nfs.enable = lib.mkForce false;

  # in linux 6.6, nfsd added write delegations. however, this causes old clients to
  # get stuck spamming TEST_STATEID (~5000/s) causing open() to take multiple seconds:
  #
  # fixed client-side in linux 6.7, but death (and others) are super old (5.10 lol),
  # so let's disable delegations for now by disabling vfs leases.
  #
  # issue: https://gitlab.com/gitlab-org/gitlab-foss/-/work_items/52017
  # fix: https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/commit/?id=a9b8d90f8726
  boot.kernel.sysctl."fs.leases-enable" = 0;

  services.nfs.server = {
    enable = true;
    # https://github.com/ocf/puppet/blob/a081b2210691bd46d585accc8548c985188486a0/modules/ocf_filehost/manifests/init.pp#L10-L16
    exports."/opt/homes" =
      lib.genAttrs
        [
          "admin"
          "www"
          "ssh"
          "apphost"
          "adenine"
          "guanine"
          "cytosine"
          "thymine"
          "tsunami"
          "supernova"
        ]
        (_: [
          "rw"
          "fsid=0"
          "no_subtree_check"
          "no_root_squash"
        ])
      // {
        "*.ocf.berkeley.edu" = [
          "rw"
          "fsid=0"
          "no_subtree_check"
          "root_squash"
          "sec=krb5p"
        ];
      };
  };

  systemd.services.rquotad = {
    serviceConfig = {
      ExecStart = "${lib.getExe' pkgs.quota "rpc.rquotad"} --foreground --port 875";
    };
    wantedBy = [ "multi-user.target" ];
  };

  networking.firewall.allowedTCPPorts = [
    # sufficient for NFSv4
    2049

    # rquotad
    875

    # portmapper
    111
  ];

  networking.firewall.allowedUDPPorts = [
    # rquotad
    875

    # portmapper
    111
  ];

  disko.devices = {
    disk = {
      main = {
        device = "";
        type = "disk";
        content = {
        };
      };
    };
  };

  nixpkgs.hostPlatform = "x86_64-linux";

  system.stateVersion = "26.11";
}
