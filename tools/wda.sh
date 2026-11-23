#!/usr/bin/env bash
# Starts and stops WebDriverAgent on the iPhone, with its HTTP API at
# http://localhost:8100 (the standard WebDriver API, as Appium uses).
#
#   tools/wda.sh start     Start it in the background and wait until it's ready.
#   tools/wda.sh stop      Stop it.
#   tools/wda.sh status    Print its status.
#
# The first start after installing WebDriverAgent asks for the phone's
# passcode, to enable UI automation.
set -uo pipefail
cd "$(dirname "$0")"

RUNNER="XTL-69A6DE71.com.facebook.WebDriverAgentRunner.xctrunner"
PORT=8100
LOGS="${TMPDIR:-/tmp}/moby-wda"
mkdir -p "$LOGS"

ready() { curl -sf -m 3 "http://localhost:$PORT/status" >/dev/null; }

stop() {
  for name in runner forward; do
    if [[ -f "$LOGS/$name.pid" ]]; then
      kill "$(cat "$LOGS/$name.pid")" 2>/dev/null || true
      rm -f "$LOGS/$name.pid"
    fi
  done
}

case "${1:-}" in
  start)
    if ready; then echo "WebDriverAgent is already running at http://localhost:$PORT"; exit 0; fi
    stop
    nohup pymobiledevice3 developer dvt xcuitest "$RUNNER" > "$LOGS/runner.log" 2>&1 &
    echo $! > "$LOGS/runner.pid"
    nohup pymobiledevice3 usbmux forward "$PORT" "$PORT" > "$LOGS/forward.log" 2>&1 &
    echo $! > "$LOGS/forward.pid"
    for _ in $(seq 45); do
      if ready; then echo "WebDriverAgent is running at http://localhost:$PORT"; exit 0; fi
      sleep 1
    done
    echo "WebDriverAgent didn't start within 45 seconds. Logs: $LOGS" >&2
    stop
    exit 1
    ;;
  stop) stop; echo "Stopped" ;;
  status) curl -s -m 3 "http://localhost:$PORT/status" || { echo "Not running" >&2; exit 1; } ;;
  *) echo "Usage: $0 start|stop|status" >&2; exit 1 ;;
esac
