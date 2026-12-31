#!/usr/bin/env bash
# Deploy the raspberrypi host (Pi Zero 2 W) with nh.
#
# The Pi is too small to evaluate or build its own system, so this copies the
# current working tree (uncommitted changes included) to vps-arm, builds there
# and deploys from there. With --use-substitutes the Pi downloads everything
# that is in a binary cache itself (cache.nixos.org, nixos-raspberrypi
# cachix); vps-arm only pushes what it built.
#
# Usage: scripts/deploy-raspberrypi.sh [switch|boot|test|build] [nh options...]
#   switch (default)  build, activate now and make it the boot default
#   boot              build and make it the boot default for the next reboot
#   test              build and activate now, without changing the boot default
#   build             only build on vps-arm (no Pi access, no sudo)
# You are asked for alex's sudo password on the Pi (except for `build`).
set -euo pipefail

BUILD_HOST=${BUILD_HOST:-vps-arm.meteor-altered.ts.net}
TARGET_HOST=${TARGET_HOST:-alex@raspberrypi.meteor-altered.ts.net}
REMOTE_DIR=${REMOTE_DIR:-/tmp/raspberrypi-deploy}
RPI_CACHE=https://nixos-raspberrypi.cachix.org

action=${1:-switch}
[ $# -gt 0 ] && shift
case "$action" in
  switch | boot | test | build) ;;
  *)
    sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
    ;;
esac

repo=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)

# A plain directory copy (no .git) is evaluated as a path: flake, so it
# doesn't depend on what is staged in the git index.
echo "==> copying working tree to $BUILD_HOST:$REMOTE_DIR"
rsync -a --delete --exclude .git --exclude .codegraph --exclude result \
  "$repo/" "$BUILD_HOST:$REMOTE_DIR/"

cmd=(nh os "$action" "path:$REMOTE_DIR" --hostname raspberrypi)
if [ "$action" != build ]; then
  cmd+=(--target-host "$TARGET_HOST" --use-substitutes)
fi
cmd+=("$@" -- --extra-substituters "$RPI_CACHE")

echo "==> on $BUILD_HOST: ${cmd[*]}"
# -A: vps-arm logs in to the Pi with your forwarded SSH agent.
# -t: lets nh prompt for the sudo password on the Pi.
ssh -t -A "$BUILD_HOST" "$(printf '%q ' "${cmd[@]}")"
