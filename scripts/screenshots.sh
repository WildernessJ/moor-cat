#!/bin/sh
# Takes the App Store screenshots, shots 01 to 09 at 1320x2868 (6.9-inch), into
# build/AppStoreShots (#117). Uses a new simulator each time, and deletes it at the end.
# Set MEERKAT_URL and MEERKAT_TOKEN to the dev server that `make seed-dev` filled.
# The old shots stay until the new set is complete.
set -eu
cd "$(dirname "$0")/.." >/dev/null
if [ -z "${MEERKAT_URL:-}" ] || [ -z "${MEERKAT_TOKEN:-}" ]; then
    echo "screenshots: set MEERKAT_URL and MEERKAT_TOKEN in the environment" >&2
    exit 2
fi

shots=9
out=build/AppStoreShots
result=build/Screenshots.xcresult
mkdir -p build
new=$(mktemp -d build/screenshots.XXXXXX)
sim=
cleanup() {
    rm -rf "$new"
    if [ -n "$sim" ]; then
        xcrun simctl shutdown "$sim" 2>/dev/null || true
        xcrun simctl delete "$sim"
    fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

sim=$(xcrun simctl create "Moor Cat Screenshots" "iPhone 17 Pro Max")
xcrun simctl bootstatus "$sim" -b >/dev/null
xcrun simctl status_bar "$sim" override --time 9:41 --dataNetwork wifi --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100

rm -rf "$result"
TEST_RUNNER_MEERKAT_URL="$MEERKAT_URL" TEST_RUNNER_MEERKAT_TOKEN="$MEERKAT_TOKEN" \
    xcodebuild -project MoorCat.xcodeproj -scheme MoorCatScreenshots -destination "id=$sim" \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 900 -maximum-test-execution-time-allowance 900 \
    -resultBundlePath "$result" test CODE_SIGN_IDENTITY=-

xcrun xcresulttool export attachments --path "$result" --output-path "$new/all" >/dev/null
mkdir "$new/shots"
# xcresulttool adds "_<n>_<UUID>" to each attachment's name.
jq -r '.[].attachments[] | select(.suggestedHumanReadableName | test("^[0-9]{2}-"))
    | "\(.exportedFileName)\t\(.suggestedHumanReadableName | sub("_[0-9]+_[^_]*$"; ""))"' "$new/all/manifest.json" |
while IFS="$(printf '\t')" read -r file name; do
    cp "$new/all/$file" "$new/shots/$name.png"
done
count=$(find "$new/shots" -name '*.png' | wc -l | tr -d ' ')
if [ "$count" -ne "$shots" ]; then
    echo "screenshots: expected $shots shots, got $count; $out is unchanged" >&2
    exit 1
fi
rm -rf "$out"
mv "$new/shots" "$out"
ls "$out"
