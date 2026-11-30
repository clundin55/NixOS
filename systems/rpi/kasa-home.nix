# Local Kasa control on carl-rpi:
#  - kasa-home: HTTP API for iOS Shortcuts, reachable only over Tailscale.
#  - kasa-fan-extender: every 5 min, re-enables the laundry fan after its
#    30-minute auto-off (once), so one trigger runs it for ~1 hour.
#
# Device IPs must be stable: give each one a DHCP reservation on the router.
{ pkgs, ... }:
let
  port = 8780;

  config = {
    listen = {
      host = "0.0.0.0"; # firewall only opens the port on tailscale0
      inherit port;
    };

    devices = {
      carls-lamp = { name = "Carl's lamp"; host = "192.168.50.3"; };
      living-room-big-lamp = { name = "Living Room Big Lamp"; host = "192.168.50.22"; };
      living-room-small-lamp = { name = "Living Room Small Lamp"; host = "192.168.50.191"; };
      pilates-lamp = { name = "Pilates Lamp"; host = "192.168.50.69"; };
      desk-lamp = { name = "Desk Lamp"; host = "192.168.50.123"; };
      entry-light = { name = "Entry Light"; host = "192.168.50.177"; };
      garage-light = { name = "Indoor Garage light"; host = "192.168.50.52"; };
      front-lights = { name = "Front Lights"; host = "192.168.50.98"; };
      balcony-lights = { name = "Balcony lights"; host = "192.168.50.211"; };
      laundry-fan = { name = "Laundry Fan"; host = "192.168.50.175"; };
    };

    groups = {
      living-room = [ "living-room-big-lamp" "living-room-small-lamp" ];
      lamps = [
        "carls-lamp"
        "living-room-big-lamp"
        "living-room-small-lamp"
        "pilates-lamp"
        "desk-lamp"
        "entry-light"
      ];
      outside = [ "front-lights" "balcony-lights" ];
    };

    fan = {
      device = "laundry-fan";
      extensions = 1; # 30 min + 1 x 30 min = ~1 hour
      # With 5-minute polling, an auto-off at 30 min is last seen running
      # for 25-30 min. Anything shorter is treated as a manual off.
      min_runtime_minutes = 24;
    };
  };

  configFile = pkgs.writeText "kasa-home.json" (builtins.toJSON config);

  kasa-home = pkgs.writers.writePython3Bin "kasa-home" {
    libraries = with pkgs.python3Packages; [
      python-kasa
      aiohttp
    ];
    flakeIgnore = [ "E501" ];
  } (builtins.readFile ./kasa-home.py);

  hardening = {
    DynamicUser = true;
    ProtectSystem = "strict";
    ProtectHome = true;
    PrivateTmp = true;
    PrivateDevices = true;
    NoNewPrivileges = true;
    ProtectKernelTunables = true;
    ProtectKernelModules = true;
    ProtectControlGroups = true;
    RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
    RestrictNamespaces = true;
    LockPersonality = true;
    MemoryDenyWriteExecute = true;
    SystemCallArchitectures = "native";
    CapabilityBoundingSet = "";
  };

  environment = {
    KASA_HOME_CONFIG = configFile;
    PYTHONUNBUFFERED = "1";
  };
in
{
  environment.systemPackages = [ pkgs.python3Packages.python-kasa ];

  systemd.services.kasa-home = {
    description = "Kasa HTTP API for iOS Shortcuts";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    inherit environment;
    serviceConfig = hardening // {
      ExecStart = "${kasa-home}/bin/kasa-home serve";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  systemd.services.kasa-fan-extender = {
    description = "Keep the laundry fan running for ~1 hour";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    inherit environment;
    serviceConfig = hardening // {
      Type = "oneshot";
      ExecStart = "${kasa-home}/bin/kasa-home fan-extend";
      StateDirectory = "kasa-fan-extender";
    };
  };

  systemd.timers.kasa-fan-extender = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*:0/5";
      AccuracySec = "10s";
    };
  };

  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ port ];
}
