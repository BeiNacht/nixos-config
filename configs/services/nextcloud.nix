{
  config,
  lib,
  pkgs,
  inputs,
  ...
}: let
  vhosts = import ../nginx-vhosts.nix;
in {
  imports = [
    ./postgres.nix
  ];

  sops = {
    secrets = {
      nextcloud-password = {
        owner = "nextcloud";
        group = "nextcloud";
      };
    };
  };

  environment = {
    persistence."/persist" = {
      directories = [
        "/var/lib/nextcloud"
        "/var/lib/redis-nextcloud"
      ];
    };
  };

  services = {
    nginx = {
      virtualHosts = {
        ${config.services.nextcloud.hostName} = {
          forceSSL = true;
          enableACME = true;
        };

        # ${config.services.collabora-online.settings.server_name} =
        #   vhosts.proxy "http://[::1]:${toString config.services.collabora-online.port}";
      };
    };

    postgresql = {
      ensureDatabases = [
        config.services.nextcloud.config.dbname
      ];
      ensureUsers = [
        {
          name = config.services.nextcloud.config.dbuser;
          ensureDBOwnership = true;
        }
      ];
    };

    nextcloud = {
      enable = true;
      hostName = "nextcloud.szczepan.ski";

      # Need to manually increment with every major upgrade.
      package = pkgs.nextcloud35;

      # TEMPORARY: PHP 8.4.27 from nixpkgs master for PHP2Shell
      # (CVE-2026-109618/109619). Drop once nixos-unstable has php84 >= 8.4.27.
      phpPackage = inputs.nixpkgs-master.legacyPackages.${pkgs.stdenv.hostPlatform.system}.php84;

      # Let NixOS install and configure the database automatically.
      database.createLocally = true;

      # Let NixOS install and configure Redis caching automatically.
      configureRedis = true;

      # Increase the maximum file upload size to avoid problems uploading videos.
      maxUploadSize = "16G";
      https = true;

      autoUpdateApps = {
        enable = true; # Set what time makes sense for you
        startAt = "05:00:00";
      };

      extraAppsEnable = true;
      extraApps = with config.services.nextcloud.package.packages.apps; {
        # List of apps we want to install and are already packaged in
        # https://github.com/NixOS/nixpkgs/blob/master/pkgs/servers/nextcloud/packages/nextcloud-apps.json
        inherit
          # bookmarks
          calendar
          contacts
          deck
          end_to_end_encryption
          music
          notes
          notify_push
          onlyoffice
          phonetrack
          previewgenerator
          tasks
          unroundedcorners
          richdocuments # Collabora Online for Nextcloud - https://apps.nextcloud.com/apps/richdocuments
          ;
      };

      phpOptions = {
        "opcache.interned_strings_buffer" = "64";
      };

      settings = {
        overwriteProtocol = "https";
        default_phone_region = "DE";
        log_type = "file";
        "memories.exiftool" = "${lib.getExe pkgs.exiftool}";
        "memories.vod.ffmpeg" = "${lib.getExe pkgs.ffmpeg-headless}";
        "memories.vod.ffprobe" = "${pkgs.ffmpeg-headless}/bin/ffprobe";
        "overwrite.cli.url" = "https://${config.services.nextcloud.hostName}";
        "maintenance_window_start" = "1";
      };

      config = {
        dbtype = "pgsql";
      };
    };
  };

  systemd.services = {
    nextcloud-cron = {
      path = [pkgs.perl];
    };
  };

  networking.hosts = {
    "127.0.0.1" = ["nextcloud.szczepan.ski" "collabora.szczepan.ski"];
    "::1" = ["nextcloud.szczepan.ski" "collabora.szczepan.ski"];
  };
}
