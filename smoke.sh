#!/bin/zsh
# Launch check: starts the built app once for every screen, makes sure it stays up, and saves a
# picture of each in build/screens. The build check on GitHub runs this after ./build.sh.
# It quits RestStop and replaces its settings, so on your own Mac it only runs with: ./smoke.sh --here
set -uo pipefail
cd "$(dirname "$0")"
if [[ -z "${CI:-}" && "${1:-}" != "--here" ]]; then
  echo "smoke.sh is for the GitHub build check: it quits RestStop and replaces its settings."
  echo "To run it on this Mac anyway: ./smoke.sh --here"
  exit 1
fi
BIN=build/RestStop.app/Contents/MacOS/RestStop
OUT=build/screens
[[ -x "$BIN" ]] || { echo "Run ./build.sh first."; exit 1; }
rm -rf "$OUT"; mkdir -p "$OUT"
pkill -x RestStop 2>/dev/null; sleep 1

# Settings with everything switched on and two Join rules, so the screens have something to show.
json='{"alertsEnabled":true,"blinkEnabled":true,"postureEnabled":true,"longBreaksEnabled":true,"hoursEnabled":true,"joinRules":[{"name":"Acme calls in Chrome","clientTerms":"acme.com","providerID":"zoom","openWith":"browser","browserBundleID":"com.google.Chrome","browserProfile":"Profile 1"},{"name":"Zoom in the Zoom app","providerID":"zoom","openWith":"app","appBundleID":"us.zoom.xos"}]}'
defaults write local.reststop settings -data "$(printf '%s' "$json" | xxd -p | tr -d '\n')"
defaults write local.reststop tourOffered -bool true

failures=0
# shot <name> <switches…>: start RestStop with those switches, check it is still running, take a picture.
shot() {
  local name=$1; shift
  "$BIN" "$@" >"$OUT/$name.log" 2>&1 &
  local pid=$!
  sleep 4
  if kill -0 $pid 2>/dev/null; then
    echo "ok   $name"
  else
    echo "FAIL $name: RestStop quit or crashed"
    tail -20 "$OUT/$name.log"
    failures=$((failures + 1))
  fi
  screencapture -x -t jpg "$OUT/$name.jpg" 2>/dev/null || echo "     (no picture: screen capture isn't available here)"
  kill $pid 2>/dev/null
  wait $pid 2>/dev/null
  sleep 0.5
}

shot plain
for tab in breaks smart alerts join reminders shortcuts devices general; do shot "settings-$tab" --demo-settings $tab; done
for page in 0 1 2 3 4; do shot "tour-$page" --demo-tour $page; done
shot rule-editor --demo-rule
shot menu --demo-menu
shot break --demo-break
shot alert --demo-alert
shot join-alert --demo-join-alert
shot warning --demo-warning
shot reminder --demo-reminder

# A first launch with no saved settings should offer the tour.
defaults delete local.reststop 2>/dev/null
shot first-launch
if [[ "$(defaults read local.reststop tourOffered 2>/dev/null)" == 1 ]]; then
  echo "ok   first launch offered the tour"
else
  echo "FAIL first launch did not offer the tour"; failures=$((failures + 1))
fi

if (( failures == 0 )); then echo "Launch check passed"; else echo "$failures launch check(s) failed"; exit 1; fi
