{
  config,
  pkgs,
  inputs,
  outputs,
  ...
}: let
  shares = import ../configs/samba-shares.nix;
in {
  imports = [
    ./thinkpad/hardware-configuration.nix
    ../configs/backup-disks.nix
    ../configs/bbs-agent.nix
    # ../../configs/borg.nix
    ../configs/common-linux.nix
    ../configs/develop.nix
    ../configs/docker.nix
    ../configs/filesystem.nix
    ../configs/games.nix
    ../configs/plasma-desktop.nix
    ../configs/plasma-vnc.nix
    ../configs/samba.nix
    ../configs/sunshine.nix
    ../configs/user.nix
  ];

  sops = {
    defaultSopsFile = ../secrets/secrets-thinkpad.yaml;
    # KEY=value env file consumed by networkmanager.ensureProfiles below.
    secrets.wifi-env = {};
  };

  boot = {
    kernelModules = ["kvm-intel"];
    initrd = {
      availableKernelModules = ["xhci_pci" "nvme" "usb_storage" "sd_mod"];
      kernelModules = ["dm-snapshot"];
      luks.devices = {
        root = {
          device = "/dev/disk/by-uuid/7f2eb00d-49d8-416f-a742-5af5ce871483";
        };
      };
    };
    kernelPackages = pkgs.linuxPackages_latest;
    # extraModulePackages = with pkgs.linuxPackages_latest; [rtl88x2bu];

    # Hard freezes under load left nothing in the journal. Turn lockups into
    # a panic + reboot after 10 s so the oops lands in efi-pstore
    # (/sys/fs/pstore, archived to /var/lib/systemd/pstore) instead of the
    # machine hanging silently.
    kernel.sysctl = {
      "kernel.nmi_watchdog" = 1;
      "kernel.softlockup_panic" = 1;
      "kernel.hardlockup_panic" = 1;
      "kernel.hung_task_panic" = 1;
      "kernel.panic_on_oops" = 1;
      "kernel.panic" = 10;
    };
  };

  # USB storage drives taken over from mini, at the same paths so existing
  # clients (Time Machine, Home Assistant, borg repos under storage/samba/)
  # only need the host changed. Not needed for boot; mounted on first access.
  fileSystems = let
    usbOptions = [
      "noatime"
      "noauto"
      "x-systemd.automount"
      "x-systemd.device-timeout=10s"
      "nofail"
    ];
  in {
    # Seagate Expansion+ (NAAGL0TQ), mini's former storage drive.
    "/home/alex/homeserver/storage" = {
      device = "/dev/disk/by-uuid/8525a64b-4765-468f-8ca9-08544b42fbc7";
      fsType = "ext4";
      options = usbOptions;
    };
    # Seagate Expansion HDD (NAC5SQJ6), 5 TB.
    "/home/alex/homeserver/share" = {
      device = "/dev/disk/by-uuid/3d51a527-0b88-423c-804f-9cd98372f6a0";
      fsType = "btrfs";
      options = ["compress=zstd"] ++ usbOptions;
    };
  };

  # powertop --auto-tune disables the NMI watchdog; turn it back on afterwards.
  systemd.services.powertop.postStart = ''
    echo 1 > /proc/sys/kernel/nmi_watchdog
  '';

  # Disable the touchpad: libinput 1.33's tap state machine hits
  # `tp->tap.nfingers_down <= tp->nfingers_down` and aborts kwin_wayland
  # (seen repeatedly when starting a second Guild Wars instance under load).
  # LIBINPUT_IGNORE_DEVICE makes libinput skip it entirely; TrackPoint stays.
  services.udev.extraRules = ''
    ACTION=="add|change", KERNEL=="event*", ATTRS{name}=="Synaptics TM3418-002", ENV{LIBINPUT_IGNORE_DEVICE}="1"
  '';

  networking = {
    hostName = "thinkpad";
    firewall = {enable = false;};

    nftables.enable = true;

    # Wi-Fi is managed by NetworkManager (pulled in by plasma-desktop.nix ->
    # user-gui.nix) rather than wpa_supplicant now, since the two backends
    # can't coexist. This profile reproduces the same auto-connect network.
    networkmanager.ensureProfiles.environmentFiles = [config.sops.secrets.wifi-env.path];
    networkmanager.ensureProfiles.profiles."Skynet-mobil" = {
      connection = {
        id = "Skynet-mobil";
        type = "wifi";
      };
      wifi = {
        mode = "infrastructure";
        ssid = "Skynet-mobil";
      };
      wifi-security = {
        key-mgmt = "wpa-psk";
        psk = "$SKYNET_MOBIL_PSK";
      };
    };
  };

  # Build btop with the driver runpath so it can dlopen libnvidia-ml and
  # show NVIDIA GPU usage.
  nixpkgs.overlays = [
    (final: prev: {btop = prev.btop.override {cudaSupport = true;};})
  ];

  # Let btop read the root-only RAPL energy counters (CPU package watts)
  # without sudo. No cap_perfmon (upstream's `make setcap` adds it for Intel
  # iGPU stats): btop's i915 PMU events hard-locked the machine on kernel
  # 7.3.9 (2026-12-27). i915_pmu_event_add, called from finish_task_switch with
  # the runqueue lock held, queues delayed work -> try_to_wake_up takes the same
  # rq lock -> self-deadlock, typically when starting a game. Without
  # cap_perfmon (perf_event_paranoid=2) btop can't open i915 events.
  security.wrappers.btop = {
    owner = "root";
    group = "root";
    capabilities = "cap_dac_read_search+ep";
    source = "${pkgs.btop}/bin/btop";
  };

  hardware = {
    enableAllFirmware = true;

    cpu.intel.updateMicrocode = true;

    graphics.enable = true;

    # Hybrid Intel UHD 630 / NVIDIA GTX 1050 Ti Mobile graphics. Use PRIME
    # render offload so the Intel iGPU stays the primary display driver
    # (battery life) and individual apps/games run on the NVIDIA GPU on
    # demand via the `nvidia-offload` wrapper (see games launched from
    # Lutris/Steam: set "nvidia-offload" as the command prefix).
    nvidia = {
      modesetting.enable = true;
      open = false; # Pascal (GP107) isn't supported by the open kernel module
      package = config.boot.kernelPackages.nvidiaPackages.legacy_580;
      prime = {
        offload = {
          enable = true;
          enableOffloadCmd = true;
        };
        intelBusId = "PCI:0:2:0";
        nvidiaBusId = "PCI:1:0:0";
      };
    };
  };

  services = {
    xserver.videoDrivers = ["nvidia"];

    # Same shares as mini had (see fileSystems above).
    samba.settings = {
      storage = shares.share "/home/alex/homeserver/storage";
      share = shares.share "/home/alex/homeserver/share";
      homeassistant = shares.share "/home/alex/homeserver/storage/homeassistant";
      timemachine = shares.timeMachine "/home/alex/homeserver/storage/timemachine";
    };

    locate = {
      prunePaths = ["/mnt" "/nix"];
    };

    # Quieter fan curve than the EC's "auto" mode, which spins both fans up
    # to ~4400 RPM already at ~70°C. Letting the CPU sit in the high 70s is
    # fine; the EC takes back over (level auto) above 82°C as a safety net.
    # Sensors default to /proc/acpi/ibm/thermal (max of CPU and GPU).
    thinkfan = {
      enable = true;
      levels = [
        [0 0 55]
        [1 50 70]
        [2 68 87]
        [3 85 89]
        [4 88 95]
        [5 95 97]
        [7 95 101]
        ["level auto" 82 32767]
      ];
    };

    # Package power limits pinned to the stock firmware values (PL1 55 W /
    # PL2 78 W), i.e. uncapped; heat is handled by undervolting instead.
    # throttled re-applies the limits periodically, since the X1 Extreme
    # firmware resets them (e.g. on AC plug/unplug or resume).
    #
    # Undervolt: scripts/undervolt-test.sh (2026-12-27, full-length runs with
    # PL1/PL2 capped at 25/35 W) passed down to -135 mV and failed at -140 mV;
    # -115 mV keeps a 20 mV margin. Not yet re-tested at the 55/78 W limits.
    # The hard lockups of that day were not the undervolt but an i915 PMU
    # deadlock (see the btop wrapper above). Core and cache share a rail, so
    # they must carry the same offset. GPU/UNCORE/ANALOGIO are untested, stay 0.
    throttled = {
      enable = true;
      extraConfig = ''
        [GENERAL]
        Enabled: True
        Sysfs_Power_Path: /sys/class/power_supply/AC*/online
        Autoreload: True

        [BATTERY]
        Update_Rate_s: 30
        PL1_Tdp_W: 55
        PL1_Duration_s: 28
        PL2_Tdp_W: 78
        PL2_Duration_S: 0.002
        Trip_Temp_C: 85
        cTDP: 0
        Disable_BDPROCHOT: False

        [AC]
        Update_Rate_s: 5
        PL1_Tdp_W: 55
        PL1_Duration_s: 28
        PL2_Tdp_W: 78
        PL2_Duration_S: 0.002
        Trip_Temp_C: 90
        cTDP: 0
        Disable_BDPROCHOT: False

        [UNDERVOLT.BATTERY]
        CORE: -115
        GPU: 0
        CACHE: -115
        UNCORE: 0
        ANALOGIO: 0

        [UNDERVOLT.AC]
        CORE: -115
        GPU: 0
        CACHE: -115
        UNCORE: 0
        ANALOGIO: 0
      '';
    };
  };

  # Sunshine captures via KMS; when a fullscreen PRIME-offloaded game gets
  # direct-scanned-out, the captured framebuffer switches to the NVIDIA
  # buffer, Sunshine reinitializes its VAAPI encoder and segfaults tearing
  # the old one down. Keep KWin compositing so the framebuffer never changes.
  environment.sessionVariables.KWIN_DRM_NO_DIRECT_SCANOUT = "1";

  # The UHD 630's iHD HEVC encoder passes Sunshine's startup probe (CQP) but
  # fails the first real frame with the VBR rate control Sunshine uses for a
  # stream ("Failed to end picture encode issue: 24"), and Sunshine aborts.
  # Don't advertise HEVC so Moonlight negotiates H.264, which works.
  services.sunshine.settings.hevc_mode = 1;

  powerManagement = {
    enable = true;
    powertop.enable = true;
    # cpuFreqGovernor = "powersave";
    # Cap the clock at 2.7 GHz (i7-8750H: 2.2 GHz base, 4.1 GHz max turbo)
    # for less heat and fan noise. Turbo still works up to this ceiling.
    # Set at boot by cpufreq.service (cpupower frequency-set -u), in kHz.
    cpufreq.max = 2500000;
  };

  # Tools used by scripts/undervolt-test.sh (MSR access, load, monitoring).
  environment.systemPackages = with pkgs; [msr-tools stress-ng s-tui];

  # Samba's user database (smbpasswd) would otherwise be wiped with / on boot.
  environment.persistence."/persist".directories = ["/var/lib/samba"];

  system.stateVersion = "24.11";
}
