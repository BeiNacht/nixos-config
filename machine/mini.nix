{
  config,
  pkgs,
  inputs,
  outputs,
  ...
}: let
  shares = import ../configs/samba-shares.nix;
  sshKeys = import ../configs/ssh-keys.nix;
in {
  imports = [
    ../configs/backup-disks.nix
    ../configs/filesystem.nix
    ../configs/lan-server.nix
    # ../configs/borg.nix
    ../configs/common-linux.nix
    ../configs/docker.nix
    ../configs/samba.nix
    ../configs/user.nix
  ];

  users.users.alex.openssh.authorizedKeys.keys = sshKeys.borg;

  sops = {
    defaultSopsFile = ../secrets/secrets-mini.yaml;
  };

  fileSystems = {
    "/boot" = {
      device = pkgs.lib.mkForce "/dev/disk/by-uuid/7222-8C3F";
    };

    "/home/alex/homeserver/storage" = {
      device = "/dev/disk/by-uuid/8525a64b-4765-468f-8ca9-08544b42fbc7";
      fsType = "ext4";
      options = ["nofail" "x-systemd.automount"];
    };

    # "/home/alex/homeserver/share" = {
    #   device = "/dev/disk/by-uuid/9a85d05a-2d26-47e9-803a-f10740d9eafa";
    #   fsType = "btrfs";
    #   options = [
    #     "autodefrag"
    #     "compress=zstd"
    #     "nodiratime"
    #     "noatime"
    #     "noauto" # Don't mount at boot
    #     "x-systemd.automount" # Enable systemd automounting
    #     "x-systemd.idle-timeout=10min" # Optional: auto-unmount/lock after 10 mins of silence
    #     "x-systemd.device-timeout=5s" # Don't freeze the system if the USB isn't plugged in
    #     "nofail" # Boot proceeds normally if USB is missing
    #   ];
    # };
  };

  environment.etc.crypttab.text = ''
    storage UUID=fbaa39cb-ff4b-43d0-9ff2-1e9b189a07f1 /persist/hdd.key
  '';

  swapDevices = [{device = "/dev/mapper/lvm-swap";}];

  boot = {
    kernelModules = ["kvm-intel"];
    initrd = {
      availableKernelModules = ["ahci" "xhci_pci" "usbhid" "usb_storage" "sd_mod" "sr_mod" "r8169"];
      kernelModules = ["dm-snapshot"];
      luks.devices = {
        root = {
          device = "/dev/disk/by-uuid/9287df9c-ec3c-4cd8-af3a-d253f9418f7b";
        };
      };
    };
    kernelPackages = pkgs.linuxPackages_latest;
    # JMicron JMS567 4-bay backup enclosure: with USB3 LPM (U1/U2) enabled it
    # resets every ~45s behind the onboard ASMedia hub until the port wedges.
    # "k" = USB_QUIRK_NO_LPM.
    kernelParams = ["usbcore.quirks=152d:0567:k"];
    # extraModulePackages = with pkgs.linuxPackages_latest; [rtl88x2bu];
  };

  networking = {
    hostName = "mini";
    interfaces = {
      enp3s0.useDHCP = true;
    };
  };

  environment = {
    systemPackages = with pkgs; [
      nyx
    ];
    persistence."/persist" = {
      directories = [
        "/var/lib/samba"
      ];
    };
  };

  hardware = {
    enableAllFirmware = true;
    cpu.intel.updateMicrocode = true;
  };

  services = {
    samba = {
      settings = {
        storage = shares.share "/home/alex/homeserver/storage";
        share = shares.share "/home/alex/homeserver/share";
        homeassistant = shares.share "/home/alex/homeserver/storage/homeassistant";
        timemachine = shares.timeMachine "/home/alex/homeserver/storage/timemachine";
      };
    };
  };

  # systemd = {
  #   mounts = [
  #     {
  #       requires = ["mnt-disk1.mount" "mnt-disk2.mount" "mnt-disk3.mount"];
  #       after = ["mnt-disk1.mount" "mnt-disk2.mount" "mnt-disk3.mount"];
  #       what = "/mnt/disk1:/mnt/disk2:/mnt/disk3";
  #       where = "/mnt/storage";
  #       type = "fuse.mergerfs";
  #       options = "defaults,allow_other,use_ino,fsname=mergerfs,minfreespace=50G,func.getattr=newest,noforget";
  #       wantedBy = ["multi-user.target"];
  #     }
  #   ];
  # };

  system.stateVersion = "24.05";
}
