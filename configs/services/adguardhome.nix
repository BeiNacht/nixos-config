{
  config,
  pkgs,
  lib,
  ...
}: let
  vhosts = import ../nginx-vhosts.nix;
  dns-domain = "dns.szczepan.ski";
in {
  # Hand the ACME cert to AdGuard via systemd credentials: the service runs with
  # DynamicUser, so copying/chowning files into its state dir is unreliable
  # (it failed with "permission denied" and DoT/DoH never came up).
  security.acme.certs.${dns-domain}.reloadServices = ["adguardhome.service"];

  systemd.services.adguardhome = {
    wants = ["acme-${dns-domain}.service"];
    after = ["acme-${dns-domain}.service"];
    serviceConfig.LoadCredential = [
      "chain.pem:/var/lib/acme/${dns-domain}/fullchain.pem"
      "key.pem:/var/lib/acme/${dns-domain}/key.pem"
    ];
  };

  services = {
    nginx = {
      virtualHosts = {
        ${dns-domain} = vhosts.proxy "https://127.0.0.1:3004/";
      };
    };

    resolved = {
      enable = true;
      # This prevents resolved from listening on 127.0.0.53:53
      settings = {
        Resolve = {
          DNSStubListener = false;
        };
      };
    };

    adguardhome = {
      enable = true;
      mutableSettings = true;
      settings = {
        http.address = "127.0.0.1:3002";
        users = [
          {
            name = "alex";
            password = "$2y$10$UhKvi4oztTfULWlIKnQhveORKXpIKCqpawJ/skSBAH96Njn4YDhTC";
          }
        ];
        dns = {
          bind_hosts = [
            "0.0.0.0"
          ];
          port = 53;
          # Don't serve /etc/hosts entries (e.g. nextcloud -> 127.0.0.1) to DNS clients.
          hostsfile_enabled = false;
          upstream_dns = [
            "https://dns.quad9.net/dns-query"
            "sdns://AgcAAAAAAAAADTk0LjE0MC4xNC4xNDAgmjo09yfeubylEAPZzpw5-PJ92cUkKQHCurGkTmNaAhkNOTQuMTQwLjE0LjE0MAovZG5zLXF1ZXJ5"
            "tls://one.one.one.one"
            "tls://dns.google"
          ];
          cache_size = 4194304;
          cache_ttl_min = 2400;
          cache_ttl_max = 84600;
        };
        filtering = {
          protection_enabled = true;
          filtering_enabled = true;

          parental_enabled = false; # Parental control-based DNS requests filtering.
          safe_search = {
            enabled = false; # Enforcing "Safe search" option for search engines, when possible.
          };
        };
        statistics = {
          enabled = true;
          interval = "24h";
        };
        tls = {
          server_name = dns-domain;
          enabled = true;
          allow_unencrypted_doh = false;
          port_dns_over_tls = 853;
          port_dns_over_quic = 0;
          port_https = 3004;
          certificate_chain = "";
          private_key = "";
          certificate_path = "/run/credentials/adguardhome.service/chain.pem";
          private_key_path = "/run/credentials/adguardhome.service/key.pem";
        };
        querylog = {
          enabled = true;
          interval = "1h";
        };
        # The following notation uses map
        # to not have to manually create {enabled = true; url = "";} for every filter
        # This is,qq however, fully optional
        filters =
          map (url: {
            enabled = true;
            url = url;
          }) [
            "https://adguardteam.github.io/HostlistsRegistry/assets/filter_9.txt" # The Big List of Hacked Malware Web Sites
            "https://adguardteam.github.io/HostlistsRegistry/assets/filter_11.txt" # malicious url blocklist
          ];
      };
    };
  };
}
