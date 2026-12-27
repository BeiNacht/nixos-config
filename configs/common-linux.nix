{
  config,
  pkgs,
  lib,
  inputs,
  utils,
  ...
}: let
  rootFs = config.fileSystems."/";
  rootDeviceUnit = "${utils.escapeSystemdPath rootFs.device}.device";
  rollbackRoot =
    rootFs.fsType
    == "btrfs"
    && builtins.elem "subvol=root" rootFs.options;
in {
  imports = [
    ./common.nix
  ];

  time.timeZone = "Europe/Berlin";

  boot = {
    loader = {
      efi.canTouchEfiVariables = true;
      grub = {
        enable = true;
        device = "nodev";
        efiSupport = true;
        configurationLimit = 10;
        enableCryptodisk = true;
        useOSProber = true;
        # /boot is FAT (no journal): flush the freshly written grub.cfg right
        # away, so a crash shortly after a rebuild can't leave it empty
        # (happened on thinkpad 2026-12-27, leaving only a GRUB shell).
        extraInstallCommands = "${pkgs.coreutils}/bin/sync -f /boot";
      };
    };

    tmp = {
      useTmpfs = lib.mkDefault true;
      cleanOnBoot = true;
    };
    consoleLogLevel = 0;
    kernel.sysctl = {
      "vm.max_map_count" = 262144;
      # On a hard/soft lockup, dump every CPU's stack, not just the one that
      # tripped the watchdog: the CPU holding the contended lock is usually
      # the culprit and is otherwise missing from the report.
      "kernel.hardlockup_all_cpu_backtrace" = 1;
      "kernel.softlockup_all_cpu_backtrace" = 1;
    };
    supportedFilesystems = ["btrfs"];

    # Roll / back to the blank snapshot on every boot (impermanence). Runs only
    # on hosts whose / is a btrfs "root" subvolume and that have a "root-blank"
    # snapshot next to it; everything else must be listed under /persist.
    initrd.systemd.services.restore-root = lib.mkIf rollbackRoot {
      description = "Restore blank /root subvolume in initrd";
      wantedBy = ["initrd.target"];
      requires = [rootDeviceUnit];
      after = [rootDeviceUnit];
      before = ["sysroot.mount"];
      unitConfig.DefaultDependencies = "no";
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = "yes";
      };
      path = [pkgs.btrfs-progs pkgs.coreutils pkgs.util-linux];
      script = ''
        mkdir -p /mnt

        # Mount the btrfs top level so we can manipulate subvolumes.
        mount -t btrfs -o subvol=/ ${rootFs.device} /mnt

        if [ ! -d /mnt/root-blank ]; then
          echo "no root-blank snapshot found, skipping rollback"
          umount /mnt
          exit 0
        fi

        # Remove subvolumes under /root first to allow deleting /root.
        btrfs subvolume list -o /mnt/root |
        cut -f9 -d' ' |
        while read subvolume; do
          echo "deleting /$subvolume subvolume..."
          btrfs subvolume delete "/mnt/$subvolume"
        done &&
        echo "deleting /root subvolume..." &&
        btrfs subvolume delete /mnt/root

        echo "restoring blank /root subvolume..."
        btrfs subvolume snapshot /mnt/root-blank /mnt/root

        # Unmount and continue boot.
        umount /mnt
      '';
    };
  };

  sops = {
    defaultSopsFile = lib.mkDefault ../secrets/secrets.yaml;
    validateSopsFiles = true;
    age = {
      sshKeyPaths = ["/persist/etc/ssh/ssh_host_ed25519_key"];
      keyFile = "/persist/var/lib/sops-nix/key.txt";
      generateKey = true;
    };

    secrets = {
      hashedPassword = {
        neededForUsers = true;
        sopsFile = ../secrets/secrets.yaml;
      };
    };
  };

  environment = {
    # Don't install the /lib/ld-linux.so.2 stub. This saves one instance of nixpkgs.
    ldso32 = null;

    shells = with pkgs; [bashInteractive zsh];

    systemPackages = with pkgs; [
      btrfs-progs # utils for btrfs

      nethogs
      iotop
      nmon

      lm_sensors

      hdparm

      nodejs
    ];

    persistence."/persist" = {
      directories = [
        "/var/lib/nixos"
        # Kernel panic logs archived from efi-pstore by systemd-pstore; without
        # this they are wiped with / on the next boot.
        "/var/lib/systemd/pstore"
        "/var/lib/tailscale"
        "/var/lib/tuptime"
        "/var/lib/vnstat"
      ];
      files = [
        "/etc/machine-id"
        # "/etc/NIXOS"
        "/etc/ssh/ssh_host_ed25519_key"
        "/etc/ssh/ssh_host_ed25519_key.pub"
        "/etc/ssh/ssh_host_rsa_key"
        "/etc/ssh/ssh_host_rsa_key.pub"
      ];
    };
  };

  i18n = {
    defaultLocale = "en_US.UTF-8";
    extraLocaleSettings = {
      LANGUAGE = "en_US.UTF-8";
      LC_ALL = "en_US.UTF-8";
    };
    supportedLocales = [
      "en_US.UTF-8/UTF-8"
      "de_DE.UTF-8/UTF-8"
      "de_DE/ISO-8859-1"
    ];
  };

  networking = {
    nameservers = ["127.0.0.1"];
    # If using dhcpcd:
    dhcpcd.extraConfig = "nohook resolv.conf";
    # If using NetworkManager:
    networkmanager.dns = "none";

    firewall = {
      # Allow PMTU / DHCP
      allowPing = true;

      # Keep dmesg/journalctl -k output readable by NOT logging
      # each refused connection on the open internet.
      logRefusedConnections = false;
      trustedInterfaces = ["tailscale0"];
    };

    # useNetworkd = true;
  };

  nix = {
    channel.enable = false;
    settings = {
      auto-optimise-store = true;
      experimental-features = ["nix-command" "flakes"];
      connect-timeout = 5;
      log-lines = 25;
      max-free = 3000 * 1024 * 1024;
      min-free = 512 * 1024 * 1024;
      builders-use-substitutes = true;
      nix-path = ["nixpkgs=${inputs.nixpkgs-unstable}"];
    };

    daemonCPUSchedPolicy = "batch";
    daemonIOSchedClass = "idle";
    daemonIOSchedPriority = 7;
  };

  programs = {
    nh = {
      enable = true;
      clean = {
        enable = true;
        extraArgs = "--keep-since 14d";
      };
      flake = "/home/alex/nixos-config";
    };
    fuse.userAllowOther = true;

    # command-not-found = {
    #   enable = true;
    # };

    nix-index = {
      enable = true;
      enableZshIntegration = true;
    };
  };

  services = {
    vnstat.enable = true;
    tuptime.enable = true;
    tailscale.enable = true;

    locate = {
      enable = true;
      prunePaths = [
        "/tmp"
        "/var/tmp"
        "/var/cache"
        "/var/lock"
        "/var/run"
        "/var/spool"
        "/nix/var/log/nix"
      ];
    };

    openssh = {
      enable = true;
      settings = {
        PermitRootLogin = "no";
        PasswordAuthentication = false;
        X11Forwarding = false;
        KbdInteractiveAuthentication = false;
        UseDns = false;
        # unbind gnupg sockets if they exists
        StreamLocalBindUnlink = true;

        # Use key exchange algorithms recommended by `nixpkgs#ssh-audit`
        KexAlgorithms = [
          "curve25519-sha256"
          "curve25519-sha256@libssh.org"
          "diffie-hellman-group16-sha512"
          "diffie-hellman-group18-sha512"
          "sntrup761x25519-sha512@openssh.com"
        ];
      };
      openFirewall = true;
    };

    dnscrypt-proxy = {
      enable = true;
      settings = {
        ipv6_servers = true;
        require_dnssec = true;

        sources.public-resolvers = {
          urls = [
            "https://raw.githubusercontent.com/DNSCrypt/dnscrypt-resolvers/master/v3/public-resolvers.md"
            "https://download.dnscrypt.info/resolvers-list/v3/public-resolvers.md"
          ];
          cache_file = "/var/lib/dnscrypt-proxy2/public-resolvers.md";
          minisign_key = "RWQf6LRCGA9i53mlYecO4IzT51TGPpvWucNSCh1CBM0QTaLn73Y7GFO3";
        };

        # You can choose a specific set of servers from https://github.com/DNSCrypt/dnscrypt-resolvers/blob/master/v3/public-resolvers.md
        # server_names = [ ... ];
      };
    };

    journald = {settings.Journal.SystemMaxUse = lib.mkDefault "500M";};
  };

  # The notion of "online" is a broken concept
  # https://github.com/systemd/systemd/blob/e1b45a756f71deac8c1aa9a008bd0dab47f64777/NEWS#L13
  systemd = {
    services.NetworkManager-wait-online.enable = false;
    network.wait-online.enable = false;

    # FIXME: Maybe upstream?
    # Do not take down the network for too long when upgrading,
    # This also prevents failures of services that are restarted instead of stopped.
    # It will use `systemctl restart` rather than stopping it with `systemctl stop`
    # followed by a delayed `systemctl start`.
    services.systemd-networkd.stopIfChanged = false;
    # Services that are only restarted might be not able to resolve when resolved is stopped before
    services.systemd-resolved.stopIfChanged = false;

    services.nix-gc.serviceConfig = {
      CPUSchedulingPolicy = "batch";
      IOSchedulingClass = "idle";
      IOSchedulingPriority = 7;
    };

    services.nix-daemon.serviceConfig.OOMScoreAdjust = 250;

    # default is something like vt220... however we want to get alt least some colors...
    # services."serial-getty@".environment.TERM = "xterm-256color";
  };

  system.activationScripts.update-diff = {
    supportsDryActivation = true;
    text = ''
      if [[ -e /run/current-system ]]; then
        echo "--- diff to current-system"
        ${pkgs.nvd}/bin/nvd --nix-bin-dir=${config.nix.package}/bin diff /run/current-system "$systemConfig"
        echo "---"
      fi
    '';
  };

  # Turn off sudo lecture
  security = {
    sudo.extraConfig = ''
      # rollback results in sudo lectures after each reboot
      Defaults lecture = never
    '';
  };
}
