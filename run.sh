#!/usr/bin/env bash
# Builds the app, installs it on the connected iPhone, launches it, and saves a
# screenshot. The phone must be unlocked. Each step gives up after 45 seconds,
# or TIMEOUT seconds if set.
#
#   ./run.sh               Build, install, launch, and take a screenshot.
#   ./run.sh launch        Launch the installed app without building.
#   ./run.sh screenshot    Only take a screenshot.
set -euo pipefail
cd "$(dirname "$0")"

# xtool registers apps with Apple under a prefix for your team, so the installed
# app's ID is the one in xtool.yml with this prefix.
PREFIX="XTL-69A6DE71"
BUNDLE_ID="$PREFIX.$(sed -n 's/^bundleID: *//p' xtool.yml)"
SHOT="${SCREENSHOT:-screenshot.png}"
# Seconds before any step is given up on.
LIMIT="${TIMEOUT:-45}"

t() { timeout "$LIMIT" "$@"; }

# Installing waits for the app to quit, and hangs while it's running, so quit
# it first.
quit_app() {
  local pid
  pid=$(t pymobiledevice3 developer dvt process-id-for-bundle-id "$BUNDLE_ID" 2>/dev/null | tail -1 || true)
  if [[ "$pid" =~ ^[0-9]+$ ]]; then
    t pymobiledevice3 developer dvt kill "$pid" >/dev/null 2>&1 || true
  fi
}

launch() {
  # Apple's developer disk image is needed to launch apps. It stays mounted
  # until the phone restarts.
  t pymobiledevice3 mounter auto-mount >/dev/null 2>&1 || true
  # xtool can't launch apps on iOS 17 and later (xtool issue #44).
  t pymobiledevice3 developer dvt launch --kill-existing "$BUNDLE_ID" 2>&1 | grep -v ' INFO ' || true
}

screenshot() {
  t pymobiledevice3 developer dvt screenshot "$SHOT" 2>&1 | grep -v ' INFO ' || true
  echo "Screenshot: $(realpath "$SHOT")"
}

case "${1:-all}" in
  launch) launch ;;
  screenshot) screenshot ;;
  all)
    t xtool dev build < /dev/null
    quit_app
    t xtool dev run < /dev/null > /dev/null
    echo "Installed $BUNDLE_ID"
    launch
    sleep 2
    screenshot
    ;;
  *) echo "Usage: $0 [launch|screenshot]" >&2; exit 1 ;;
esac
