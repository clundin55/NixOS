# The *.clundin.dev services live behind Caddy on odin:8888, normally
# reached via a TLS-passthrough proxy on carl-rpi (name -> carl-rpi:443 ->
# odin:8888). Resolve them to loopback instead and proxy straight to odin:
# the LAN address when reachable, seamlessly falling back to odin's
# tailscale address when away. TLS stays end-to-end; Caddy serves the
# *.clundin.dev certificate and routes by SNI/Host, so one passthrough
# covers every endpoint.
#
# Catch-all: systemd-resolved delegates clundin.dev lookups to a local
# dnsmasq, which forwards them upstream and rewrites any answer pointing at
# carl-rpi into loopback. Public DNS has a `*` wildcard to carl-rpi, so every
# service subdomain is picked up with no per-service list here, while the
# apex/www (GitHub Pages), MX and anything pointing elsewhere pass through
# untouched. If carl-rpi's address changes, names just stop being rewritten
# and traffic falls back to going through carl-rpi.
{ ... }:
let
  carlRpiTailscale = "100.119.228.53";
  dnsmasqAddr = "127.0.0.2";
in
{
  services.dnsmasq = {
    enable = true;
    resolveLocalQueries = false;
    settings = {
      listen-address = dnsmasqAddr;
      bind-interfaces = true;
      no-resolv = true;
      no-hosts = true;
      server = [
        "/clundin.dev/1.1.1.1"
        "/clundin.dev/9.9.9.9"
      ];
      alias = "${carlRpiTailscale},127.0.0.1";
    };
  };

  services.resolved.dnsDelegates.clundin-dev.Delegate = {
    DNS = dnsmasqAddr;
    # Routing-only (~): don't make clundin.dev a search domain.
    Domains = "~clundin.dev";
  };

  services.nginx = {
    enable = true;
    streamConfig = ''
      upstream odin-caddy {
        server 192.168.50.33:8888 max_fails=1 fail_timeout=10s;
        server 100.113.49.85:8888 backup;
      }
      server {
        listen 127.0.0.1:443;
        listen [::1]:443;
        proxy_pass odin-caddy;
        proxy_connect_timeout 2s;
      }
    '';
  };
}
