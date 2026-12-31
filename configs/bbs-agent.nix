# Borg Backup Server agent (https://github.com/marcpope/borgbackupserver),
# declared as a NixOS service. The upstream installer writes its unit to
# /etc/systemd/system, which is read-only on NixOS, so the unit is declared
# here and the installer's steps are done by `bbs-agent-bootstrap` instead.
#
# Per host: create the client in the BBS web UI, copy its API key, then
#   sops secrets/secrets-<host>.yaml     # add:  bbs-api-key: <key>
# The server lives on vps-arm (configs/services/bbs.nix), Tailscale-only.
#
# The agent script itself is downloaded from the server and updates itself;
# only borg and python come from nixpkgs (BBS skips borg updates on NixOS).
{
  config,
  pkgs,
  ...
}: let
  serverUrl = "https://vps-arm.meteor-altered.ts.net:8446";
  agentDir = "/opt/bbs-agent";
  configDir = "/etc/bbs-agent";
  apiKeyFile = config.sops.secrets.bbs-api-key.path;

  tools = with pkgs; [
    borgbackup
    python3
    bash
    curl
    openssh
    coreutils
    findutils
    gnugrep
    gnused
    gawk
    gnutar
    gzip
    util-linux
    systemd
  ];

  # Mirrors the server's own installer (GET /get-agent): download
  # bbs-agent.py once and write config.ini. The agent then fetches its SSH key
  # and updates itself from the server.
  bootstrap = pkgs.writeShellScript "bbs-agent-bootstrap" ''
    set -eu
    key=$(cat ${apiKeyFile})
    mkdir -p ${agentDir} ${configDir}

    if [ ! -s ${agentDir}/bbs-agent.py ]; then
      curl -sSf -H "Authorization: Bearer $key" -o ${agentDir}/bbs-agent.py.tmp \
        "${serverUrl}/api/agent/download?file=bbs-agent.py"
      mv ${agentDir}/bbs-agent.py.tmp ${agentDir}/bbs-agent.py
    fi

    # The key can change in the UI, so always rewrite the config.
    umask 077
    cat > ${configDir}/config.ini <<EOF
    [server]
    url = ${serverUrl}
    api_key = $key

    [agent]
    poll_interval = 30
    EOF
  '';
in {
  sops.secrets.bbs-api-key = {};

  environment.persistence."/persist".directories = [
    agentDir
    configDir
    # borg's chunk cache and repo-security state; losing them makes every
    # backup after a reboot re-read all files.
    "/root/.cache/borg"
    "/root/.config/borg"
  ];

  systemd.services.bbs-agent = {
    description = "Borg Backup Server agent";
    wantedBy = ["multi-user.target"];
    after = ["network-online.target" "tailscaled.service"];
    wants = ["network-online.target"];
    path = tools;
    environment = {
      BBS_AGENT_DIR = agentDir;
      BBS_PYTHON = "${pkgs.python3}/bin/python3";
      LC_ALL = "C.UTF-8";
      LANG = "C.UTF-8";
    };
    serviceConfig = {
      ExecStartPre = "${bootstrap}";
      ExecStart = "${pkgs.python3}/bin/python3 ${agentDir}/bbs-agent.py";
      Restart = "always";
      RestartSec = 10;
    };
  };
}
