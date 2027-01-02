{
  config,
  lib,
  pkgs,
  ...
}: let
  vhosts = import ../nginx-vhosts.nix;

  # "Node Exporter Full" (grafana.com dashboard 1860), provisioned read-only.
  nodeExporterDashboard = pkgs.fetchurl {
    name = "node-exporter-full.json";
    url = "https://grafana.com/api/dashboards/1860/revisions/42/download";
    hash = "sha256-pNgn6xgZBEu6LW0lc0cXX2gRkQ8lg/rer34SPE3yEl4=";
  };

  dashboards = pkgs.runCommand "grafana-dashboards" {} ''
    mkdir $out
    cp ${nodeExporterDashboard} $out/node-exporter-full.json
  '';
in {
  sops.secrets.grafana-secret-key = {
    owner = "grafana";
    group = "grafana";
  };

  # Grafana and Prometheus keep state in /var/lib/{grafana,prometheus2}.
  environment.persistence."/persist".directories = [
    "/var/lib/grafana"
    "/var/lib/prometheus2"
  ];

  services = {
    nginx.virtualHosts."grafana.szczepan.ski" = vhosts.proxy "http://${toString config.services.grafana.settings.server.http_addr}:${toString config.services.grafana.settings.server.http_port}";

    grafana = {
      enable = true;
      settings = {
        # Encrypts secrets in Grafana's DB; losing it makes them unreadable.
        security.secret_key = "$__file{${config.sops.secrets.grafana-secret-key.path}}";
        server = {
          # Listening Address
          http_addr = "127.0.0.1";
          # and Port
          http_port = 3005;
          # Grafana needs to know on which domain and URL it's running
          domain = "grafana.szczepan.ski";
          # root_url = "https://grafana.szczepan.ski/"; # Not needed if it is `https://your.domain/`
          # serve_from_sub_path = true;
        };
      };

      provision = {
        enable = true;
        datasources.settings = {
          apiVersion = 1;
          # One-time: the first deploy created "Prometheus" with a random uid; adding
          # uid = "prometheus" then makes provisioning fail ("data source not found").
          # Delete it so it is recreated with the fixed uid.
          # TEMPORARY: remove after one good start (see README "Temporary workarounds").
          deleteDatasources = [
            {
              name = "Prometheus";
              orgId = 1;
            }
          ];
          datasources = [
            {
              name = "Prometheus";
              uid = "prometheus";
              type = "prometheus";
              access = "proxy";
              url = "http://127.0.0.1:${toString config.services.prometheus.port}";
              isDefault = true;
              jsonData.timeInterval = "15s";
            }
          ];
        };
        dashboards.settings = {
          apiVersion = 1;
          providers = [
            {
              name = "default";
              options.path = dashboards;
            }
          ];
        };
      };
    };

    prometheus = {
      enable = true;
      listenAddress = "127.0.0.1";
      port = 9090;
      retentionTime = "90d";

      exporters.node = {
        enable = true;
        listenAddress = "127.0.0.1";
        port = 9100;
        enabledCollectors = ["systemd"];
      };

      scrapeConfigs = [
        {
          job_name = "node";
          static_configs = [
            {
              targets = ["127.0.0.1:${toString config.services.prometheus.exporters.node.port}"];
              labels.instance = config.networking.hostName;
            }
          ];
        }
      ];
    };
  };
}
