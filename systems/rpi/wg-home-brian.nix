# brian-rpi: WireGuard tunnel to the home router (ASUS built-in WireGuard
# server, client "brian-rpi" = wgs1_c2, tunnel address 10.6.0.3). This is
# brian-rpi's only link home: it replaced Tailscale for reaching odin's
# Jellyfin and for remote access.
#
# Remote access: ssh to 10.6.0.3, either directly from freia while one of its
# tunnels is up, or from the home LAN by jumping through odin
# (`ssh -J Carl@192.168.50.33 carl@10.6.0.3`), since odin is in this side's
# AllowedIPs.
#
# Only odin and freia are routed into the tunnel from this side. The router
# itself cannot restrict a client to odin (its WireGuard server has a single
# LAN-access switch for all clients, and stock firmware can't persist custom
# firewall rules), so a compromised brian-rpi could still reach the whole LAN.
#
# TODO: revisit moving brian-rpi to a WireGuard server on carl-rpi, where
# nftables can enforce "odin only" and freia reaches brian-rpi via
# `ProxyJump carl@192.168.50.10`.
#
# The endpoint is the home WAN IP (no DDNS), kept in secrets/wg-endpoint.age
# (shared with freia) so it isn't published. If the ISP changes it,
# re-encrypt that file with the new "IP:51820" (router: `nvram get wan0_ipaddr`)
# and push: brian-rpi's nightly auto-upgrade installs the new secret and
# wg-home-endpoint re-applies it within 10 minutes, without needing a way in.
{ config, lib, pkgs, ... }:

let
  routerPublicKey = "4RxdVn23p9Y0j8H8AwE489/ib+UIxT3x10WVDguwKUI="; # wgs1_pub
  carlRpiPublicKey = "bV2yjPrl+d7TjNlIFeCRCe91YV2cPi+tO9szt9W1mB8="; # wg-brian-server.nix
  wg = "${pkgs.wireguard-tools}/bin/wg";
  setEndpointFor = iface: peer: secret: ''
    if ${wg} show ${iface} >/dev/null 2>&1; then
      ${wg} set ${iface} peer ${peer} endpoint "$(cat ${secret})"
    fi
  '';
  setEndpoint = setEndpointFor "wg-home" routerPublicKey config.age.secrets.wg-endpoint.path;
  setCarlEndpoint =
    setEndpointFor "wg-carl" carlRpiPublicKey
      config.age.secrets.wg-carl-endpoint.path;
in
{
  age.secrets.wg-brian-key.file = ../../secrets/wg-brian-key.age;
  age.secrets.wg-brian-psk.file = ../../secrets/wg-brian-psk.age;
  age.secrets.wg-endpoint.file = ../../secrets/wg-endpoint.age;
  age.secrets.wg-carl-brian-key.file = ../../secrets/wg-carl-brian-key.age;
  age.secrets.wg-carl-psk.file = ../../secrets/wg-carl-psk.age;
  age.secrets.wg-carl-endpoint.file = ../../secrets/wg-carl-endpoint.age;

  # Migration stage A: second tunnel to carl-rpi's WireGuard server
  # (wg-brian-server.nix, port-forwarded UDP 51821). It only reaches carl-rpi
  # itself (10.7.0.1), which proxies Jellyfin to odin. The router tunnel
  # (wg-home) stays until this one has proven itself (stage B removes it).
  networking.wg-quick.interfaces.wg-carl = {
    address = [ "10.7.0.2/32" ];
    privateKeyFile = config.age.secrets.wg-carl-brian-key.path;
    postUp = setCarlEndpoint;
    peers = [
      {
        publicKey = carlRpiPublicKey;
        presharedKeyFile = config.age.secrets.wg-carl-psk.path;
        allowedIPs = [ "10.7.0.1/32" ];
        persistentKeepalive = 25;
      }
    ];
  };
  systemd.services.wg-quick-wg-carl.serviceConfig = {
    Restart = "on-failure";
    RestartSec = 30;
  };

  # WireGuard is now the only remote path; Tailscale is no longer used here.
  services.tailscale.enable = lib.mkForce false;

  networking.wg-quick.interfaces.wg-home = {
    address = [ "10.6.0.3/32" ];
    privateKeyFile = config.age.secrets.wg-brian-key.path;
    # The endpoint (home WAN IP:port) is an agenix secret so the home IP
    # isn't published in the repo; set it once the interface is up.
    postUp = setEndpoint;
    peers = [
      {
        publicKey = routerPublicKey;
        presharedKeyFile = config.age.secrets.wg-brian-psk.path;
        allowedIPs = [
          "192.168.50.33/32" # odin (Jellyfin, and the ssh jump host from home)
          "10.6.0.2/32" # freia, so it can ssh in over WireGuard
        ];
        # brian-rpi sits behind another NAT; keep the mapping open.
        persistentKeepalive = 25;
      }
    ];
  };

  # Keep retrying if the tunnel can't come up at boot (e.g. no network yet).
  systemd.services.wg-quick-wg-home.serviceConfig = {
    Restart = "on-failure";
    RestartSec = 30;
  };

  # Re-apply the endpoint from the secret periodically, so an updated
  # wg-endpoint.age (new home IP) takes effect without restarting the tunnel.
  systemd.services.wg-home-endpoint = {
    description = "Re-apply the home WireGuard endpoints from their secrets";
    after = [
      "wg-quick-wg-home.service"
      "wg-quick-wg-carl.service"
    ];
    serviceConfig.Type = "oneshot";
    script = setEndpoint + setCarlEndpoint;
  };
  systemd.timers.wg-home-endpoint = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "5min";
      OnUnitActiveSec = "10min";
    };
  };

  # odin's Jellyfin: via carl-rpi's proxy over wg-carl, falling back to odin
  # directly over the router tunnel (wg-home) during the migration.
  services.nginx.upstreams.odin-jellyfin.servers = {
    "10.7.0.1:8096" = { }; # carl-rpi over wg-carl
    "192.168.50.33:8096" = {
      backup = true; # odin over wg-home (router)
    };
  };
  services.nginx.virtualHosts."jellyfin".locations."/".proxyPass =
    lib.mkForce "http://odin-jellyfin";
}
