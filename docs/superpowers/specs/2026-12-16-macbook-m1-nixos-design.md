# NixOS on the MacBook Pro 16" M1 Pro — short design

## Intent

Replace Fedora Asahi Remix on the MacBook Pro (M1 Pro, MacBookPro18,1, 512 GB SSD) with NixOS
built from this flake. The Mac then becomes one more regular host like `framework`: same
shared modules, sops secrets, impermanence/root rollback, home-manager profile, updated with
`nh os switch`. macOS stays (Asahi boots through it) and keeps using the existing
`MacbookProM1` darwin config.

## Goals / non-goals / anti-goals

- Goal: new host `macbook-m1` (`aarch64-linux`) in `flake.nix`, Plasma desktop, LUKS-encrypted.
- Goal: SSD split evenly — ~250 GB macOS, rest NixOS. Fedora is wiped completely (nothing to keep).
- Goal: a step-by-step install guide in `docs/`.
- Non-goal: Steam / Guild Wars via muvm+FEX (the reason Fedora was installed; see
  `2026-11-16-gw1-asahi-test-design.md`). Can be added later as its own project.
- Anti-goal: changes to shared modules that alter behaviour on other hosts.

## Approaches

- **A) Wipe Fedora in macOS, re-run the Asahi installer "UEFI environment only", install NixOS
  from the nixos-apple-silicon USB image (chosen).** Clean stub/ESP owned by NixOS; the
  documented nixos-apple-silicon path.
- B) Reuse Fedora's stub + ESP and only wipe its root from the ISO. Saves one step, but leaves
  Fedora's GRUB/U-Boot bits in an ESP NixOS then manages — messier, undocumented.
- C) Install alongside Fedora. Ruled out: user wants Fedora gone.

## Decisions

- New flake input `nixos-apple-silicon` (`github:nix-community/nixos-apple-silicon`), its
  `apple-silicon-support` module added to the host's `hostModules`.
- `machine/macbook-m1.nix` imports: `common-linux`, `user`, `user-gui`, `hardware`, `filesystem`,
  `plasma-desktop`, `browser`, `develop`, `docker`, `borg`. Not `games.nix` (x86-only),
  not `chaotic` (CachyOS kernel), no custom `kernelPackages` (Asahi kernel comes from the module).
- Bootloader: override `common-linux`'s GRUB in the host file with `lib.mkForce` —
  systemd-boot, `efi.canTouchEfiVariables = false` (U-Boot can't write EFI vars).
- Disk: same layout as `filesystem.nix` (LUKS → LVM `lvm-root`/`lvm-swap` → btrfs subvolumes
  `root`, `root-blank`, `home`, `nix`, `persist`, `log`), so root rollback works unchanged.
  `/boot` is overridden to the Asahi-created ESP by UUID instead of label `BOOT`.
- Asahi peripheral firmware: taken from the ESP's `asahi/` dir at install time and copied into
  the repo-independent location nixos-apple-silicon expects (per its docs); not committed.
- GPU: Asahi Mesa driver via the module's option (whatever its current name is).
- Secrets: new age key in `.sops.yaml`, `secrets-macbook-m1.yaml` with `borg-key`; also
  `macbook-m1` added to the shared `secrets.yaml` rule.

## Left to the builder (my calls)

- Hostname `macbook-m1`. Swap LV 16 GB (no hibernation on Asahi anyway).
- Borg repo path following framework's pattern (`.../homeserver/storage/samba/macbook-m1/borg`).
- Disk UUIDs / LUKS UUID are placeholders until install; the guide says where to fill them in.
- Anything in shared modules that fails to evaluate on aarch64 (e.g. `alsa.support32Bit`) gets
  guarded so other hosts are unaffected.
- Verification: `nix build .#nixosConfigurations.macbook-m1.config.system.build.toplevel` evaluates
  (full build needs an aarch64 builder; eval/dry-run is enough from the desktop).
