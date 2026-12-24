{
  lib,
  config,
  pkgs,
  inputs,
  ...
}:

let
  cfg = config.ocf.printhost;

  # Python environment for the enforcer quota script
  pythonEnv = config.ocf.python.package.withPackages (
    ps: with ps; [
      ocflib
      pycups
      pymysql
      requests
    ]
  );

  enforcerScript = ./scripts/enforcer.py;

  # Wrapper that invokes enforcer.py with the right Python environment
  enforcerBin = pkgs.writeShellScript "enforcer" ''
    exec ${pythonEnv}/bin/python3 ${enforcerScript} "$@"
  '';

  # ocf-cups-backend with enforcer path and password file paths substituted.
  # mysqlPasswordFile/wayoutPasswordFile/redisPasswordFile are paths to agenix secrets.
  ocfBackendScript = pkgs.replaceVars ./scripts/ocf-cups-backend {
    enforcer = enforcerBin;
    mysqlPasswordFile = cfg.mysqlPasswordFile;
    wayoutPasswordFile = cfg.wayoutPasswordFile;
  };

  # Shell wrapper so the backend runs under the Nix-store python3 rather than
  # relying on python3 being in PATH (CUPS backends run in a restricted env).
  ocfBackendBin = pkgs.writeShellScript "ocfbackend" ''
    exec ${pythonEnv}/bin/python3 ${ocfBackendScript} "$@"
  '';

  # Package exposing the backend at $out/lib/cups/backend/ocfbackend (mode 0700
  # so CUPS runs it as root, which is required for raw socket access to printers)
  ocfCupsBackend = pkgs.runCommand "ocf-cups-backend" { } ''
    install -Dm0700 ${ocfBackendBin} $out/lib/cups/backend/ocfbackend
  '';
in
{
  config = lib.mkIf cfg.enable {

    services.printing = {
      enable = true;
      startWhenNeeded = false;
      browsed.enable = false;
      browsing = false;
      stateless = true;
      webInterface = true;
      listenAddresses = [
        "*:631"
        "*:443"
      ];
      openFirewall = true;
      package = pkgs.ocf-cups;
      # using lib.mkForce to overwrite the default extraConf
      extraConf = lib.mkForce ''
        ServerName ${config.networking.fqdn}
        ServerAlias ${config.networking.hostName}.ocf.io ${cfg.subdomain}.ocf.berkeley.edu ${cfg.subdomain}.ocf.io # matches the list of CNAMEs

        PreserveJobFiles No

        HostNameLookups On # required for print notifications

        ErrorPolicy retry-job

        DefaultShared Yes

        DefaultAuthType Negotiate

        <Location />
          AuthType Default
          Require valid-user
          Order allow,deny
          Allow all
        </Location>

        <Location /printers>
          AuthType Default
          Require user @SYSTEM
          Order allow,deny
          Allow all
        </Location>

        <Location /classes>
          AuthType Default
          Require user @SYSTEM
          Order allow,deny
          Allow all
        </Location>

        <Location /jobs>
          AuthType Default
          Require user @SYSTEM
          Order allow,deny
          Allow all
        </Location>

        <Location /admin>
          AuthType Default
          Require user @SYSTEM
          Order allow,deny
          Allow all
        </Location>

        <Location /admin/conf>
          AuthType Default
          Require user @SYSTEM
          Order allow,deny
          Allow all
        </Location>

        <Policy default>
          JobPrivateAccess all
          JobPrivateValues none

          <Limit Send-Document Send-URI Hold-Job Release-Job Restart-Job Purge-Jobs Set-Job-Attributes Create-Job-Subscription Renew-Subscription Cancel-Subscription Get-Notifications Reprocess-Job Cancel-Current-Job Suspend-Current-Job Resume-Job CUPS-Move-Job CUPS-Get-Document Cancel-Job CUPS-Authenticate-Job>
            AuthType Default
            Require user @OWNER @SYSTEM
            Order deny,allow
          </Limit>

          <Limit CUPS-Add-Modify-Printer CUPS-Delete-Printer CUPS-Add-Modify-Class CUPS-Delete-Class CUPS-Set-Default Pause-Printer Resume-Printer Enable-Printer Disable-Printer Pause-Printer-After-Current-Job Hold-New-Jobs Release-Held-New-Jobs Deactivate-Printer Activate-Printer Restart-Printer Shutdown-Printer Startup-Printer Promote-Job Schedule-Job-After CUPS-Accept-Jobs CUPS-Reject-Jobs>
            AuthType Default
            Require user @SYSTEM
            Order deny,allow
          </Limit>

          <Limit All>
            AuthType Default
            Require valid-user
            Order deny,allow
          </Limit>
        </Policy>
      '';
      extraFilesConf = ''
        SystemGroup root ocfstaff opstaff
        StripUserDomain Yes
        ServerKeychain /etc/cups-certs
      '';
      drivers = [
        ocfCupsBackend
        pkgs.hplip
      ];
    };

    hardware.printers =
      let
        bwPrinters = [
          "logjam"
          "papercut"
          "pagefault"
        ];
      in
      {
        ensurePrinters =
          (map (printer: {
            name = printer;
            model = "raw";
            description = "HP LaserJet M806";
            location = "OCF lab";
            deviceUri = "ocfbackend:socket://${printer}:9100";
            ppdOptions = {
              printer-is-shared = "false";
              Duplex = "DuplexNoTumble";
            };
          }) bwPrinters)
          ++ [
            {
              name = "fishpaper";
              model = "raw";
              description = "HP Color LaserJet M856";
              location = "OCF lab";
              deviceUri = "ocfbackend:socket://fishpaper:9100";
              ppdOptions = {
                printer-is-shared = "true";
              };
            }
          ];

        ensureClasses = {
          OCF-BW-Group = {
            location = "OCF lab";
            printers = bwPrinters;
          };
        };
      };

    services.avahi.enable = lib.mkForce false;
  };
}
