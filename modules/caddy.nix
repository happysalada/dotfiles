{ ... }:

{
  # Open ports in the firewall.
  networking.firewall.allowedTCPPorts = [
    80
    443
  ];

  services.caddy = {
    enable = true;
    # acmeCA = "https://acme-staging-v02.api.letsencrypt.org/directory"; # comment once tested
    email = "raphael@sassy.technology";
    extraConfig = ''
      (ban_bot) {
        @bot {
          path *.php */wp-includes/* */wp-content/* */cgi-bin/* *.asp *.aspx *.ini *.cgi *.xhtml *.log
        }
        respond @bot "FU" 1020 {
          close
        }
      }
      (static_assets) {
        @static_assets {
          path *.png /images/* /css/* /js/* /fonts/*
        }
      }
      (websockets) {
        @websockets {
        	header Connection *Upgrade*
        	header Upgrade websocket
        }
      }
      (security_headers) {
        header {
          X-Frame-Options "SAMEORIGIN"
          X-XSS-Protection "1; mode=block"
          X-Content-Type-Options "nosniff"
        }
      }
    '';
  };

  # Caddy held 18 GB of anonymous memory after eight days against a 100 MB live
  # Go heap: pages it had stopped using and never gave back. This build bundles
  # github.com/KimMachineGun/automemlimit, which reads the cgroup limit and sets
  # GOMEMLIMIT from it, so a cap here is what makes the runtime return memory
  # instead of sitting on its high-water mark. MemoryHigh adds reclaim pressure
  # before the hard backstop, and the tunnel in front of fundies.io means this
  # process needs nowhere near 4G.
  systemd.services.caddy.serviceConfig = {
    MemoryHigh = "3G";
    MemoryMax = "4G";
  };
}
