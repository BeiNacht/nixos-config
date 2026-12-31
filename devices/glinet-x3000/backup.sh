#!/usr/bin/env bash
# Back up the GL.iNet router into this directory:
#
#   devices/glinet-x3000/backup.sh [root@192.168.8.1]
#
# - secret/sysupgrade-backup.tar.gz.sops: `sysupgrade -b` archive (same as the
#   web UI backup), encrypted with sops for the alex age key only (see the
#   devices/ rule in .sops.yaml). Only re-encrypted when a file in it changed,
#   so an unchanged backup stays out of git diff.
# - packages.txt: every installed package with version.
# - packages-user.txt: packages not in the firmware image (/rom), i.e. what
#   needs reinstalling after a firmware upgrade or reset.
set -euo pipefail

router=${1:-root@192.168.8.1}
here=$(cd "$(dirname "$0")" && pwd)
repo=$(git -C "$here" rev-parse --show-toplevel)
rel=${here#"$repo"/}
dest=$rel/secret/sysupgrade-backup.tar.gz.sops

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
chmod 700 "$tmp"

ssh "$router" 'sysupgrade -b - 2>/dev/null' >"$tmp/new.tar.gz"
tar -tzf "$tmp/new.tar.gz" >/dev/null # fail on a truncated or empty archive

ssh "$router" 'opkg list-installed' >"$here/packages.txt"
ssh "$router" 'pkgs() { sed -n "s/^Package: //p" "$1" | sort; }
  pkgs /rom/usr/lib/opkg/status >/tmp/rom.pkgs
  pkgs /usr/lib/opkg/status | grep -vxF -f /tmp/rom.pkgs; rm /tmp/rom.pkgs' \
  >"$here/packages-user.txt"

cd "$repo" # sops matches .sops.yaml path_regex against the path from here
mkdir -p "$rel/secret"

# The archive itself differs on every run (timestamps), so compare contents.
if [[ -f $dest ]]; then
  mkdir "$tmp/old" "$tmp/new"
  sops decrypt --input-type binary --output-type binary "$dest" | tar -xzf - -C "$tmp/old"
  tar -xzf "$tmp/new.tar.gz" -C "$tmp/new"
  if diff -rq --no-dereference "$tmp/old" "$tmp/new" >/dev/null; then
    echo "backup unchanged"
    git status --short -- "$rel"
    exit 0
  fi
  diff -rq --no-dereference "$tmp/old" "$tmp/new" | sed "s|$tmp/||g" || true
fi

sops encrypt --input-type binary --output-type binary \
  --filename-override "$dest" "$tmp/new.tar.gz" >"$tmp/enc"
mv "$tmp/enc" "$dest"
echo "encrypted $dest"
git status --short -- "$rel"
