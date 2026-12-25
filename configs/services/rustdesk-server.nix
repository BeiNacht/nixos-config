{
  config,
  lib,
  pkgs,
  ...
}: {
  services = {
    rustdesk-server = {
      enable = true;
      openFirewall = true;
      signal = {
        enable = true;
        # IPv4 literal: szczepan.ski's AAAA record is not reachable, and RustDesk
        # clients don't fall back to IPv4.
        relayHosts = ["152.53.119.246"];
        # "-k _": only accept clients configured with this server's public key
        # (id_ed25519.pub in /var/lib/rustdesk).
        extraArgs = ["-k" "_"];
      };
      relay = {
        enable = true;
        extraArgs = ["-k" "_"];
      };
    };
  };
}
