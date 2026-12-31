#!/bin/bash
# Checks on a Mac with a login session that only one WeatherBar runs at a time.
# It quits any running WeatherBar, so it is meant for CI. Usage: tests/single-instance.sh build/WeatherBar.app
set -euo pipefail
SRC=$1
ID=com.mayhoo.weatherbar
T=$(mktemp -d)
LOCK="$HOME/Library/Application Support/WeatherBar/instance.lock"

pids()  { pgrep -x WeatherBar || true; }
count() { pids | wc -l | tr -d ' '; }
stop_all() { pkill -9 -x WeatherBar 2>/dev/null || true; sleep 1; }
fail()  { echo "FAIL: $1"; ps -axo pid,lstart,command | grep '[W]eatherBar' || true; cat "$LOCK" || true; exit 1; }
wait_for() {   # wait_for <seconds> <command...>
  local n=$(( $1 * 5 )); shift
  while ! "$@"; do n=$((n - 1)); [ "$n" -gt 0 ] || return 1; sleep 0.2; done
}
running_from() { [ "$(count)" = 1 ] && ps -o command= -p "$(pids)" | grep -qF "$1/"; }
copy_as() {    # copy_as <version> <path>: a copy of the app under another version number
  cp -R "$SRC" "$2"
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $1" "$2/Contents/Info.plist"
  codesign --force --sign - "$2"
}
trap stop_all EXIT

defaults write $ID skipMovePrompt -bool true
defaults write $ID updateMode -string off
defaults write $ID useLocation -bool false

copy_as 5.0 "$T/A.app"; copy_as 5.0 "$T/B.app"; copy_as 5.1 "$T/New.app"; copy_as 4.9 "$T/Old.app"

stop_all
open -n "$T/A.app"; wait_for 20 running_from "$T/A.app" || fail "the app did not start"
sleep 2; first=$(pids)
open -n "$T/A.app" || true; sleep 3
[ "$(pids)" = "$first" ] || fail "a second launch of the same copy should quit"
echo "ok: same copy opened twice"

open -n "$T/B.app" || true; open -n "$T/Old.app" || true; "$T/B.app/Contents/MacOS/WeatherBar" || true; sleep 3
[ "$(pids)" = "$first" ] || fail "other copies, same or older version, should quit"
echo "ok: other copies quit, also when started directly"

open -n "$T/New.app"; wait_for 20 running_from "$T/New.app" || fail "a newer version should take over"
echo "ok: newer version takes over"

stop_all
for _ in 1 2 3 4 5 6; do open -n "$T/A.app" & open -n "$T/B.app" & done; wait || true
sleep 6
[ "$(count)" = 1 ] || fail "12 launches at once left $(count) copies"
echo "ok: 12 launches at once leave one"

stop_all   # killed, so the lock file still names a dead process
open -n "$T/A.app"; wait_for 20 running_from "$T/A.app" || fail "should start after a crash"
echo "ok: starts after a crash"

# The relaunch that an update uses: wait for the old process to exit, then open.
old=$(pids)
sh -c 'while kill -0 "$1" 2>/dev/null; do sleep 0.2; done; open -n "$2"' reopen "$old" "$T/New.app" & 
kill "$old"; wait_for 20 running_from "$T/New.app" || fail "should come back after an update"
echo "ok: comes back after an update"

# 1.19 and earlier know nothing about the lock.
if [ -n "${LEGACY_APP:-}" ]; then
  stop_all
  open -n "$LEGACY_APP"; open -n "$LEGACY_APP"; sleep 4
  [ "$(count)" = 2 ] || fail "expected two copies of the old release, got $(count)"
  open -n "$T/A.app"; wait_for 30 running_from "$T/A.app" || fail "should replace copies of the old release"
  echo "ok: two copies of the old release replaced by one"
fi
echo "PASS"
