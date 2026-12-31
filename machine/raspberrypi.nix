# Raspberry Pi Zero 2 W (512 MB RAM, SD card only), reachable over Wi-Fi and
# Tailscale. Migrated in place from Raspberry Pi OS (Debian 12).
#
# Does NOT import common-linux.nix: that module assumes GRUB/EFI, a btrfs
# root with /persist (impermanence) and a dnscrypt resolver, none of which fit
# this board. The bits of it that do apply are repeated below.
#
# Too small to build its own system: build elsewhere (e.g. on vps-arm) and
# deploy with `nixos-rebuild --target-host`.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}: let
  rpi = inputs.nixos-raspberrypi;
  # nixos-raspberrypi's own package set, built on the nixpkgs it pins: its
  # binary cache has these, unlike the same packages rebuilt on our
  # nixpkgs-unstable (a vendor kernel build is ~1.5 h on vps-arm).
  rpiPkgs = rpi.legacyPackages.aarch64-linux;

  # Same settings as /etc/motion/motion.conf on Raspberry Pi OS, minus
  # log_file (motion logs to the journal instead).
  motionConf = pkgs.writeText "motion.conf" ''
    daemon off
    setup_mode off
    log_level 6
    target_dir /var/lib/motion
    video_device /dev/video0
    width 640
    height 480
    framerate 15
    text_left CAMERA1
    text_right %Y-%m-%d\n%T-%q
    emulate_motion off
    threshold 1500
    despeckle_filter EedDl
    minimum_motion_frames 1
    event_gap 60
    pre_capture 3
    post_capture 0
    picture_output off
    picture_filename %Y%m%d%H%M%S-%q
    movie_output on
    movie_max_time 60
    movie_quality 45
    movie_codec mkv
    movie_filename %t-%v-%Y%m%d%H%M%S
    webcontrol_port 8080
    webcontrol_localhost off
    webcontrol_parms 0
    stream_port 8081
    stream_localhost off
  '';
