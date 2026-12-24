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
        relayHosts = ["szczepan.ski"];
      };
      relay = {
        enable = true;
      };
    };
  };
}
