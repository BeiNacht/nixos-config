{pkgs, ...}: {
  # VNC into the *running* Plasma (Wayland) session via krfb, KDE's desktop
  # sharing server. Capture goes through xdg-desktop-portal-kde (PipeWire
  # screencast + remote-desktop input), so this mirrors the real session
  # rather than spawning a separate one like xrdp in plasma-rdp.nix.
  #
  # krfb listens on TCP 5900. Reach it over the tailnet at
  # <hostname>:5900. Port 5900 is deliberately not opened: on hosts with the
  # firewall on, tailscale0 is already trusted (common-linux.nix). Hosts with
  # the firewall off (e.g. thinkpad) also expose it on the LAN.
  #
  # One-time setup, at the machine itself:
  #   1. Open "Desktop Sharing" (krfb) -> enable "Unattended Access" and set
  #      a password (stored in KWallet / ~/.config/krfbrc on /home).
  #   2. Connect once and approve the portal's screen-sharing prompt with
  #      "Allow restoring" ticked, so later sessions start without a prompt.
  environment.systemPackages = [pkgs.kdePackages.krfb];

  # Start krfb in the background with each graphical login. The unit name
  # matters: xdg-desktop-portal derives the caller's app ID from it, and only
  # recognises the app-<id>@<instance>.service form (what systemd's XDG
  # autostart generator emits). Under a plain "krfb.service" the app ID is
  # empty, the portal won't persist the grant, and every restart re-prompts.
  systemd.user.services."app-org.kde.krfb@autostart" = {
    description = "KDE desktop sharing (VNC) server";
    wantedBy = ["graphical-session.target"];
    partOf = ["graphical-session.target"];
    after = ["graphical-session.target" "plasma-workspace.target"];
    serviceConfig = {
      ExecStart = "${pkgs.kdePackages.krfb}/bin/krfb --nodialog";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };
}