in {
  imports = [
    rpi.lib.inject-overlays # vendor kernel, firmware and boot loader packages
    rpi.nixosModules.raspberry-pi-02.base
    ../configs/user.nix
  ];

  # The board modules take the flake itself as a module argument.
  _module.args.nixos-raspberrypi = rpi;

  nixpkgs = {
    hostPlatform = "aarch64-linux";
    config.allowUnfree = true; # Raspberry Pi firmware
  };

  boot = {
    # Vendor kernel + boot firmware from the cached package set (see rpiPkgs).
    # The kernel doesn't link against userspace, so pairing it with an
    # unstable system is fine.
    #
    # Unstable's modules and nixos-raspberrypi's loader (on >= 26.11) read
    # kernel.target / kernel.buildDTBs, which kernels built on the older
    # nixpkgs of rpiPkgs don't have. Add them with the values unstable uses
    # for aarch64 (and this host used on 26.05). NixOS re-derives the kernel
    # with `kernel.override` (boot.kernelPackages' apply), so `override` must
    # keep them too. Only passthru-style attributes: store paths don't change,
    # the kernel still comes from the cache.
    kernelPackages = rpiPkgs.linuxPackages_rpi02.extend (_: prev: {
      kernel = let
        withUnstableAttrs = k:
          k
          // {
            target = "Image";
            buildDTBs = true;
            override = f: withUnstableAttrs (k.override f);
          };
      in
        withUnstableAttrs prev.kernel;
    });
    loader.raspberry-pi.firmwarePackage = rpiPkgs.raspberrypifw;
    # Let the Pi firmware load kernel + initrd straight from
    # /boot/firmware/nixos/<generation>/ (os_prefix in config.txt), the same
    # boot path Raspberry Pi OS used, instead of chaining through U-Boot.
    loader.raspberry-pi.bootloader = "kernel";
    kernelParams = ["cfg80211.ieee80211_regdom=DE"];
    tmp.cleanOnBoot = true;

    # One-time takeover of the old Raspberry Pi OS root, replacing the
    # NIXOS_LUSTRATE support that went away with the scripted stage 1:
    # if /etc/NIXOS_LUSTRATE exists, move everything except /nix and /boot
    # into /old-root, then move back the paths listed in that file. Runs
    # before /sysroot/run is bind-mounted and before NixOS activation.
    initrd.systemd.services.lustrate-root = {
      description = "Move the previous Linux installation to /old-root";
      wantedBy = ["initrd.target"];
      requires = ["sysroot.mount"];
      after = ["sysroot.mount"];
      before = ["sysroot-run.mount" "initrd-fs.target"];
      unitConfig = {
        DefaultDependencies = "no";
        ConditionPathExists = "/sysroot/etc/NIXOS_LUSTRATE";
      };
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = "yes";
      };
      path = [pkgs.coreutils];
      script = ''
        root=/sysroot
        shopt -s dotglob
        mkdir -m 0755 -p "$root/old-root.tmp"
        for d in "$root"/*; do
          case "$(basename "$d")" in
            nix | boot | lost+found | old-root.tmp) continue ;;
          esac
          mv "$d" "$root/old-root.tmp/"
        done
        mv "$root/old-root.tmp" "$root/old-root"

        mkdir -m 0755 -p "$root/etc"
        touch "$root/etc/NIXOS"

        while read -r keep; do
          [ -n "$keep" ] || continue
          [ -e "$root/old-root/$keep" ] || continue
          mkdir -m 0755 -p "$root/$(dirname "$keep")"
          mv "$root/old-root/$keep" "$root/$keep"
          echo "kept /$keep"
        done < "$root/old-root/etc/NIXOS_LUSTRATE"
      '';
    };
  };

  fileSystems = {
    # Partitions as created by the Raspberry Pi OS image (labels bootfs/rootfs).
    "/" = {
      device = "/dev/disk/by-partuuid/39d6b2e5-02";
      fsType = "ext4";
      options = ["noatime"];
    };
    "/boot/firmware" = {
      device = "/dev/disk/by-partuuid/39d6b2e5-01";
      fsType = "vfat";
      options = ["noatime" "nofail"];
    };
  };

  zramSwap.enable = true;

  # Keep the closure small: the Pi has slow Wi-Fi and receives every
  # deployment over it.
  hardware = {
    # Instead of all of linux-firmware (~750 MB): the onboard Wi-Fi/BT
    # (BCM43430/1, brcmfmac43430-sdio.raspberrypi,model-zero-2-w.*) only
    # needs the Raspberry Pi wireless firmware.
    enableRedistributableFirmware = lib.mkForce false;
    firmware = [rpiPkgs.raspberrypiWirelessFirmware];
  };
  nixpkgs.flake = {
    # Don't ship the nixpkgs source (~200 MB); nothing evaluates on the Pi.
    setNixPath = false;
    setFlakeRegistry = false;
  };
  # nixos-rebuild & co. (+ Python): deployments run from another machine.
  system.disableInstallerTools = true;
  documentation.nixos.enable = false;

  sops = {
    defaultSopsFile = ../secrets/secrets.yaml;
    # The host key is carried over from Raspberry Pi OS (see NIXOS_LUSTRATE).
    age.sshKeyPaths = ["/etc/ssh/ssh_host_ed25519_key"];
    secrets.hashedPassword.neededForUsers = true;
  };

  networking = {
    hostName = "raspberrypi"; # keeps the raspberrypi.meteor-altered.ts.net name
    # Wi-Fi profiles in /etc/NetworkManager/system-connections are carried
    # over from Raspberry Pi OS.
    networkmanager.enable = true;
    modemmanager.enable = false; # no modem; pulls in libqmi/libmbim
    firewall = {
      trustedInterfaces = ["tailscale0"];
      # motion web control + stream; were reachable on the LAN before too.
      allowedTCPPorts = [8080 8081];
    };
  };

  time.timeZone = "Europe/Berlin";
  i18n.defaultLocale = "en_US.UTF-8";

  nix = {
    channel.enable = false;
    settings = {
      experimental-features = ["nix-command" "flakes"];
      auto-optimise-store = true;
      # Lets `nix copy` / `nixos-rebuild --target-host` push built closures.
      trusted-users = ["root" "@wheel"];
      # Deploys (scripts/deploy-raspberrypi.sh) use --use-substitutes, so the
      # Pi downloads cached paths itself, including the vendor kernel.
      substituters = ["https://nixos-raspberrypi.cachix.org"];
      trusted-public-keys = ["nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="];
      # The default 16 parallel downloads saturate the SD card until the Pi
      # stops answering SSH.
      max-substitution-jobs = 2;
    };
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 14d";
    };
  };

  services = {
    tailscale.enable = true;

    openssh = {
      enable = true;
      openFirewall = true;
      settings = {
        PermitRootLogin = "no";
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        X11Forwarding = false;
      };
    };

    journald.settings.Journal.SystemMaxUse = "200M";
  };

  users = {
    # Camera access for rpicam-*/libcamera: /dev/dma_heap/*, /dev/media*,
    # /dev/video* are root:video 0660.
    users.alex.extraGroups = ["video"];

    users.motion = {
      isSystemUser = true;
      group = "motion";
      extraGroups = ["video"];
    };
    groups.motion = {};
  };

  systemd.services.motion = {
    description = "Motion camera recorder";
    wantedBy = ["multi-user.target"];
    after = ["network.target"];
    serviceConfig = {
      # The Camera Module (OV5647) only works through libcamera; libcamerify
      # preloads libcamera's V4L2 compatibility layer so motion's plain V4L2
      # access to /dev/video0 is served by libcamera.
      ExecStart = "${rpi.packages.aarch64-linux.libcamera}/bin/libcamerify ${pkgs.motion}/bin/motion -n -c ${motionConf}";
      User = "motion";
      Group = "motion";
      SupplementaryGroups = ["video"];
      # Also re-owns the recordings carried over from Raspberry Pi OS
      # (uid 105 there).
      StateDirectory = "motion";
      Restart = "on-failure";
      RestartSec = 10;
    };
  };

  environment.systemPackages = with pkgs; [
    btop
    htop
    (v4l-utils.override {withGUI = false;}) # qv4l2 would pull in Qt + GTK
    # Camera Module (OV5647 on the CSI connector) via the Raspberry Pi
    # libcamera fork: rpicam-hello/-still/-vid, cam, libcamerify. Taken from
    # the flake's own packages (built on the same nixpkgs, so cached).
    rpi.packages.aarch64-linux.libcamera
    # Headless: the defaults pull in Qt5, OpenCV, Wayland, X11/GL and an
    # uncached ffmpeg build. Stills and rpicam-vid (h264 via the hardware
    # encoder, mjpeg, yuv) don't need them.
    (rpi.packages.aarch64-linux.rpicam-apps.override {
      withLibavEncoder = false;
      withEglPreview = false;
      withWaylandPreview = false;
      withQtPreview = false;
      withOpenCVPostProc = false;
      withIMX500 = false;
    })
  ];

  system.stateVersion = "26.05";
}
