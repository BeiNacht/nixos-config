# Monize (https://github.com/kenlasko/monize): postgres + backend + frontend.
# Tailscale-only via nginx on :8445, like kokoro (:8443) and aniworld (:8444).
{
  config,
  pkgs,
  ...
}: let
  hostname = "vps-arm.meteor-altered.ts.net";
  stateDir = "/var/lib/monize";
  network = "monize";
  frontendPort = 8082;
  publicPort = 8445;

  db = {
    POSTGRES_DB = "monize";
    POSTGRES_USER = "monize_user";
  };

  # KEY=value lines: POSTGRES_PASSWORD, DATABASE_PASSWORD (same value, read by
  # the backend), JWT_SECRET and ENCRYPTION_KEY.
  envFile = config.sops.secrets.monize-env.path;
  dockerBin = "${config.virtualisation.docker.package}/bin/docker";
in {
  sops.secrets.monize-env = {};

  environment.persistence."/persist".directories = [stateDir];

  systemd = {
    # postgres data dir is chowned by the image entrypoint; the backend runs as
    # uid/gid 1001 (nestjs:nodejs) and writes backups and attachments.
    tmpfiles.rules = [
      "d ${stateDir} 0755 root root -"
      "d ${stateDir}/postgres 0700 root root -"
      "d ${stateDir}/pgdump 0700 root root -"
      "d ${stateDir}/backups 0750 1001 1001 -"
      "d ${stateDir}/attachments 0750 1001 1001 -"
    ];

    services = {
      docker-network-monize = {
        description = "Docker network for Monize";
        after = ["docker.service"];
        requires = ["docker.service"];
        wantedBy = ["multi-user.target"];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${pkgs.runtimeShell} -c '${dockerBin} network inspect ${network} >/dev/null 2>&1 || ${dockerBin} network create ${network}'";
        };
      };

      docker-monize-postgres = {
        after = ["docker-network-monize.service"];
        requires = ["docker-network-monize.service"];
      };
      docker-monize-backend = {
        after = ["docker-network-monize.service"];
        requires = ["docker-network-monize.service"];
      };
      docker-monize-frontend = {
        after = ["docker-network-monize.service"];
        requires = ["docker-network-monize.service"];
      };

      # Consistent logical dump; the raw data dir is also covered by borg.
      monize-pgdump = {
        description = "Dump the Monize database";
        after = ["docker-monize-postgres.service"];
        path = [pkgs.gzip pkgs.findutils pkgs.coreutils];
        serviceConfig.Type = "oneshot";
        script = ''
          set -euo pipefail
          out="${stateDir}/pgdump/monize-$(date +%F).sql.gz"
          ${dockerBin} exec monize-postgres pg_dump -U ${db.POSTGRES_USER} ${db.POSTGRES_DB} | gzip > "$out.tmp"
          mv "$out.tmp" "$out"
          find ${stateDir}/pgdump -name 'monize-*.sql.gz' -mtime +14 -delete
        '';
        startAt = "*-*-* 23:15:00";
      };
    };
  };

  virtualisation.oci-containers = {
    backend = "docker";

    containers = {
      monize-postgres = {
        image = "postgres:16-alpine";
        environment = db;
        environmentFiles = [envFile];
        volumes = ["${stateDir}/postgres:/var/lib/postgresql/data"];
        extraOptions = ["--network=${network}"];
      };

      monize-backend = {
        image = "ghcr.io/kenlasko/monize-backend:latest";
        dependsOn = ["monize-postgres"];
        environment = {
          NODE_ENV = "production";
          PORT = "3000";
          DATABASE_HOST = "monize-postgres";
          DATABASE_PORT = "5432";
          DATABASE_NAME = db.POSTGRES_DB;
          DATABASE_USER = db.POSTGRES_USER;
          PUBLIC_APP_URL = "https://${hostname}:${toString publicPort}";
          CORS_ORIGIN = "https://${hostname}:${toString publicPort}";
          BACKUP_CONTAINER_DIR = "/data/backups";
          ATTACHMENT_CONTAINER_DIR = "/data/attachments";
          ATTACHMENT_HOST_DIR = "${stateDir}/attachments";
        };
        environmentFiles = [envFile];
        volumes = [
          "${stateDir}/backups:/data/backups"
          "${stateDir}/attachments:/data/attachments"
        ];
        extraOptions = [
          "--network=${network}"
          "--read-only"
          "--tmpfs=/tmp"
          "--security-opt=no-new-privileges:true"
          "--cap-drop=ALL"
        ];
      };

      monize-frontend = {
        image = "ghcr.io/kenlasko/monize-frontend:latest";
        dependsOn = ["monize-backend"];
        environment = {
          NODE_ENV = "production";
          PORT = "3000";
          INTERNAL_API_URL = "http://monize-backend:3000";
          PUBLIC_APP_URL = "https://${hostname}:${toString publicPort}";
        };
        ports = ["127.0.0.1:${toString frontendPort}:3000"];
        extraOptions = [
          "--network=${network}"
          "--read-only"
          "--tmpfs=/tmp"
          "--security-opt=no-new-privileges:true"
          "--cap-drop=ALL"
        ];
      };
    };
  };

  services.nginx.virtualHosts.monize = {
    serverName = hostname;
    onlySSL = true;
    listen = [
      {
        addr = "0.0.0.0";
        port = publicPort;
        ssl = true;
      }
    ];
    sslCertificate = "/var/lib/nginx/${hostname}.crt";
    sslCertificateKey = "/var/lib/nginx/${hostname}.key";
    locations."/" = {
      proxyPass = "http://127.0.0.1:${toString frontendPort}";
      proxyWebsockets = true;
    };
  };
}
