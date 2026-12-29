let
  hostname = "vps-arm.meteor-altered.ts.net";
  dataDir = "/var/lib/aniworld";
  downloadDir = "/home/alex/storage/aniworld";
in {
  environment.persistence."/persist".directories = [dataDir];

  systemd.tmpfiles.rules = [
    "d ${dataDir} 0755 alex users -"
    "d ${downloadDir} 0755 alex users -"
  ];

  virtualisation.oci-containers = {
    backend = "docker";
    containers.aniworld = {
      image = "ghcr.io/phoenixthrush/aniworld-downloader:latest";
      # Run as alex so downloads are writable over the samba `storage` share.
      user = "1000:100";
      ports = ["127.0.0.1:8081:8080"];
      volumes = [
        "${downloadDir}:/app/Downloads"
        "${dataDir}:/home/aniworld/.aniworld"
      ];
    };
  };

  # Tailscale-only, like kokoro (8443).
  services.nginx.virtualHosts.aniworld = {
    serverName = hostname;
    onlySSL = true;
    listen = [
      {
        addr = "0.0.0.0";
        port = 8444;
        ssl = true;
      }
    ];
    sslCertificate = "/var/lib/nginx/${hostname}.crt";
    sslCertificateKey = "/var/lib/nginx/${hostname}.key";
    locations."/" = {
      proxyPass = "http://127.0.0.1:8081";
      proxyWebsockets = true;
    };
  };
}
