# carl-rpi: WireGuard server for brian-rpi (replaces brian-rpi's client slot on
# the home router, wgs1_c2). The router port-forwards UDP 51821 to carl-rpi.
#
#   brian-rpi 10.7.0.2 ──wg-brian──▶ carl-rpi 10.7.0.1 ──nginx :8096──▶ odin
#
# brian-rpi can reach exactly one thing here: Jellyfin on 10.7.0.1:8096, which
# carl-rpi's nginx proxies to odin on the LAN. carl-rpi doesn't forward
# packets (ip_forward stays 0), and the firewall drops everything else that
# arrives on wg-brian, so brian-rpi can't reach the LAN, the router or other
# carl-rpi services (ssh, kasa, 443) even if it's compromised.
#
# carl-rpi can still open connections *to* brian-rpi (replies are allowed), so
# freia reaches it with `ssh -J carl@192.168.50.10 carl@10.7.0.2`.
{ config, lib, ... }:

let
  iface = "wg-brian";
  port = 51821;
  jellyfinPort = 8096;
in
{
  age.secrets.wg-carl-server-key.file = ../../secrets/wg-carl-server-key.age;
  age.secrets.wg-carl-psk.file = ../../secrets/wg-carl-psk.age;

  networking.wireguard.interfaces.${iface} = {
    ips = [ "10.7.0.1/24" ];
    listenPort = port;
    privateKeyFile = config.age.secrets.wg-carl-server-key.path;
    peers = [
      {
        name = "brian-rpi";
        publicKey = "Qod5FpfrKmj1D4QXhZDzw/mOHYlE93ozdGLiAgQ0BkE=";
        presharedKeyFile = config.age.secrets.wg-carl-psk.path;
        allowedIPs = [ "10.7.0.2/32" ];
      }
    ];
  };

  networking.firewall.allowedUDPPorts = [ port ];

  # rpi.nix opens 22 and 8096 on every interface. On wg-brian, allow only
  # Jellyfin plus replies to connections carl-rpi opened; drop the rest.
  # Inserted at the top of nixos-fw so it wins over the global port rules.
  networking.firewall.extraCommands = ''
    iptables -I nixos-fw 1 -i ${iface} -j DROP
    iptables -I nixos-fw 1 -i ${iface} -p tcp --dport ${toString jellyfinPort} -j nixos-fw-accept
    iptables -I nixos-fw 1 -i ${iface} -m conntrack --ctstate ESTABLISHED,RELATED -j nixos-fw-accept
  '';
  networking.firewall.extraStopCommands = ''
    iptables -D nixos-fw -i ${iface} -m conntrack --ctstate ESTABLISHED,RELATED -j nixos-fw-accept 2>/dev/null || true
    iptables -D nixos-fw -i ${iface} -p tcp --dport ${toString jellyfinPort} -j nixos-fw-accept 2>/dev/null || true
    iptables -D nixos-fw -i ${iface} -j DROP 2>/dev/null || true
  '';

  # Never route between wg-brian and the LAN.
  boot.kernel.sysctl."net.ipv4.ip_forward" = lib.mkForce 0;

  # carl-rpi's Jellyfin proxy (from rpi.nix, listening on :8096 everywhere,
  # now also on 10.7.0.1 for brian-rpi): use odin's LAN address directly
  # instead of its Tailscale address, since carl-rpi is on the home LAN.
  services.nginx.virtualHosts."jellyfin".locations."/".proxyPass =
    lib.mkForce "http://192.168.50.33:${toString jellyfinPort}";
}
