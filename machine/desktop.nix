{
  config,
  lib,
  pkgs,
  inputs,
  outputs,
  ...
}: let
  shares = import ../configs/samba-shares.nix;
  # Hot-swap LUKS drives, by LUKS header UUID: "storage" (USB) and
  # "internal-storage" (SATA). Used for crypttab and the udev unlock rules.
  storageLuksUuid = "fbaa39cb-ff4b-43d0-9ff2-1e9b189a07f1";
  radicle = pkgs.radicle-node;
in {
  imports = [
    ../configs/borg.nix
    ../configs/browser.nix
    ../configs/common-linux.nix
    ../configs/develop.nix
    ../configs/docker.nix
    ../configs/filesystem.nix
    ../configs/games.nix
    ../configs/hardware.nix
    # ../configs/libvirtd.nix
    ../configs/plasma-desktop.nix
    ../configs/printing.nix
    ../configs/samba.nix
    ../configs/sunshine.nix
    ../configs/user-gui.nix
    ../configs/user.nix
  ];

  sops = {
    # Root-only env file for radicle-node; systemd reads it before dropping to alex.
    templates."radicle-node.env".content = "RAD_PASSPHRASE=${config.sops.placeholder.radicle-passphrase}";
    secrets = {
      radicle-passphrase.sopsFile = ../secrets/secrets-desktop.yaml;
      borg-key = {
        sopsFile = ../secrets/secrets-desktop.yaml;
        owner = config.users.users.alex.name;
        group = config.users.users.alex.group;
      };
    };
  };

  # Hot-swappable drives: LUKS "storage" (USB) and "internal-storage" (SATA),
  # plus the ext4 backup set disk1-3 + parity (SnapRAID, data disks pooled by
  # mergerfs, LUKS where listed in encryptedBackupDisks). None is required for boot (nofail). Plugging a LUKS
  # drive in unlocks it via udev, which arms its automount (systemd.automounts
  # below); the first access to the mount point then mounts it. Use `sudo storage-hotswap eject <name>` before pulling one.
  fileSystems = let
    hotswapOptions = [
      "noatime"
      "noauto" # Don't mount at boot; systemd.automounts below mounts on first access
      "x-systemd.device-timeout=10s" # Fail fast if the drive isn't plugged in
      "nofail" # Boot proceeds normally if the drive is missing
    ];
    hotswapBtrfs = mapper: {
      device = "/dev/mapper/${mapper}"; # pulls in systemd-cryptsetup@<mapper>.service
      fsType = "btrfs";
      options = ["autodefrag" "compress=zstd" "nodiratime"] ++ hotswapOptions;
    };
  in {
    # No fstab automount here: an always-armed autofs trigger blocks every
    # access for device-timeout while the drive is unplugged (Steam stalled
    # for minutes on login scanning its library there). The automount is
    # defined below and only exists while /dev/mapper/storage does.
    "/home/alex/shared/storage" = hotswapBtrfs "storage";
    # Internal NVMe (Force MP510) for the Steam library: mounted at boot so
    # it is there before Steam starts, but boot doesn't depend on it.
    "/home/alex/shared/games" = {
      device = "/dev/mapper/games";
      fsType = "btrfs";
      options = ["noatime" "compress=zstd:1" "nofail" "x-systemd.device-timeout=10s"];
    };
  };

  # games: same keyfile as storage; discard passes TRIM through to the SSD.
  environment.etc.crypttab.text = ''
    storage UUID=${storageLuksUuid} /persist/hdd.key nofail,x-systemd.device-timeout=10s
    games /dev/disk/by-id/nvme-Force_MP510_193082060001277028AC-part1 /persist/hdd.key nofail,discard,x-systemd.device-timeout=10s
  '';

  systemd.tmpfiles.rules = ["d /persist/snapraid 0700 alex users -"];

  nix.settings = {
    system-features = [
      "nixos-test"
      "benchmark"
      "big-parallel"
      "kvm"
      "gccarch-znver3"
    ];
    max-jobs = 4;
  };

  boot = {
    tmp.useTmpfs = false;
    kernelPackages = pkgs.linuxPackages_latest;
    kernelParams = ["clearcpuid=514" "ip=dhcp"];
    kernelModules = ["nct6775"];
    kernel.sysctl = {
      "vm.nr_hugepages" = 1280;
    };
    initrd = {
      # availableKernelModules = ["r8169"];
      # systemd.users.root.shell = "/bin/cryptsetup-askpass";
      # network = {
      #   enable = true;
      #   ssh = {
      #     enable = true;
      #     port = 22;
      #     authorizedKeys = [
      #       "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOYEaT0gH9yJM2Al0B+VGXdZB/b2qjZK7n01Weq0TcmQ alex@framework"
      #       "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIN99h5reZdz9+DOyTRh8bPYWO+Dtv7TbkLbMdvi+Beio alex@desktop"
      #       "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIkURF5v9vRyEPhsK80kUgYh1vsS0APL4XyH4F3Fpyic alex@macbook"
      #     ];
      #     hostKeys = ["/persist/pre_boot_ssh_host_rsa_key"];
      #   };
      # };

      luks.devices = {
        root = {
          device = "/dev/disk/by-uuid/ad6eaac3-97e1-46cf-83df-ddcc5004dfc0";
          allowDiscards = true;
        };
      };
    };
  };

  # powertop --auto-tune (enabled in configs/hardware.nix for the laptop) saves
  # only a few watts here, but autosuspends USB input devices (laggy wireless
  # mouse) and runtime-suspends SATA ports (hot-swap bays miss inserted drives).
  powerManagement.powertop.enable = lib.mkForce false;

  systemd = {
    # Armed when the unlocked storage drive appears (udev -> cryptsetup ->
    # dev-mapper-storage.device), torn down when it disappears (eject/unplug).
    # Without the drive, /home/alex/shared/storage is just an empty directory.
    automounts = [
      {
        where = "/home/alex/shared/storage";
        wantedBy = ["dev-mapper-storage.device"];
        bindsTo = ["dev-mapper-storage.device"];
        after = ["dev-mapper-storage.device"];
        automountConfig.TimeoutIdleSec = "10min";
      }
    ];
    services = {
      # Ethernet only by default: switch the WiFi radio off whenever
      # NetworkManager starts. It can still be enabled by hand (Plasma applet
      # or `nmcli radio wifi on`) until the next boot.
      wifi-off = {
        description = "Disable WiFi radio by default";
        after = ["NetworkManager.service"];
        requires = ["NetworkManager.service"];
        wantedBy = ["NetworkManager.service"];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${pkgs.networkmanager}/bin/nmcli radio wifi off";
        };
      };
      monitor = {
        description = "AMDGPU Control Daemon";
        wantedBy = ["multi-user.target"];
        after = ["multi-user.target"];
        serviceConfig = {ExecStart = "${pkgs.lact}/bin/lact daemon";};
      };
    };
  };

  networking = {
    hostName = "desktop";
    # The LAN router drops traffic from rotating IPv6 privacy (temporary)
    # addresses it hasn't learned, so only the stable address works.
    tempAddresses = "disabled";
  };

  programs = {
    coolercontrol.enable = true;
    corectrl = {
      enable = true;
    };
  };

  environment = {
    systemPackages = with pkgs; [
      lact
      amdgpu_top
      # Reads zenpower (CPU) + amdgpu_top (GPU) sensors, both desktop-only.
      (writeShellScriptBin "power-draw" (builtins.readFile ../home/bin/power-draw))
      deskflow
      # screen-mode small|big|both: switch between the small OLED only (DP-1,
      # with Deskflow running), the 32" OLED only (DP-3, Deskflow stopped), or
      # both. No argument toggles between small and big.
      (writeShellApplication {
        name = "screen-mode";
        runtimeInputs = [kdePackages.libkscreen procps util-linux deskflow];
        text = ''
          big=DP-3   # 32" 4K OLED
          small=DP-1 # small 2880x1800 OLED

          start_deskflow() {
            pgrep -x deskflow >/dev/null || setsid -f deskflow >/dev/null 2>&1
          }
          stop_deskflow() {
            pkill -x deskflow || true
            pkill -x deskflow-core || true
          }

          mode=''${1:-}
          if [ -z "$mode" ]; then
            if kscreen-doctor -o | sed 's/\x1b\[[0-9;]*m//g' | grep -A1 "Output: .* $big " | grep -q disabled; then
              mode=big
            else
              mode=small
            fi
          fi

          case "$mode" in
            small)
              kscreen-doctor "output.$small.enable" "output.$small.priority.1" "output.$small.position.0,0" "output.$big.disable"
              start_deskflow
              ;;
            big)
              kscreen-doctor "output.$big.enable" "output.$big.priority.1" "output.$big.position.0,0" "output.$small.disable"
              stop_deskflow
              ;;
            both)
              kscreen-doctor "output.$big.enable" "output.$small.enable" "output.$big.priority.1" "output.$small.priority.2" \
                "output.$big.position.0,0" "output.$small.position.3072,828"
              ;;
            *)
              echo "usage: screen-mode [small|big|both]" >&2
              exit 1
              ;;
          esac
        '';
      })
      # python3
      # python311Packages.tkinter
      gimp
      clinfo
      # mission-center
      stressapptest
      #ryzen-monitor-ng
      jdk

      xmrig
      monero-gui

      radicle # rad CLI, git-remote-rad, radicle-node
    ];
    persistence."/persist" = {
      directories = [
        "/etc/coolercontrol"
        "/var/lib/samba"
        "/var/lib/systemd/rfkill"
        {
          directory = "/var/lib/private";
          mode = "0700";
        }
        # "/var/lib/open-webui"   # if you enable open-webui
      ];
    };
  };

  # nixpkgs marks radicle-node insecure (private repos are not encrypted
  # between nodes); allowed by name so it survives version bumps.
  nixpkgs.config.allowInsecurePredicate = pkg: lib.getName pkg == "radicle-node";

  # Radicle node as alex, using ~/.radicle (create the identity first with
  # `rad auth`). Not started at boot: `sudo systemctl start|stop radicle-node`.
  # The key's passphrase comes from sops (radicle-passphrase) as RAD_PASSPHRASE.
  systemd.services.radicle-node = {
    description = "Radicle node (alex)";
    after = ["network-online.target"];
    wants = ["network-online.target"];
    path = [pkgs.git];
    environment.RAD_HOME = "/home/alex/.radicle";
    serviceConfig = {
      User = "alex";
      Group = config.users.users.alex.group;
      ExecStart = "${radicle}/bin/radicle-node";
      EnvironmentFile = config.sops.templates."radicle-node.env".path;
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  # Build btop with rocm-smi in its runpath so it can dlopen librocm_smi64
  # and show AMD GPU usage.
  nixpkgs.overlays = [
    (final: prev: {btop = prev.btop.override {rocmSupport = true;};})
  ];

  hardware = {
    enableRedistributableFirmware = true;
    cpu.amd = {
      updateMicrocode = true;
      ryzen-smu.enable = true;
    };
    amdgpu = {
      overdrive.enable = true;
      initrd.enable = true;
    };

    keyboard.qmk.enable = true;
    enableAllFirmware = true;
    xone.enable = true;

    graphics = {
      enable = true;
      enable32Bit = true;
      extraPackages = with pkgs; [
        clinfo
        rocmPackages.clr.icd
        rocmPackages.rocminfo
        rocmPackages.rocm-runtime
      ];
    };
  };

  services = {
    # netdata.enable = true;
    # printing.enable = true;
    bpftune.enable = true;

    # Extra copy of the SnapRAID state off the backup disks.
    snapraid.contentFiles = ["/persist/snapraid/snapraid.content"];

    samba.settings.storage = shares.share "/home/alex/shared/storage";

    borgbackup.jobs.all = rec {
      repo = "ssh://alex@mini.meteor-altered.ts.net/./homeserver/storage/samba/desktop/borg";
    };

    udev.extraRules = ''
      SUBSYSTEM=="powercap", ACTION=="add", RUN+="${pkgs.coreutils}/bin/chmod o+r /sys%p/energy_uj"
      # Keep SATA ports awake so hot-inserted drives are detected (see sata-hotplug)
      SUBSYSTEM=="ata_port", ACTION=="add", TEST=="device/power/control", ATTR{device/power/control}="on"
      # Unlock hot-plugged LUKS drives as soon as they appear
      SUBSYSTEM=="block", ACTION=="add", ENV{ID_FS_UUID}=="${storageLuksUuid}", TAG+="systemd", ENV{SYSTEMD_WANTS}+="systemd-cryptsetup@storage.service"'';

    # ollama = {
    #   enable = true;
    #   package = pkgs.ollama-rocm; # ROCm build; use pkgs.ollama-vulkan if ROCm gives you trouble
    #   # rocmOverrideGfx = "12.0.1"; # only if it doesn't detect the GPU (gfx1201)
    #   # host = "0.0.0.0"; openFirewall = true;  # only if other machines should reach it
    # };
    # Optional ChatGPT-style web UI at http://localhost:8080
    # open-webui.enable = true;
  };

  system.stateVersion = "25.11";
}
