# nixos-config

Personal Nix flake for all my machines: NixOS hosts plus nix-darwin Macs. Every
host shares one set of modules and one home-manager profile. There is no CI or
build server: each host rebuilds itself from this repo.

## Hosts

| Host | Arch | Role | Machine file |
|---|---|---|---|
| `desktop` | x86_64 | AMD workstation and gaming PC: hot-swap LUKS drives, SnapRAID backup set, ollama (ROCm) | `machine/desktop.nix` |
| `framework` | x86_64 | Framework 12th-gen laptop: throttled, fw-fanctrl, hibernate | `machine/framework.nix` |
| `thinkpad` | x86_64 | X1 Extreme laptop: NVIDIA PRIME offload, thinkfan, Sunshine | `machine/thinkpad.nix` |
| `mini` | x86_64 | LAN server: Samba/Time Machine, borg target for all hosts, SnapRAID backup set | `machine/mini.nix` |
| `homeserver` | x86_64 | LAN server: Frigate (Coral TPU), Samba, VirtualBox | `machine/homeserver.nix` |
| `vps-arm` | aarch64 | Public VPS: nginx + self-hosted services, AdGuard DNS, WireGuard, fail2ban | `machine/vps-arm.nix` |
| `nixos-vm` | aarch64 | Test VM | `machine/nixos-vm/` |
| `nixos-vm-fusion` | aarch64 | VMware Fusion VM | `machine/nixos-vm-fusion.nix` |
| `nixos-virtualbox` | x86_64 | VirtualBox VM | `machine/nixos-virtualbox/` |
| `MacBook`, `MacbookProM1` | aarch64-darwin | nix-darwin, both use the same file | `machine/macbook.nix` |

Devices that aren't managed by Nix are documented under `devices/`:
`devices/glinet-x3000/` is the GL.iNet router (DoH DNS setup, package list and
`sysupgrade` backup encrypted by sops for the `alex` key only).

## Layout

```
flake.nix            inputs + host list; mkNixosHost adds sops-nix, impermanence, home-manager
machine/<host>.nix   per-host entry point: hostname, boot/LUKS, disks, secrets, imports
configs/             shared modules, imported selectively by machine files
configs/services/    one module per self-hosted service (mostly imported by vps-arm)
configs/home.nix     the single home-manager profile for every host (zsh/p10k, tmux, git, ssh)
home/                dotfiles; home/bin/* scripts linked into ~/.local/bin
secrets/             sops-encrypted YAML: secrets.yaml (shared) + secrets-<host>.yaml
overlays/, pkgs/     custom packages (pkgs.psensor) and overlays (`modifications` is on for
                     every host importing user-gui.nix, the rest are opt-in per host)
scripts/             maintenance helpers (see below)
backup/              retired modules, not imported
```

### Shared modules worth knowing

| Module | What it does |
|---|---|
| `common.nix` / `common-linux.nix` | base packages, known hosts / Linux base: GRUB, sops, nix settings, SSH, dnscrypt, persistence, root rollback |
| `user.nix`, `user-gui.nix` | user `alex` (password from sops, keys from `ssh-keys.nix`) / desktop apps |
| `ssh-keys.nix` | the only place SSH public keys live (`personal`, `borg`, `initrd`) |
| `filesystem.nix` | btrfs-on-LVM subvolume layout (`root`, `home`, `nix`, `persist`, `log`) |
| `lan-server.nix` | mini + homeserver: initrd SSH, Tailscale routing, firewall off |
| `initrd-ssh.nix` | SSH in the initrd to unlock LUKS remotely (port 22) |
| `borg.nix` | daily borg job; key `borg-key` from `secrets-<hostname>.yaml`, the host sets `repo` |
| `samba.nix` + `samba-shares.nix` | Samba server + presets: `shares.share "<path>"`, `shares.timeMachine "<path>"` |
| `nginx-vhosts.nix` | `vhosts.proxy "http://127.0.0.1:<port>/"`: HTTPS + ACME + websocket reverse proxy |
| `backup-disks.nix` | hot-swap SnapRAID backup set: LUKS2 `disk1`-`3` + `parity`, mergerfs pool at `~/shared/backup` (desktop, framework, thinkpad, mini) |
| `sunshine.nix` | Sunshine game streaming (KMS capture, patched against duplicate client records) |
| `plasma*.nix`, `games.nix`, `develop.nix`, `docker.nix`, … | feature modules, imported as needed |

Hosts with impermanence wipe the root filesystem on boot: `common-linux.nix`
runs a `restore-root` initrd service that rolls the btrfs `root` subvolume back
to `root-blank` (only if `/` is `subvol=root` and that snapshot exists). Only
paths listed in `environment.persistence."/persist"` survive.

## Everyday commands

```sh
sudo nixos-rebuild switch --flake .               # apply on the current host
sudo nixos-rebuild switch --flake .#<host>        # pick a host explicitly
darwin-rebuild switch --flake .#MacBook           # macOS
nix build .#nixosConfigurations.<host>.config.system.build.toplevel --no-link   # check that it builds

nix flake update                                  # bump all inputs
alejandra .                                       # format (Claude Code does this automatically on edit)
scripts/commit.sh                                 # commit as <hostname>-<date>-<time>

sops secrets/secrets-<host>.yaml                  # edit secrets
sudo nix-collect-garbage -d                       # GC (nh also cleans automatically, keeps 14 days)
sudo nix-env -p /nix/var/nix/profiles/system --list-generations
```

