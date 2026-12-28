# Shared samba server settings used by every host that exposes shares
# (desktop, mini, homeserver, vps-arm, framework, nixos-vm-fusion). Hosts only
# need to import this and then set their own `services.samba.settings.<share>`
# blocks, usually via the presets in samba-shares.nix.
{...}: {
  services.samba = {
    enable = true;
    settings.global = {
      workgroup = "WORKGROUP";
      "server string" = "server";
      "netbios name" = "server";
      security = "user";
      "guest account" = "nobody";
      "map to guest" = "bad user";
      logging = "systemd";
      "max log size" = 50;
      "invalid users" = [
        "root"
      ];
      "passwd program" = "/run/wrappers/bin/passwd %u";

      # macOS negotiates its AAPL SMB extensions once per connection, so once
      # the Time Machine share (vfs_fruit) is mounted it expects fruit on every
      # share; without it, Finder can create folders on plain shares but not
      # open them. Load fruit for all shares, as vfs_fruit(8) recommends.
      "vfs objects" = "catia fruit streams_xattr";
      "fruit:metadata" = "stream";
      "fruit:model" = "MacSamba";
      "fruit:posix_rename" = "yes";
      "fruit:veto_appledouble" = "no";
      "fruit:nfs_aces" = "no";
      "fruit:wipe_intentionally_left_blank_rfork" = "yes";
      "fruit:delete_empty_adfiles" = "yes";
    };
  };
}
