# Per-subdomain nginx monitoring for Grafana.
#   nginx -> JSON access log -> Alloy -> Loki -> Grafana ("Nginx / Vhosts" dashboard)
#   nginx stub_status -> nginx-prometheus-exporter -> Prometheus (dashboard 12708)
# Needs configs/services/grafana.nix (Grafana + Prometheus) on the same host.
{
  config,
  lib,
  pkgs,
  ...
}: let
  lokiPort = 3100;
  logFile = "/var/log/nginx/json-access.log";

  # Everything is a string (escape=json), so Loki's `unwrap` converts the numbers.
  # Uses $uri, not $request_uri, so query strings (tokens) never reach the logs.
  # Deliberately NOT named access.*: the goaccess service globs /var/log/nginx/access.*.
  jsonLogFormat = ''
    log_format json_vhost escape=json
      '{'
        '"time":"$time_iso8601",'
        '"host":"$host",'
        '"remote_addr":"$remote_addr",'
        '"method":"$request_method",'
        '"uri":"$uri",'
        '"status":"$status",'
        '"bytes":"$body_bytes_sent",'
        '"request_time":"$request_time",'
        '"upstream_time":"$upstream_response_time",'
        '"user_agent":"$http_user_agent"'
      '}';
    access_log ${logFile} json_vhost;
  '';

  # Panel helpers. `sel` limits every query to the hosts picked in the dashboard.
  sel = ''{job="nginx", host=~"$host"}'';
  lokiDs = {
    type = "loki";
    uid = "loki";
  };

  mkPanel = {
    id,
    title,
    x,
    y,
    w ? 12,
    h ? 8,
    type ? "timeseries",
    unit ? "short",
    targets,
    options ? {},
  }: {
    inherit id title type options;
    gridPos = {inherit x y w h;};
    datasource = lokiDs;
    fieldConfig = {
      defaults = {inherit unit;};
      overrides = [];
    };
    targets =
      lib.imap0 (i: t:
        {
          refId = lib.elemAt lib.strings.upperChars i;
          datasource = lokiDs;
        }
        // t)
      targets;
  };

  rangeQuery = expr: legend: {
    inherit expr;
    legendFormat = legend;
  };
  instantQuery = expr: legend: {
    inherit expr;
    legendFormat = legend;
    queryType = "instant";
  };

  topBars = id: title: x: y: expr: legend:
    mkPanel {
      inherit id title x y;
      w = 8;
      type = "bargauge";
      targets = [(instantQuery expr legend)];
      options = {
        displayMode = "gradient";
        orientation = "horizontal";
        reduceOptions.calcs = ["lastNotNull"];
      };
    };

  dashboard = {
    uid = "nginx-vhosts";
    title = "Nginx / Vhosts";
    tags = ["nginx" "loki"];
    schemaVersion = 39;
    version = 1;
    refresh = "30s";
    time = {
      from = "now-6h";
      to = "now";
    };
    templating.list = [
      {
        name = "host";
        label = "Host";
        type = "query";
        datasource = lokiDs;
        query = {
          type = 1; # label values
          label = "host";
          stream = ''{job="nginx"}'';
        };
        refresh = 2;
        sort = 1;
        multi = true;
        includeAll = true;
        allValue = ".*";
        current = {
          text = "All";
          value = "$__all";
        };
      }
    ];
    panels = [
      (mkPanel {
        id = 1;
        title = "Requests/s by host";
        x = 0;
        y = 0;
        unit = "reqps";
        targets = [(rangeQuery ''sum by (host) (rate(${sel}[$__auto]))'' "{{host}}")];
      })
      (mkPanel {
        id = 2;
        title = "Responses/s by status";
        x = 12;
        y = 0;
        unit = "reqps";
        targets = [(rangeQuery ''sum by (status) (rate(${sel}[$__auto]))'' "{{status}}")];
      })
      (mkPanel {
        id = 3;
        title = "5xx/s by host";
        x = 0;
        y = 8;
        unit = "reqps";
        targets = [(rangeQuery ''sum by (host) (rate({job="nginx", host=~"$host", status=~"5.."}[$__auto]))'' "{{host}}")];
      })
      (mkPanel {
        id = 4;
        title = "4xx/s by host";
        x = 12;
        y = 8;
        unit = "reqps";
        targets = [(rangeQuery ''sum by (host) (rate({job="nginx", host=~"$host", status=~"4.."}[$__auto]))'' "{{host}}")];
      })
      (mkPanel {
        id = 5;
        title = "Bandwidth by host";
        x = 0;
        y = 16;
        unit = "Bps";
        targets = [(rangeQuery ''sum by (host) (rate(${sel} | json bytes="bytes" | unwrap bytes [$__auto]))'' "{{host}}")];
      })
      (mkPanel {
        id = 6;
        title = "p95 request time by host";
        x = 12;
        y = 16;
        unit = "s";
        targets = [(rangeQuery ''quantile_over_time(0.95, ${sel} | json rt="request_time" | unwrap rt [$__auto]) by (host)'' "{{host}}")];
      })
      (topBars 7 "Top hosts" 0 24 ''topk(10, sum by (host) (count_over_time(${sel}[$__range])))'' "{{host}}")
      (topBars 8 "Top URIs" 8 24 ''topk(10, sum by (uri) (count_over_time(${sel} | json uri="uri" [$__range])))'' "{{uri}}")
      (topBars 9 "Top client IPs" 16 24 ''topk(10, sum by (remote_addr) (count_over_time(${sel} | json remote_addr="remote_addr" [$__range])))'' "{{remote_addr}}")
      (mkPanel {
        id = 10;
        title = "Access log";
        type = "logs";
        x = 0;
        y = 32;
        w = 24;
        h = 12;
        targets = [{expr = ''${sel} | json'';}];
        options = {
          wrapLogMessage = true;
          sortOrder = "Descending";
          enableLogDetails = true;
        };
      })
    ];
  };

  # grafana.com dashboard 12708 "NGINX exporter" (server-wide stub_status numbers).
  nginxExporterDashboard = pkgs.fetchurl {
    name = "nginx-exporter.json";
    url = "https://grafana.com/api/dashboards/12708/revisions/1/download";
    hash = "sha256-T1HqWbwt+i/We+Y2B7hcl3CijGxZF5QI38aPcXjk9y0=";
  };

  dashboards = pkgs.runCommand "grafana-nginx-dashboards" {} ''
    mkdir $out
    cp ${pkgs.writeText "nginx-vhosts.json" (builtins.toJSON dashboard)} $out/nginx-vhosts.json
    cp ${nginxExporterDashboard} $out/nginx-exporter.json
  '';
in {
  environment.persistence."/persist".directories = ["/var/lib/loki"];

  services = {
    nginx = {
      # Local-only /nginx_status on 127.0.0.1 for the exporter.
      statusPage = true;
      # Second access log; the existing `main` log (used by goaccess) is unchanged.
      commonHttpConfig = jsonLogFormat;
    };

    prometheus = {
      exporters.nginx = {
        enable = true;
        listenAddress = "127.0.0.1";
        port = 9113;
      };
      scrapeConfigs = [
        {
          job_name = "nginx";
          static_configs = [
            {
              targets = ["127.0.0.1:${toString config.services.prometheus.exporters.nginx.port}"];
              labels.instance = config.networking.hostName;
            }
          ];
        }
      ];
    };

    loki = {
      enable = true;
      configuration = {
        auth_enabled = false;
        server = {
          http_listen_address = "127.0.0.1";
          http_listen_port = lokiPort;
          grpc_listen_address = "127.0.0.1";
          grpc_listen_port = 9096;
        };
        common = {
          instance_addr = "127.0.0.1";
          path_prefix = "/var/lib/loki";
          storage.filesystem = {
            chunks_directory = "/var/lib/loki/chunks";
            rules_directory = "/var/lib/loki/rules";
          };
          replication_factor = 1;
          ring.kvstore.store = "inmemory";
        };
        schema_config.configs = [
          {
            from = "2024-04-01";
            store = "tsdb";
            object_store = "filesystem";
            schema = "v13";
            index = {
              prefix = "index_";
              period = "24h";
            };
          }
        ];
        limits_config.retention_period = "720h"; # 30 days
        compactor = {
          working_directory = "/var/lib/loki/compactor";
          retention_enabled = true;
          delete_request_store = "filesystem";
        };
        analytics.reporting_enabled = false;
      };
    };

    alloy = {
      enable = true;
      extraFlags = ["--disable-reporting"];
    };

    grafana.provision = {
      datasources.settings.datasources = [
        {
          name = "Loki";
          uid = "loki";
          type = "loki";
          access = "proxy";
          url = "http://127.0.0.1:${toString lokiPort}";
        }
      ];
      dashboards.settings.providers = [
        {
          name = "nginx";
          options.path = dashboards;
        }
      ];
    };
  };

  # Alloy tails the JSON log and labels only low-cardinality fields (host, status, method).
  environment.etc."alloy/config.alloy".text = ''
    local.file_match "nginx" {
      path_targets = [{"__path__" = "${logFile}", "job" = "nginx"}]
    }

    loki.source.file "nginx" {
      targets    = local.file_match.nginx.targets
      forward_to = [loki.process.nginx.receiver]
    }

    loki.process "nginx" {
      stage.json {
        expressions = { host = "host", status = "status", method = "method" }
      }
      stage.labels {
        values = { host = "", status = "", method = "" }
      }
      forward_to = [loki.write.local.receiver]
    }

    loki.write "local" {
      endpoint {
        url = "http://127.0.0.1:${toString lokiPort}/loki/api/v1/push"
      }
    }
  '';

  # nginx log files are group-readable by nginx.
  systemd.services.alloy = {
    after = ["nginx.service"];
    serviceConfig.SupplementaryGroups = ["nginx"];
  };
}
