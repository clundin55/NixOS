# brian-rpi: WireGuard tunnel to the home router (ASUS built-in WireGuard
# server, client "brian-rpi" = wgs1_c2, tunnel address 10.6.0.3), replacing
# Tailscale for reaching odin's Jellyfin.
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
# Tailscale stays enabled as a fallback until this has proven itself:
# nginx prefers odin's LAN address through the tunnel and falls back to odin's
# Tailscale address.
#
# The endpoint is the home WAN IP (no DDNS), kept in secrets/wg-endpoint.age
# (shared with freia) so it isn't published. If the ISP changes it,
# re-encrypt that file with the new "IP:51820" (router: `nvram get wan0_ipaddr`).
{ config, lib, pkgs, ... }:

let
  routerPublicKey = "4RxdVn23p9Y0j8H8AwE489/ib+UIxT3x10WVDguwKUI="; # wgs1_pub
in
{
  age.secrets.wg-brian-key.file = ../../secrets/wg-brian-key.age;
  age.secrets.wg-brian-psk.file = ../../secrets/wg-brian-psk.age;
  age.secrets.wg-endpoint.file = ../../secrets/wg-endpoint.age;

  networking.wg-quick.interfaces.wg-home = {
    address = [ "10.6.0.3/32" ];
    privateKeyFile = config.age.secrets.wg-brian-key.path;
    # The endpoint (home WAN IP:port) is an agenix secret so the home IP
    # isn't published in the repo; set it once the interface is up.
    postUp = ''
      ${pkgs.wireguard-tools}/bin/wg set wg-home peer ${routerPublicKey} \
        endpoint "$(cat ${config.age.secrets.wg-endpoint.path})"
    '';
    peers = [
      {
        publicKey = routerPublicKey;
        presharedKeyFile = config.age.secrets.wg-brian-psk.path;
        allowedIPs = [
          "192.168.50.33/32" # odin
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

  services.nginx.upstreams.odin-jellyfin.servers = {
    "192.168.50.33:8096" = { }; # over WireGuard
    "100.113.49.85:8096" = {
      backup = true; # over Tailscale
    };
  };
  services.nginx.virtualHosts."jellyfin".locations."/".proxyPass =
    lib.mkForce "http://odin-jellyfin";
}
