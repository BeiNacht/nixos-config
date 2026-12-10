# Root Rollback Re-enable Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the existing per-boot btrfs root rollback safe on vps-arm by persisting hermes state, remove the dead duplicate module, then verify with a manual reboot of vps-arm.

**Architecture:** The `restore-root` initrd service in `configs/common-linux.nix` already works and is not changed. We add `/var/lib/hermes` to impermanence in the hermes service module, delete the unused `configs/boot.nix`, and verify by deploying and rebooting vps-arm (szczepan.ski).

**Tech Stack:** NixOS flake, impermanence (`environment.persistence`), btrfs, systemd initrd.

Spec: `docs/superpowers/specs/2026-12-10-root-rollback-design.md`

## Global Constraints

- `restore-root` in `configs/common-linux.nix` stays unchanged.
- Only `/var/lib/hermes` is newly persisted; `/var/lib/cool` and `/var/lib/systemd` stay unpersisted.
- No VM test; verification is the manual vps-arm reboot (Task 3).
- Hermes data must be copied into `/persist` **before** the switch that activates the new persistence entry.
- Build checks use `--no-link` (no `./result` symlink). Format with `alejandra`.
- Commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

---

### Task 1: Persist hermes state + remove dead boot.nix

**Files:**
- Modify: `configs/services/hermes-agent.nix`
- Delete: `configs/boot.nix`
- Modify: `CLAUDE.md:47`

- [ ] **Step 1: Confirm the "failing" state**

Run (on the Mac, eval only):
```sh
nix eval --json '.#nixosConfigurations.vps-arm.config.environment.persistence."/persist".directories' --apply 'ds: builtins.any (d: d.directory == "/var/lib/hermes") ds'
```
Expected: `false`

- [ ] **Step 2: Add persistence to `configs/services/hermes-agent.nix`**

Insert before `services.hermes-agent = {`:
```nix
  environment.persistence."/persist".directories = [
    "/var/lib/hermes"
  ];

```

- [ ] **Step 3: Remove dead module**

```sh
git rm configs/boot.nix
```

- [ ] **Step 4: Update `CLAUDE.md` line 47**

- Remove `` `boot.nix`, `` from the configs list (text `` `filesystem.nix` (btrfs subvolume layout), `boot.nix`, `hardware.nix` `` → `` `filesystem.nix` (btrfs subvolume layout), `hardware.nix` ``).
- Change `` consumed by `user.nix`/`boot.nix` `` → `` consumed by `user.nix`/`initrd-ssh.nix` ``.
- Add after the `lan-server.nix` entry: `` `common-linux.nix` also defines the `restore-root` initrd service that resets btrfs `/` to the `root-blank` snapshot on every boot (hosts with `subvol=root`), ``.

- [ ] **Step 5: Verify**

```sh
alejandra configs/services/hermes-agent.nix
nix eval --json '.#nixosConfigurations.vps-arm.config.environment.persistence."/persist".directories' --apply 'ds: builtins.any (d: d.directory == "/var/lib/hermes") ds'
```
Expected: `true`

```sh
for h in desktop framework homeserver mini thinkpad nixos-vm-fusion vps-arm; do nix eval --raw .#nixosConfigurations.$h.config.system.build.toplevel.drvPath >/dev/null && echo "$h ok"; done
```
Expected: `ok` for all seven hosts.

- [ ] **Step 6: Commit**

```sh
git add configs/services/hermes-agent.nix CLAUDE.md
git commit -m "persist /var/lib/hermes, remove unused configs/boot.nix

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 2: Migrate hermes data on vps-arm and deploy (user runs on vps-arm)

Requires Task 1 pushed/pulled to `/home/alex/nixos-config` on vps-arm.

- [ ] **Step 1: Copy existing data into /persist before switching**

```sh
sudo systemctl stop hermes-agent
sudo mkdir -p /persist/var/lib
sudo cp -a /var/lib/hermes /persist/var/lib/
sudo du -sh /var/lib/hermes /persist/var/lib/hermes
```
Expected: both ~161M.

- [ ] **Step 2: Deploy**

```sh
cd ~/nixos-config && git pull
sudo nixos-rebuild switch --flake .#vps-arm
findmnt /var/lib/hermes
systemctl is-active hermes-agent
```
Expected: `findmnt` SOURCE contains `[/persist/var/lib/hermes]`; `active`.

---

### Task 3: Reboot test on vps-arm

- [ ] **Step 1: Canary + reboot**

```sh
sudo touch /etc/rollback-canary
sudo reboot
```
Unlock LUKS via initrd SSH (key `/persist/pre_boot_ssh_key` host key; provider console as fallback).

- [ ] **Step 2: Verify**

```sh
journalctl -b -u restore-root --no-pager | grep "restoring blank /root subvolume"   # expect a match
test -e /etc/rollback-canary && echo FAIL || echo ok                                  # expect ok
ls -la /                                                                              # no "May 23  2026" entries for /, /opt, /srv, /usr, /var
findmnt /var/lib/hermes                                                              # /persist bind mount
systemctl --failed                                                                   # 0 units
```
Manually: hermes still authenticated (`hermes` CLI / Telegram gateway reply), nextcloud, gitea, immich load with their data.

- [ ] **Step 3: Record result** — no commit needed if all pass; on failure, capture `journalctl -b -u restore-root` and `systemctl --failed` output and stop.
