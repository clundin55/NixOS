# WireGuard tunnels from freia to the home router (ASUS RT-AX3000 built-in
# WireGuard server, client "freia" = wgs1_c1). Test replacement for Tailscale.
#
# Two profiles sharing the same key and router client; only one runs at a time
# (vpn-switch makes sure of that):
#   wg-home  full tunnel: all IPv4 traffic and DNS go through home.
#   wg-odin  split tunnel: only odin (192.168.50.33) goes through home. That
#            also covers *.clundin.dev, which clundin-dev-proxy sends to odin.
#
# Off by default. Use the waybar VPN menu, or:
#   vpn-switch wg-home | wg-odin | wg-off
#
# IPv6 is not tunnelled. Don't start either on the home LAN.
#
# The endpoint is the home WAN IP (no DDNS), kept in secrets/wg-endpoint.age
# (shared with brian-rpi) so it isn't published. If the ISP changes it,
# re-encrypt that file with the new "IP:51820" (router: `nvram get wan0_ipaddr`).
{ config, lib, pkgs, ... }:

let
  units = [
    "wg-quick-wg-home.service"
    "wg-quick-wg-odin.service"
  ];

  routerPublicKey = "4RxdVn23p9Y0j8H8AwE489/ib+UIxT3x10WVDguwKUI="; # wgs1_pub

  tunnel = name: allowedIPs: extra: {
    autostart = false;
    address = [ "10.6.0.2/32" ];
    privateKeyFile = config.age.secrets.wg-home-key.path;
    # The endpoint (home WAN IP:port) is an agenix secret so the home IP
    # isn't published in the repo; set it once the interface is up.
    postUp = ''
      ${pkgs.wireguard-tools}/bin/wg set ${name} peer ${routerPublicKey} \
        endpoint "$(cat ${config.age.secrets.wg-endpoint.path})"
    '';
    peers = [
      {
        publicKey = routerPublicKey;
        presharedKeyFile = config.age.secrets.wg-home-psk.path;
        inherit allowedIPs;
        persistentKeepalive = 25;
      }
    ];
  } // extra;
in
{
  age.secrets.wg-home-key.file = ../../secrets/wg-home-key.age;
  age.secrets.wg-home-psk.file = ../../secrets/wg-home-psk.age;
  age.secrets.wg-endpoint.file = ../../secrets/wg-endpoint.age;

  # Let carl start/stop just these tunnels without a password, so the waybar
  # VPN menu (vpn-switch) works.
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      var units = ${builtins.toJSON units};
      if (action.id == "org.freedesktop.systemd1.manage-units" &&
          units.indexOf(action.lookup("unit")) >= 0 &&
          ["start", "stop", "restart"].indexOf(action.lookup("verb")) >= 0 &&
          subject.user == "carl") {
        return polkit.Result.YES;
      }
    });
  '';

  networking.wg-quick.interfaces = {
    # Resolve via the home router while the full tunnel is up; the local
    # network's DNS server is unreachable once all traffic goes through it.
    wg-home = tunnel "wg-home" [ "0.0.0.0/0" ] { dns = [ "192.168.50.1" ]; };

    # Odin (and carl-rpi, the ssh jump host to brian-rpi) only; everything
    # else, including DNS, stays on the local network.
    wg-odin = tunnel "wg-odin" [
      "192.168.50.33/32"
      "192.168.50.10/32"
    ] { };
  };

  # Both use the same key and tunnel address, so they can't run together.
  systemd.services."wg-quick-wg-odin".conflicts = [ "wg-quick-wg-home.service" ];
}
