# Root rollback: re-enable safely

Date: 2026-12-10

## Goal

On every boot, `/` (btrfs subvolume `root`) is reset to the empty `root-blank`
snapshot, so only state listed under `environment.persistence."/persist"`
survives.

## Current state (investigated 2026-12-10)

- The `restore-root` initrd service in `configs/common-linux.nix` was re-added
  in `cf33e61` (2026-10-26) with correct systemd-initrd ordering. Systemd
  initrd is now mandatory in nixpkgs; every NixOS host evaluates with the
  service.
- It works: `mini` and `thinkpad` logged a successful rollback on their last
  boot.
- `vps-arm` has not rebooted since the fix (up since 2026-10-19 on a 2026-10-03
  build). Its `/` dates from 2026-05-23, so the first rollback will discard
  ~6.5 months of unpersisted writes.
- Unpersisted on vps-arm: `/var/lib/hermes` (161M, hermes-agent workspace and
  Nous OAuth login), `/var/lib/cool` (Collabora, regenerable),
  `/var/lib/systemd` (timer stamps, coredumps; acceptable to lose). SSH host
  keys, machine-id and all other service data are persisted.
- `configs/boot.nix` holds an older, duplicate `restore-root` and is imported by
  no host.
- desktop, homeserver, framework, nixos-vm-fusion were unreachable and are not
  audited.

## Changes

1. **Persist hermes state.** In `configs/services/hermes-agent.nix` add:

   ```nix
   environment.persistence."/persist".directories = ["/var/lib/hermes"];
   ```

   following the pattern of the other `configs/services/*.nix` modules.
   `/var/lib/cool` and `/var/lib/systemd` stay unpersisted.

2. **Remove dead code.** `git rm configs/boot.nix`; drop its mention from the
   `configs/` list in `CLAUDE.md`.

The `restore-root` service itself is unchanged.

## Test: manual on vps-arm (szczepan.ski)

No VM test. Steps, in order:

1. **Migrate before switching** (otherwise impermanence bind-mounts an empty
   `/persist/var/lib/hermes` over the existing data):

   ```sh
   sudo systemctl stop hermes-agent
   sudo mkdir -p /persist/var/lib
   sudo cp -a /var/lib/hermes /persist/var/lib/
   ```

2. Deploy: `sudo nixos-rebuild switch --flake .#vps-arm`, then confirm
   `findmnt /var/lib/hermes` shows the `/persist` bind mount.
3. Canary: `sudo touch /etc/rollback-canary`.
4. Reboot. Unlock LUKS via initrd SSH; keep the provider console available as
   fallback.
5. Verify:
   - `journalctl -b -u restore-root` contains `restoring blank /root subvolume`
   - `/etc/rollback-canary` does not exist
   - `ls -la /` no longer shows the 2026-05-23 root timestamps
   - hermes is still authenticated (CLI / Telegram gateway responds)
   - web services (nextcloud, gitea, immich, …) are up with their data
   - `systemctl --failed` is empty

## Out of scope

Before the next reboot of desktop, homeserver, framework or nixos-vm-fusion,
run the same audit (directories under `/var/lib` that are neither bind-mounted
from `/persist` nor symlinks into persisted paths) and persist anything that
matters.
