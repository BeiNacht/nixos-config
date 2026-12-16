# MacBook M1 Pro NixOS Host Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add an `aarch64-linux` host `macbook-m1` to the flake and an install guide that replaces Fedora Asahi on the MacBook Pro 16" M1 Pro with it.

**Architecture:** New flake input `nixos-apple-silicon` supplies kernel/firmware/boot glue; `machine/macbook-m1.nix` composes existing shared modules like `framework.nix` does, overriding only the bootloader. The disk is labelled at install time (`sgdisk -c`, `fatlabel`) so the committed config needs no UUIDs.

**Tech Stack:** Nix flakes, NixOS (nixpkgs-unstable, release 27.05), nixos-apple-silicon, sops-nix, impermanence.

**Spec:** `docs/superpowers/specs/2026-12-16-macbook-m1-nixos-design.md`

## Global Constraints

- Hostname / flake attr: `macbook-m1`; `system = "aarch64-linux"`; `system.stateVersion = "27.05"`.
- Flake input: `nixos-apple-silicon.url = "github:nix-community/nixos-apple-silicon"`, `inputs.nixpkgs.follows = "nixpkgs-unstable"`; module `nixos-apple-silicon.nixosModules.apple-silicon-support`.
- Do NOT import `configs/games.nix`, `chaotic`, or set `boot.kernelPackages`.
- Bootloader: `boot.loader.grub.enable = lib.mkForce false; boot.loader.systemd-boot.enable = true;` (the module already forces `efi.canTouchEfiVariables = false`).
- `hardware.asahi.enable = true;` leave `peripheralFirmwareDirectory` at its default `null` (firmware is read from the ESP at boot — this replaces the spec's "copy firmware" line; nothing goes in the repo).
- Disk: SSD split evenly — macOS resized to 250 GB, NixOS gets the free space. Layout identical to `configs/filesystem.nix`: GPT partition named `nixos-luks` → LUKS `root` → LVM VG `lvm` with LVs `swap` (16G) and `root` (rest) → btrfs subvols `root`, `root-blank`, `home`, `nix`, `persist`, `log`. ESP relabelled `BOOT`.
- Other hosts' derivations must not change (anti-goal).
- The working tree has the user's uncommitted `configs/games.nix` and `flake.lock` changes: commit by explicit path only, and **ask the user before committing `flake.lock`** (it would include their pending lock updates).

## Review Focus

1. Shared-module change leaking to other hosts → `framework`/`desktop` toplevel drvPaths are identical before and after (Task 1 Step 1/5).
2. GRUB from `common-linux.nix` still enabled alongside systemd-boot → eval asserts `grub.enable == false` and `systemd-boot.enable == true` (Task 1).
3. sops can't decrypt `hashedPassword` on first boot (host key missing from `secrets.yaml`) → user can't log in; guide makes `updatekeys` a step *before* `nixos-install` with a check (Task 2).
4. ESP not labelled `BOOT` / LUKS partition not named `nixos-luks` → boot drops to emergency shell; guide verifies with `ls /dev/disk/by-label/BOOT /dev/disk/by-partlabel/nixos-luks` before install (Task 2).
5. Wrong partition wiped (iBoot/Recovery containers) → Mac unbootable; guide prints `sgdisk -p` and only ever touches the newly created partition number (Task 2).

---

### Task 1: Flake input, host entry and machine file

**Files:**
- Modify: `flake.nix` (inputs; `outputs` args; `nixosConfigurations.macbook-m1`)
- Create: `machine/macbook-m1.nix`
- Modify: `.sops.yaml` (rule `secrets-macbook-m1.yaml$` with `*alex` only for now)
- Create: `secrets/secrets-macbook-m1.yaml` (key `borg-key`, random 64-char value, encrypted with `sops -e -i`)

**Interfaces:**
- Produces: `nixosConfigurations.macbook-m1`; LUKS device `/dev/disk/by-partlabel/nixos-luks`; ESP label `BOOT`; secrets file path used by Task 2.

- [ ] **Step 1: Record baseline drvPaths of other hosts**

Run: `for h in framework desktop vps-arm; do nix eval --raw .#nixosConfigurations.$h.config.system.build.toplevel.drvPath; echo; done > /tmp/claude-1000/s/757034477277/scratchpad/before.txt`
Expected: three `/nix/store/...drv` lines.

- [ ] **Step 2: Check the new host fails to evaluate**

Run: `nix eval .#nixosConfigurations.macbook-m1.config.networking.hostName`
Expected: error, attribute `macbook-m1` missing.

- [ ] **Step 3: Implement**

- `flake.nix`: add the input (Global Constraints), destructure `nixos-apple-silicon` in `outputs`, add `macbook-m1 = mkNixosHost { system = "aarch64-linux"; hostModules = [nixos-apple-silicon.nixosModules.apple-silicon-support ./machine/macbook-m1.nix]; };`. Run `nix flake lock` (adds only the new input; do not `nix flake update`).
- `machine/macbook-m1.nix`: imports `common-linux`, `user`, `user-gui`, `hardware`, `filesystem`, `plasma-desktop`, `browser`, `develop`, `docker`, `borg`. Sets: `networking.hostName`, `nixpkgs.hostPlatform = "aarch64-linux"`, the bootloader lines and `hardware.asahi.enable` from Global Constraints, `boot.initrd.luks.devices.root = { device = "/dev/disk/by-partlabel/nixos-luks"; allowDiscards = true; }`, `networking.networkmanager.wifi.backend = "iwd"`, `hardware.graphics.enable = true`, `services.borgbackup.jobs.all.repo = "ssh://alex@mini.meteor-altered.ts.net/./homeserver/storage/samba/macbook-m1/borg"`, `system.stateVersion = "27.05"`.
- `.sops.yaml` + secrets file as listed under Files.

- [ ] **Step 4: Verify the host evaluates with the right bootloader**

Run: `nix eval --json .#nixosConfigurations.macbook-m1.config.boot.loader --apply 'l: [l.grub.enable l.systemd-boot.enable l.efi.canTouchEfiVariables]'`
Expected: `[false,true,false]`
Run: `nix eval --raw .#nixosConfigurations.macbook-m1.config.system.build.toplevel.drvPath`
Expected: a `.drv` path, no errors (full build needs aarch64; eval is the check).

- [ ] **Step 5: Verify other hosts unchanged**

Run Step 1's loop into `after.txt`, then `diff before.txt after.txt`
Expected: no output.

- [ ] **Step 6: Format and commit**

`alejandra flake.nix machine/macbook-m1.nix`, then commit by path: `flake.nix machine/macbook-m1.nix .sops.yaml secrets/secrets-macbook-m1.yaml`. Ask the user about including `flake.lock`.

### Task 2: Install guide

**Files:**
- Create: `docs/macbook-m1-install.md`

**Interfaces:**
- Consumes: Task 1's partlabel `nixos-luks`, ESP label `BOOT`, LV names, subvol names, `.sops.yaml` rule, flake attr `.#macbook-m1`.

- [ ] **Step 1: Write the guide with these sections, commands verbatim:**

1. *Prep (macOS):* back up anything wanted; push this repo (incl. Task 1) to its remote.
2. *Remove Fedora (macOS):* `diskutil list`; delete Fedora's partitions (its APFS stub container via `diskutil apfs deleteContainer <disk>`, then its EFI + root/boot partitions via `diskutil eraseVolume free free <part>`); leave free space.
3. *Asahi installer (macOS Terminal):* `curl https://alx.sh | sh`, no expert mode; `r` → resize macOS to 250 GB; then `f` → "UEFI environment only", name "NixOS"; finish the recovery steps it prints (custom boot object, permissive security). Ends in U-Boot.
4. *Installer USB:* latest ISO from github.com/nix-community/nixos-apple-silicon/releases, `dd if=… of=/dev/sdX bs=4M status=progress` (whole device). Boot: interrupt U-Boot, `bootmenu -e` → `USB 0` (`usb reset` if missing).
5. *Network:* `iwctl` → `station wlan0 connect <SSID>`; `systemctl restart systemd-timesyncd`.
6. *Partition:* `sgdisk /dev/nvme0n1 -p` (note: never touch FFFF/AF0A partitions); `sgdisk /dev/nvme0n1 -n 0:0:0 -t 0:8309 -c 0:nixos-luks`; `sgdisk -p` again to read the new number `N`. ESP: `fatlabel /dev/disk/by-partuuid/$(cat /proc/device-tree/chosen/asahi,efi-system-partition) BOOT`.
7. *Encrypt + LVM + btrfs:* `cryptsetup luksFormat /dev/disk/by-partlabel/nixos-luks`; `cryptsetup open … root`; `pvcreate /dev/mapper/root; vgcreate lvm /dev/mapper/root; lvcreate -L 16G -n swap lvm; lvcreate -l 100%FREE -n root lvm`; `mkswap /dev/lvm/swap`; `mkfs.btrfs /dev/lvm/root`; create subvols `root home nix persist log`, then `btrfs subvolume snapshot -r /mnt/root /mnt/root-blank` while `root` is empty.
8. *Mount:* each subvol with the `filesystem.nix` options under `/mnt`, ESP at `/mnt/boot`; check `ls /dev/disk/by-label/BOOT /dev/disk/by-partlabel/nixos-luks`.
9. *Host key + secrets:* `mkdir -p /mnt/persist/etc/ssh && ssh-keygen -t ed25519 -N "" -f /mnt/persist/etc/ssh/ssh_host_ed25519_key`; `nix-shell -p ssh-to-age --run 'ssh-to-age < /mnt/persist/etc/ssh/ssh_host_ed25519_key.pub'`. On the desktop: add `&macbook-m1` to `.sops.yaml` (hosts list, `secrets.yaml` rule, `secrets-macbook-m1.yaml` rule), `sops updatekeys secrets/secrets.yaml secrets/secrets-macbook-m1.yaml`, commit, push. **Check:** `grep -c <age-key> secrets/secrets.yaml` ≥ 1 before continuing.
10. *Install:* clone repo to `/mnt/home/alex/nixos-config`; `nixos-install --flake /mnt/home/alex/nixos-config#macbook-m1 --no-root-passwd` (kernel builds locally, expect a long build); `reboot`.
11. *After first boot:* hold power for boot picker if needed; `chown -R alex /home/alex/nixos-config`; `nh os switch` works; optional `sudo borg init` for the new repo using `borg-key`; refresh firmware via the Asahi installer's "Rebuild vendor firmware package" if Wi-Fi/sensors are missing.

- [ ] **Step 2: Cross-check every name in the guide against `configs/filesystem.nix` and `machine/macbook-m1.nix`**

Run: `grep -o 'subvol=[a-z]*\|/dev/mapper/[a-z-]*\|by-label/[A-Z]*\|by-partlabel/[a-z-]*' configs/filesystem.nix machine/macbook-m1.nix | sort -u` and confirm each appears in the guide.
Expected: every name present in the guide.

- [ ] **Step 3: Commit** `docs/macbook-m1-install.md` by path.
