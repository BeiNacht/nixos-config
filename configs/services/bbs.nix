# Borg Backup Server (https://github.com/marcpope/borgbackupserver), one
# all-in-one container (MariaDB, ClickHouse, Apache, sshd, cron).
# Tailscale-only: the container publishes on loopback only, and nginx exposes
# it on tailscale-reachable ports (the public firewall leaves them closed,
# tailscale0 is a trusted interface):
#   web UI  https://vps-arm.meteor-altered.ts.net:8446  (nginx vhost)
#   borg    vps-arm.meteor-altered.ts.net:2222          (nginx stream -> sshd)
# Data lives in the `bbs-data` docker volume under /var/lib/docker, which
# docker.nix persists. First login: `docker logs bbs` shows the admin password.
{
  config,
  pkgs,
  ...
}: let
  hostname = "vps-arm.meteor-altered.ts.net";
  webPort = 8446;
  sshPort = 2222;
  # Loopback ports the container is published on.
  containerWebPort = 8083;
  containerSshPort = 2223;
in {
  virtualisation.oci-containers = {
    backend = "docker";
    containers.bbs = {
      # Pinned: oci-containers never re-pulls a tag that is already present, so
      # `latest` stays at whatever was cached first. Bump to upgrade (migrations
      # run on start; upgrade the server before the agents).
      image = "marcpope/borgbackupserver:v2.102.5";
      environment = {
        # What agents are told to connect to.
        APP_URL = "https://${hostname}:${toString webPort}";
        WEB_PORT = toString webPort;
        SSH_PORT = toString sshPort;
        # nginx connects from the docker bridge gateway.
        TRUSTED_PROXIES = "172.16.0.0/12";
      };
      volumes = ["bbs-data:/var/bbs"];
      ports = [
        "127.0.0.1:${toString containerWebPort}:80"
        "127.0.0.1:${toString containerSshPort}:22"
      ];
      # MariaDB and ClickHouse need time to flush on stop. Logs go to journald
      # (the NixOS docker default), which has its own size cap.
      extraOptions = ["--stop-timeout=90"];
    };
  };

  systemd.services.docker-bbs.serviceConfig.TimeoutStopSec = 120;

  services.nginx = {
    virtualHosts.bbs = {
      serverName = hostname;
      onlySSL = true;
      listen = [
        {
          addr = "0.0.0.0";
          port = webPort;
          ssl = true;
        }
      ];
      sslCertificate = "/var/lib/nginx/${hostname}.crt";
      sslCertificateKey = "/var/lib/nginx/${hostname}.key";
      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString containerWebPort}";
        # Large restore downloads are extracted before the first byte is sent.
        extraConfig = ''
          proxy_read_timeout 3600s;
        '';
      };
    };

    # Borg-over-SSH to the container. Long idle timeout: repo check/compact
    # can be silent for a long time.
    streamConfig = ''
      server {
        listen 0.0.0.0:${toString sshPort};
        proxy_pass 127.0.0.1:${toString containerSshPort};
        proxy_timeout 1d;
      }
    '';
  };
}