## How to …

- **Add a host:** create `machine/<host>.nix`, then add `mkNixosHost { system; hostModules = [<hardware profiles> ./machine/<host>.nix]; }` to `flake.nix`. For secrets, get the host's age key (`scripts/hostkey-to-agepub.sh`), add it to `.sops.yaml` and create `secrets/secrets-<host>.yaml`.
- **Add a self-hosted service:** add `configs/services/<name>.nix` (persistence dirs, `vhosts.proxy` for nginx) and import it from `machine/vps-arm.nix`.
- **Add a Samba share:** `services.samba.settings.<name> = shares.share "/path";` on a host that imports `samba.nix`.
- **Use the backup set on another host:** import `configs/backup-disks.nix` and copy `/persist/backup-hdd.key` over. SnapRAID state lives on the data disks, so `sudo systemctl start snapraid-sync` works wherever they're plugged in. Sync and scrub only run manually, there are no timers.
- **Rotate an SSH key:** edit `configs/ssh-keys.nix` and rebuild the affected hosts.

## Scripts

| Script | Purpose |
|---|---|
| `scripts/commit.sh` | `git commit` with a `<hostname>-<date>-<time>` message |
| `scripts/trim-generations.sh <gens> <days> <profile>` | delete old generations (interactive) |
| `scripts/hostkey-to-agepub.sh` | print this host's SSH host key as an age public key, for `.sops.yaml` |
| `scripts/format-backup-disks.sh <disk1\|disk2\|disk3\|parity>...` | **wipes** backup-set disks and sets them up fresh (LUKS2 + btrfs, ext4 for parity) |
| `scripts/set-permissions.sh USER GROUP [PATH]` | recursive chown, dirs 755 / files 644 |
| `scripts/btrfs-list` | tree view of btrfs subvolumes and snapshots |
| `scripts/fs-diff.sh` | list files changed on the root subvolume since `root-blank` |
| `scripts/defrag.sh` | defragment heavily fragmented files (>1000 extents) in `~/shared/storage` |
| `scripts/postgres-password` | generate a SCRAM-SHA-256 hash for a Postgres password |
| `scripts/brew-packages-manual-upgrade.sh` | list Homebrew casks that `brew upgrade` skips |
| `storage-hotswap` | hosts with `backup-disks.nix`: `status` / `rescan` / `mount` / `eject` the hot-swap LUKS drives |
| `power-draw [-w]` | desktop: current CPU + GPU power draw |
| `backup-to-stick` | rsync Workspace / Sync / Kamera to the USB stick |
| `git-redate`, `trim-check` | rewrite commit dates / check that SSD TRIM works |
| `disk-health [-a] [dev...]` | readable SMART summary (HDD/SSD/NVMe) for all or given disks |
| `pause-auto-sleep [app reason]` | toggle a KDE sleep/screen-lock inhibitor |
| `protonhax`, `steam-prefix-check` | run tools inside a running Proton game / find case-colliding paths in Proton prefixes |
| `mmsk` | Mars Gaming MMSK mouse configurator via Wine |

## Temporary workarounds

Workarounds to remove once upstream catches up (or the incident is over).
Every entry has a matching `TEMPORARY` comment at the code location. When you
add or remove a workaround, update this table too.

| Added | Where | What / why | Remove when |
|---|---|---|---|
| 2026-10 | `flake.nix` (`nixpkgs-master` input), `configs/services/nextcloud.nix` (`phpPackage`) | Nextcloud runs `php84` from nixpkgs master (8.4.27, PHP2Shell fix CVE-2026-109618/109619) | nixos-unstable has `php84` >= 8.4.27; then drop the input and `phpPackage` |
| 2026-10-22 | `machine/vps-arm.nix` (`homeassistant.szczepan.ski` vhost) | Vhost commented out during the PHP2Shell incident response | Home Assistant is ready to be exposed publicly again |
| 2026-10-26 | `overlays/default.nix` (`handbrake`) | HandBrake pinned to ffmpeg 8.1.2, because its patch A15 (pgssubdec) doesn't apply to 8.1.3 | nixpkgs' handbrake builds against the current `ffmpeg_8-full` |
| 2026-10-11 | `configs/sunshine.nix` + `configs/sunshine-dedupe-repaired-clients.patch` | Stops a re-paired Moonlight client from being locked out (HTTP 401) | Fixed in upstream Sunshine |
| 2027-01-02 | `machine/macbook.nix` (`gitstatus` overlay) | `romkatv_libgit2` (gitstatus → powerlevel10k) fails with current clang: `-Wincompatible-pointer-types` is an error in `src/config_file.c`. Downgraded to a warning | `nix build .#darwinConfigurations.MacBook.pkgs.gitstatus` succeeds without the overlay |
| 2027-01-02 | `machine/macbook.nix` (`geos` overlay) | geos 3.14.1 `unit-geom-Envelope` test fails on darwin (breaks harlequin via shapely/psycopg). Tests disabled | geos builds with `doCheck` on darwin again |
| 2027-01-01 | `configs/services/grafana.nix` (`provision.datasources.settings.deleteDatasources`) | One-time cleanup: deletes the old "Prometheus" datasource (random uid) so provisioning recreates it with `uid = "prometheus"` | After one successful Grafana start on vps-arm with the fixed uid |
