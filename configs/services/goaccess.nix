{pkgs, ...}: let
  hostname = "vps-arm.meteor-altered.ts.net";
  port = 8447;
in {
  environment = {
    systemPackages = with pkgs; [
      goaccess
    ];
    persistence."/persist" = {
      directories = [
        "/var/www/goaccess"
      ];
    };
  };

  # Tailscale-only (no auth) via nginx on :8447, like kokoro (:8443) and
  # monize (:8445). Only 80/443 are open publicly; tailscale0 is trusted.
  services.nginx.virtualHosts.goaccess = {
    serverName = hostname;
    onlySSL = true;
    listen = [
      {
        addr = "0.0.0.0";
        port = port;
        ssl = true;
      }
    ];
    sslCertificate = "/var/lib/nginx/${hostname}.crt";
    sslCertificateKey = "/var/lib/nginx/${hostname}.key";
    locations = {
      "/" = {root = "/var/www/goaccess";};
      "/ws" = {
        proxyPass = "http://127.0.0.1:7890";
        proxyWebsockets = true;
      };
    };
  };

  systemd = {
    tmpfiles.settings = {
      "goaccess" = {
        "/var/www/goaccess" = {d.mode = "0755";};
      };
    };

    services = {
      # Limit stack size to reduce memory usage
      fail2ban.serviceConfig.LimitSTACK = 256 * 1024;

      goaccess = {
        description = "GoAccess real-time web log analysis";
        after = ["network.target"];
        wantedBy = ["multi-user.target"];
        script = "${pkgs.gzip}/bin/zcat -f /var/log/nginx/access.* | ${pkgs.goaccess}/bin/goaccess - -o /var/www/goaccess/index.html --log-format='%v %h %^[%d:%t %^]%^\"%r\" %s %b \"%R\" \"%u\"' --real-time-html --ws-url=wss://${hostname}:${toString port}/ws --port 7890 --time-format \"%H:%M:%S\" --date-format \"%d/%b/%Y\"";
        # serviceConfig = {
        #   StateDirectory = "/var/www/goaccess";
        #   # ExecStart = "${pkgs.bash}/bin/bash -c "${pkgs.gzip}/bin/zcat -f /var/log/nginx/access.* | ${pkgs.goaccess}/bin/goaccess -o /var/www/goaccess/index.html --log-format='%v %h %^[%d:%t %^]%^\"%r\" %s %b \"%R\" \"%u\"' --real-time-html --ws-url=wss://${hostname}:${toString port}/ws --port 7890 --time-format \"%H:%M:%S\" --date-format \"%d/%b/%Y\"'";
        #   # ExecStop = "/bin/kill -9 ${MAINPID}";
        # };
      };
    };
  };
}
