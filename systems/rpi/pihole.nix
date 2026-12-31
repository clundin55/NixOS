# carl-rpi: Pi-hole for the home LAN, replacing the Pi-hole container on odin
# (which stays as the secondary DNS server for now).
#
# The router's DHCP hands out carl-rpi (192.168.50.10) as primary DNS and
# odin (192.168.50.33) as secondary. Nothing forces clients through it:
# devices with hard-coded DNS can still bypass it (stock ASUS firmware has no
# DNS Director).
#
# Web UI: http://192.168.50.10:8101/admin. Its password isn't in the repo; set
# it once on carl-rpi with `sudo pihole setpassword`.
{ ... }:

let
  carlRpi = "192.168.50.10";
in
{
  services.pihole-ftl = {
    enable = true;
    openFirewallDNS = true;
    openFirewallWebserver = true;

    settings = {
      dns = {
        upstreams = [
          "8.8.8.8"
          "8.8.4.4"
        ];
        # Answer only clients on directly connected networks (the LAN).
        # wg-brian is also directly connected, but carl-rpi's firewall drops
        # DNS from it (wg-brian-server.nix).
        listeningMode = "LOCAL";
      };

      # Local names. dnsmasq picks the most specific match, so the host
      # entries win over the *.clundin.dev wildcard.
      #  - *.clundin.dev -> carl-rpi, whose nginx passes 443 through to Caddy
      #    on odin:8888 (odin's own 443 is the Synology portal).
      #  - odin/loki are machines rather than web services (ssh etc.).
      misc.dnsmasq_lines = [
        "address=/clundin.dev/${carlRpi}"
        "address=/odin.clundin.dev/192.168.50.33"
        "address=/loki.clundin.dev/192.168.50.18"
      ];
    };

    lists = [
      {
        url = "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts";
        description = "StevenBlack unified hosts (ads + malware)";
      }
    ];

    # Keep the query log from growing forever on the SD card.
    queryLogDeleter = {
      enable = true;
      age = 30;
    };
  };

  services.pihole-web = {
    enable = true;
    ports = [ "8101" ];
  };
}
