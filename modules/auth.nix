{
  lib,
  config,
  pkgs,
  ...
}:

let
  cfg = config.ocf.auth;
  keytabSecretPath = ../secrets/master-keyed/keytabs + "/${config.networking.hostName}.age";
  hasKeytab = builtins.pathExists keytabSecretPath;

  # sort for regular *.pub files
  hostKeyDir = ../secrets/host-keys;
  hostKeyFiles = lib.filterAttrs (
    filename: filetype: lib.hasSuffix ".pub" filename && filetype == "regular"
  ) (builtins.readDir hostKeyDir);

  # remove .pub suffix and set the value for each host to the attribute sets
  # that programs.ssh.knownHosts expects
  knownHosts = lib.concatMapAttrs (
    name: value:
    let
      host = lib.removeSuffix ".pub" name;
    in
    {
      ${host} = {
        # TODO: add *.ocf.io and ip addresses, but i want to clean up those values
        # into a centrally accessible place like networking.domain first
        # add fqdn
        hostNames = [
          host
          "${host}.${config.networking.domain}"
        ];
        publicKeyFile = "${hostKeyDir}/${name}";
      };
    }
  ) hostKeyFiles;
in
{
  options.ocf.auth = {
    enable = lib.mkEnableOption "OCF authentication";

    ssh = {
      staffOnly = lib.mkOption {
        type = lib.types.bool;
        description = "Restrict SSH access to ocfstaff and ocfroot. Disable for public login servers (as of now, only carp).";
        default = true;
      };

      forcePQSafeKex = lib.mkOption {
        type = lib.types.bool;
        description = "Force SSH to only allow quantum safe key exchange algorithms.";
        # quantum computers have not taken over the world yet so we do not need
        # to break ssh on public servers for anyone who is using a client that
        # does not support PQ kex.
        # staff are expected to use clients that are not outdated.
        default = cfg.ssh.staffOnly;
      };

      useRSAHostKey = lib.mkOption {
        type = lib.types.bool;
        description = "Whether to use RSA host keys";
        default = !cfg.ssh.staffOnly;
      };
    };
  };

  config = lib.mkIf cfg.enable {
    # TODO: make sure we check/setup all allowed account shells from ocflib
    assertions = lib.singleton {
      assertion = config.ocf.cli.enable;
      message = "ocf.auth.enable requires ocf.cli.enable: shells and symlinks in /usr/bin must be setup for LDAP logins";
    };
    age.secrets.root-password-hash.rekeyFile = ../secrets/master-keyed/root-password-hash.age;

    # Per-host keytab for GSSAPI SSH authentication
    # Only configured if the host has a keytab in secrets/master-keyed/keytabs/<hostname>.age
    age.secrets.krb5-keytab = lib.mkIf hasKeytab {
      rekeyFile = keytabSecretPath;
      path = "/etc/krb5.keytab";
      owner = "root";
      group = "root";
      mode = "0600";
    };

    # nixbld uid starts at 30000 by default, which collides with our ldap range
    # auto-allocate-uids starts uids at 872415232 by default, which should not collide
    nix.settings.auto-allocate-uids = true;
    nix.settings.experimental-features = [ "auto-allocate-uids" ];

    # FIXME: we need to implement a more reliable way to make sure nixos and
    # other things dont create uids/gids that collide with ldap

    users = {
      # - non-ldap users are reserved for services or special cases, and should
      #   only be added declaratively.
      # - ldap users have homes set to /home. local users rarely need home
      #   directories but in case createHome is set without specifying a home,
      #   provide a default that does not clutter up /home.
      mutableUsers = false;
      defaultUserHome = "/home.local";

      users.root.hashedPasswordFile = config.age.secrets.root-password-hash.path;

      ldap = {
        enable = true;
        server = "ldaps://ldap.ocf.berkeley.edu";
        base = "dc=OCF,dc=Berkeley,dc=EDU";
        daemon.enable = true;
        extraConfig = ''
          tls_reqcert hard
          tls_cacert /etc/ssl/certs/ca-certificates.crt

          base dc=ocf,dc=berkeley,dc=edu
          nss_base_passwd ou=people,dc=ocf,dc=berkeley,dc=edu
          nss_base_group  ou=group,dc=ocf,dc=berkeley,dc=edu

          # two attempts before giving up, 1s timeout each
          network_timeout 1
          timeout 60
          timelimit 60
          bind_timelimit 1
          nss_reconnect_tries 0
          nss_reconnect_sleeptime 1
          nss_reconnect_maxsleeptime 1
          nss_reconnect_maxconntries 2
        '';
      };
    };

    environment.etc."ldap/ldap.conf".text = ''
      URI ldaps://ldap.ocf.berkeley.edu
      BASE dc=ocf,dc=berkeley,dc=edu
      TLS_REQCERT hard
      TLS_CACERT /etc/ssl/certs/ca-certificates.crt
      NETWORK_TIMEOUT 1
      TIMEOUT 60
      TIMELIMIT 60
      BIND_TIMELIMIT 1
    '';

    environment.variables.LDAPCONF = "/etc/ldap/ldap.conf";

    environment.etc."ldapvi.conf".text = ''
      profile default
      ldap-conf: yes
      sasl-mech: GSSAPI
      bind: sasl
    '';

    security.sudo = {
      extraConfig = ''
        Defaults passprompt="[sudo] password for %u/root: "
      '';

      extraRules = [
        {
          groups = [ "ocfroot" ];
          commands = [ "ALL" ];
        }
        {
          users = [ "ocfbackups" ];
          commands = [
            {
              command = "/run/current-system/sw/bin/ionice";
              options = [ "NOPASSWD" ];
            }
          ];
        }
      ];
    };

    security.pam.services.sudo.text =
      let
        pam_krb5_so = "${pkgs.pam_krb5}/lib/security/pam_krb5.so";
      in
      ''
        # use /root principal to sudo
        auth required ${pam_krb5_so} minimum_uid=1000 alt_auth_map=%s/root only_alt_auth no_ccache
        account required pam_unix.so

        # common-session-noninteractive
        session [default=1] pam_permit.so
        session requisite pam_deny.so
        session required pam_permit.so
        session optional ${pam_krb5_so} minimum_uid=1000
        session required pam_unix.so

        # reset user limits
        session required pam_limits.so
      '';

    security.krb5 = {
      enable = true;
      package = pkgs.heimdal;

      settings = {
        realms."OCF.BERKELEY.EDU" = {
          admin_server = "kerberos.ocf.berkeley.edu";
          kdc = [ "kerberos.ocf.berkeley.edu" ];
        };
        domain_realm = {
          "ocf.berkeley.edu" = "OCF.BERKELEY.EDU";
          ".ocf.berkeley.edu" = "OCF.BERKELEY.EDU";
        };
        libdefaults = {
          default_realm = "OCF.BERKELEY.EDU";
          rdns = false;
        };
      };
    };

    programs.ssh = {
      package = pkgs.opensshWithKerberos;
      extraConfig = ''
        CanonicalizeHostname yes
        CanonicalDomains ocf.berkeley.edu
        Host *.ocf.berkeley.edu *.ocf.io 169.229.226.* 2607:f140:8801::*
            GSSAPIAuthentication yes
            GSSAPIDelegateCredentials no
      '';

      # dynamically generate the known_hosts file with the public keys of all
      # nix hosts and directly put it on each host:
      # - this approach is really simple and avoids the need for managing a cert
      #   authority.
      # - one drawback is that hosts need to be re-deployed to in order to
      #   add/change a host public key.
      inherit knownHosts;
    };

    services.openssh = {
      enable = true;
      enableRecommendedAlgorithms = true;
      hostKeys = [
        {
          path = "/etc/ssh/ssh_host_ed25519_key";
          type = "ed25519";
        }
        {
          path = "/etc/ssh/ssh_host_mldsa44_ed25519_key";
          type = "mldsa44-ed25519";
        }
      ]
      ++ lib.optional cfg.ssh.useRSAHostKey {
        bits = 4096;
        path = "/etc/ssh/ssh_host_rsa_key";
        type = "rsa";
      };

      settings = {
        KexAlgorithms = lib.mkIf cfg.ssh.forcePQSafeKex [
          "mlkem768x25519-sha256"
          "sntrup761x25519-sha512"
          "sntrup761x25519-sha512@openssh.com"
        ];

        X11Forwarding = true;
        GSSAPIAuthentication = "yes";
        GSSAPICleanupCredentials = "yes";
        GSSAPIStrictAcceptorCheck = "yes";
        AllowGroups = lib.mkIf cfg.ssh.staffOnly [
          "ocfstaff"
          "ocfroot"
        ];
      };
    };
  };
}
