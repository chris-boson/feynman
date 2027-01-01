#!/bin/bash
# Runs the built app in a simulator against simulated devices and takes screenshots.
set -euo pipefail
cd "$(dirname "$0")/.."

export FEYNMAN_PASSWORD=simulated
mkdir -p build/shots
node ci/simulated-devices.mjs > build/shots/devices.log 2>&1 &
node ci/simulated-router.mjs > build/shots/router.log 2>&1 &
node ci/simulated-deco.mjs > build/shots/deco.log 2>&1 &
trap 'kill %1 %2 %3' EXIT

phone=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
print(next(d["udid"] for r, ds in json.load(sys.stdin)["devices"].items() if "iOS" in r for d in ds if "iPhone" in d["name"]))')
xcrun simctl bootstatus "$phone" -b > /dev/null
app=build/Build/Products/Debug-iphonesimulator/Feynman.app
id=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")
xcrun simctl install "$phone" "$app"

# The machine's network address, not localhost, so that iOS applies its rules for unencrypted connections.
address=$(ipconfig getifaddr en0 || ipconfig getifaddr en1)
export SIMCTL_CHILD_FEYNMAN_DEVICE_HOST="$address:8099" SIMCTL_CHILD_FEYNMAN_PASSWORD=$FEYNMAN_PASSWORD

shot() { sleep 15; xcrun simctl io "$phone" screenshot "build/shots/$1.png"; }
xcrun simctl launch --terminate-running-process "$phone" "$id"; shot app
grep -q 'processdata 200' build/shots/devices.log
SIMCTL_CHILD_FEYNMAN_SHOW_WIDGETS=1 xcrun simctl launch --terminate-running-process "$phone" "$id"; shot widgets
SIMCTL_CHILD_FEYNMAN_WEATHER=1 SIMCTL_CHILD_FEYNMAN_SHOW_BLINDS=1 xcrun simctl launch --terminate-running-process "$phone" "$id"; shot blinds
grep -q 'commonCommand 200' build/shots/devices.log
export SIMCTL_CHILD_FEYNMAN_ROD_VALUES=always
SIMCTL_CHILD_FEYNMAN_SHOW_STATISTICS=month xcrun simctl launch --terminate-running-process "$phone" "$id"; shot statistics
for part in 0.35 0.65; do
  SIMCTL_CHILD_FEYNMAN_SCROLL=$part SIMCTL_CHILD_FEYNMAN_SHOW_STATISTICS=month xcrun simctl launch --terminate-running-process "$phone" "$id"; shot "money-$part"
done
unset SIMCTL_CHILD_FEYNMAN_ROD_VALUES
grep -q 'logdata/download 200' build/shots/devices.log
SIMCTL_CHILD_FEYNMAN_AWAIR_CLOUD=1 SIMCTL_CHILD_FEYNMAN_SHOW_AIR=week xcrun simctl launch --terminate-running-process "$phone" "$id"; shot air
grep -q 'air-data/latest 200' build/shots/devices.log
SIMCTL_CHILD_FEYNMAN_SHOW_HEATING=1 SIMCTL_CHILD_FEYNMAN_ROD_VALUES=1 SIMCTL_CHILD_FEYNMAN_VIESSMANN=1 xcrun simctl launch --terminate-running-process "$phone" "$id"; shot heating
SIMCTL_CHILD_FEYNMAN_SCROLL=1 SIMCTL_CHILD_FEYNMAN_SHOW_HEATING=1 SIMCTL_CHILD_FEYNMAN_ROD_VALUES=1 SIMCTL_CHILD_FEYNMAN_VIESSMANN=1 xcrun simctl launch --terminate-running-process "$phone" "$id"; shot heating-years
SIMCTL_CHILD_FEYNMAN_SHOW_NETWORK=1 SIMCTL_CHILD_FEYNMAN_INTERNET_HOST="$address:8099" SIMCTL_CHILD_FEYNMAN_ROUTER_HOST="$address:8098" SIMCTL_CHILD_FEYNMAN_ROUTER_PASSWORD=$FEYNMAN_PASSWORD xcrun simctl launch --terminate-running-process "$phone" "$id"; shot network
grep -q 'signed out' build/shots/router.log
SIMCTL_CHILD_FEYNMAN_SHOW_NETWORK=1 SIMCTL_CHILD_FEYNMAN_SHOW_CLIENTS=1 SIMCTL_CHILD_FEYNMAN_INTERNET_HOST="$address:8099" SIMCTL_CHILD_FEYNMAN_DECO_HOST="$address:8097" SIMCTL_CHILD_FEYNMAN_DECO_PASSWORD=$FEYNMAN_PASSWORD xcrun simctl launch --terminate-running-process "$phone" "$id"; shot clients
grep -q 'signed in' build/shots/deco.log
if grep -E 'REFUSED|FAILED' build/shots/deco.log; then exit 1; fi
xcrun simctl ui "$phone" appearance dark
xcrun simctl launch --terminate-running-process "$phone" "$id"; shot app-dark
