#!/bin/sh
# Builds the Debug app and installs it on a phone (#10).
# DEVICE picks the phone by UDID or name. Without DEVICE, the script uses the only reachable
# physical iPhone (cable or local network), and fails with a list when there are none or several.
set -eu
cd "$(dirname "$0")/.." >/dev/null

list=$(mktemp)
trap 'rm -f "$list"' EXIT
xcrun devicectl list devices --json-output "$list" -q >/dev/null

physical='.result.devices[] | select(.hardwareProperties.reality == "physical")'
row='"\(.hardwareProperties.udid)\t\(.deviceProperties.name)\t\(.deviceProperties.developerModeStatus)"'
matches=$(jq -r --arg want "${DEVICE:-}" "$physical
    | select(.connectionProperties.transportType != null)
    | select(if \$want == \"\" then .hardwareProperties.deviceType == \"iPhone\"
             else .hardwareProperties.udid == \$want or .deviceProperties.name == \$want end)
    | $row" "$list")
count=$(printf '%s' "$matches" | grep -c . || true)
if [ "$count" -ne 1 ]; then
    echo "device: $count reachable phones match${DEVICE:+ DEVICE=$DEVICE}. Physical devices:" >&2
    jq -r "$physical | \"  \(.deviceProperties.name)  \(.hardwareProperties.udid)  \(.connectionProperties.transportType // \"not reachable\")\"" "$list" >&2
    echo "Connect one phone, or set DEVICE=<UDID or name>." >&2
    exit 2
fi
udid=$(printf '%s' "$matches" | cut -f1)
name=$(printf '%s' "$matches" | cut -f2)
if [ "$(printf '%s' "$matches" | cut -f3)" != enabled ]; then
    echo "device: Developer Mode is off on $name. Turn it on in Settings > Privacy & Security >" >&2
    echo "Developer Mode; the phone restarts and asks you to confirm." >&2
    exit 2
fi

echo "Building for $name"
# -allowProvisioningDeviceRegistration: -allowProvisioningUpdates alone does not register a new phone.
xcodebuild -project MoorCat.xcodeproj -scheme MoorCat -configuration Debug -quiet \
    -destination "id=$udid" -derivedDataPath build/device \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration build
echo "Installing on $name"
xcrun devicectl device install app --device "$udid" -q \
    build/device/Build/Products/Debug-iphoneos/MoorCat.app
echo "Installed on $name"
