#!/usr/bin/env bash
# Drives the iPhone with iOS 27's direct touch and keyboard input, without
# WebDriverAgent. Coordinates are in points from the top left (393 × 852 on an
# iPhone 15 Plus; see `pymobiledevice3 developer core-device get-display-info`).
#
#   tools/hid.sh tap X Y              Tap a point.
#   tools/hid.sh drag X1 Y1 X2 Y2     Drag between points.
#   tools/hid.sh type TEXT            Type text into the focused field.
#   tools/hid.sh key NAME [COUNT]     Press a key, such as return or delete.
#   tools/hid.sh shot FILE            Save a screenshot, scaled to points.
set -euo pipefail
WIDTH="${SCREEN_WIDTH:-393}"
HEIGHT="${SCREEN_HEIGHT:-852}"
HID=(timeout "${TIMEOUT:-45}" pymobiledevice3 developer core-device universal-hid-service)

# The phone's virtual touchscreen. Without it, pymobiledevice3 may send taps
# through another registered input device, such as a trackpad, and taps then
# arrive as pointer clicks, which list rows ignore. Set TOUCH_ID to skip the
# lookup.
touch_id() {
  if [[ -z "${TOUCH_ID:-}" ]]; then
    TOUCH_ID=$("${HID[@]}" list-connected 2>/dev/null | python3 -c '
import json, sys
text = sys.stdin.read()
services = json.loads(text[text.index("{"):])["connectedServices"]
print(next(s["_ServiceID"] for s in services if s.get("Product", "").startswith("CoreDevice touchscreen(")))
')
  fi
  echo "$TOUCH_ID"
}

nx() { python3 -c "print(round($1 / $WIDTH * 65535))"; }
ny() { python3 -c "print(round($1 / $HEIGHT * 65535))"; }
quiet() { "$@" 2>&1 | grep -iE "error|exception" || true; }

case "$1" in
  tap) quiet "${HID[@]}" tap --touch-service-id "$(touch_id)" "$(nx "$2")" "$(ny "$3")" ;;
  drag) quiet "${HID[@]}" drag --touch-service-id "$(touch_id)" "$(nx "$2")" "$(ny "$3")" "$(nx "$4")" "$(ny "$5")" ;;
  type) quiet "${HID[@]}" type "$2" ;;
  key) quiet "${HID[@]}" key "$2" "${3:-1}" ;;
  shot)
    timeout "${TIMEOUT:-45}" pymobiledevice3 developer dvt screenshot "$2.full.png" >/dev/null 2>&1
    python3 -c "
from PIL import Image
Image.open('$2.full.png').convert('RGB').resize(($WIDTH, $HEIGHT)).save('$2')"
    rm -f "$2.full.png"
    ;;
  *) sed -n '2,12p' "$0"; exit 1 ;;
esac
