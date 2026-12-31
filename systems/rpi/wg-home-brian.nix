# brian-rpi: WireGuard tunnel to carl-rpi (systems/rpi/wg-brian-server.nix),
# brian-rpi's only link home. The home router port-forwards UDP 51821 to
# carl-rpi.
#
#   brian-rpi 10.7.0.2 ──wg-carl──▶ carl-rpi 10.7.0.1 ──nginx :8096──▶ odin
#
# brian-rpi only routes 10.7.0.1 into the tunnel, and carl-rpi's firewall
# only lets it reach Jellyfin there, so brian-rpi has no access to the home
# LAN, the router or other carl-rpi services.
#
# Remote access from freia: `ssh brian-rpi`, which jumps through carl-rpi
# (`ssh -J carl@192.168.50.10 carl@10.7.0.2`). Works from the home LAN and,
# away from home, while freia's wg-home tunnel is up.
#
# The endpoint (home WAN IP:51821, no DDNS) is in secrets/wg-carl-endpoint.age
# so it isn't published. If the ISP changes the IP, re-encrypt that file with
# the new "IP:51821" (router: `nvram get wan0_ipaddr`) and push: the nightly
# auto-upgrade installs it and wg-carl-endpoint re-applies it within 10
# minutes, without needing a way in.
{ config, lib, pkgs, ... }:

let
  carlRpiPublicKey = "bV2yjPrl+d7TjNlIFeCRCe91YV2cPi+tO9szt9W1mB8="; # wg-brian-server.nix
  wg = "${pkgs.wireguard-tools}/bin/wg";
  setEndpoint = ''
    if ${wg} show wg-carl >/dev/null 2>&1; then
      ${wg} set wg-carl peer ${carlRpiPublicKey} \
        endpoint "$(cat ${config.age.secrets.wg-carl-endpoint.path})"
    fi
  '';
in
{
  age.secrets.wg-carl-brian-key.file = ../../secrets/wg-carl-brian-key.age;
  age.secrets.wg-carl-psk.file = ../../secrets/wg-carl-psk.age;
  age.secrets.wg-carl-endpoint.file = ../../secrets/wg-carl-endpoint.age;

  # WireGuard is the only remote path; Tailscale is no longer used here.
  services.tailscale.enable = lib.mkForce false;

  networking.wg-quick.interfaces.wg-carl = {
    address = [ "10.7.0.2/32" ];
    privateKeyFile = config.age.secrets.wg-carl-brian-key.path;
    # The endpoint is an agenix secret so the home IP isn't published in the
    # repo; set it once the interface is up.
    postUp = setEndpoint;
    peers = [
      {
        publicKey = carlRpiPublicKey;
        presharedKeyFile = config.age.secrets.wg-carl-psk.path;
        allowedIPs = [ "10.7.0.1/32" ];
        # brian-rpi sits behind another NAT; keep the mapping open.
        persistentKeepalive = 25;
      }
    ];
  };

  # Keep retrying if the tunnel can't come up at boot (e.g. no network yet).
  systemd.services.wg-quick-wg-carl.serviceConfig = {
    Restart = "on-failure";
    RestartSec = 30;
  };

  # Re-apply the endpoint from the secret periodically, so an updated
  # wg-carl-endpoint.age (new home IP) takes effect without a restart.
  systemd.services.wg-carl-endpoint = {
    description = "Re-apply the carl-rpi WireGuard endpoint from its secret";
    after = [ "wg-quick-wg-carl.service" ];
    serviceConfig.Type = "oneshot";
    script = setEndpoint;
  };
  systemd.timers.wg-carl-endpoint = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "5min";
      OnUnitActiveSec = "10min";
    };
  };

  # odin's Jellyfin via carl-rpi's proxy.
  services.nginx.virtualHosts."jellyfin".locations."/".proxyPass =
    lib.mkForce "http://10.7.0.1:8096";
}
