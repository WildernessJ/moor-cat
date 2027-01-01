#!/bin/sh
# Takes the App Store screenshots, shots 01 to 09 at 1320x2868 (6.9-inch), into
# build/AppStoreShots (#117). Uses a new simulator each time, and deletes it at the end.
# Runs the test once in light mode and once in dark mode, and keeps one version of each shot:
# dark for the shots in dark_shots, light for the others.
# Set MEERKAT_URL and MEERKAT_TOKEN to the dev server that `make seed-dev` filled.
# The old shots stay until the new set is complete.
set -eu
cd "$(dirname "$0")/.." >/dev/null
if [ -z "${MEERKAT_URL:-}" ] || [ -z "${MEERKAT_TOKEN:-}" ]; then
    echo "screenshots: set MEERKAT_URL and MEERKAT_TOKEN in the environment" >&2
    exit 2
fi

shots=9
# The App Store's search results can show the first three shots, so one of those is dark.
dark_shots="03-timeline 05-reminders 08-contact"
out=build/AppStoreShots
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

# The average brightness of a picture, 0 to 255: the green byte of the picture scaled to one pixel.
brightness() {
    sips -z 1 1 -s format bmp "$1" --out "$new/pixel.bmp" >/dev/null
    offset=$(od -An -tu4 -j10 -N4 "$new/pixel.bmp" | tr -d ' ')
    od -An -tu1 -j$((offset + 1)) -N1 "$new/pixel.bmp" | tr -d ' '
}

mkdir "$new/shots"
for mode in light dark; do
    # Erased, so the app starts signed out.
    xcrun simctl shutdown "$sim" 2>/dev/null || true
    xcrun simctl erase "$sim"
    xcrun simctl bootstatus "$sim" -b >/dev/null
    # On iOS 27.2 apps keep the old appearance until the simulator restarts. XCUIDevice.appearance
    # has no effect at all, so the test can't switch.
    xcrun simctl ui "$sim" appearance "$mode"
    xcrun simctl shutdown "$sim"
    xcrun simctl bootstatus "$sim" -b >/dev/null
    xcrun simctl status_bar "$sim" override --time 9:41 --dataNetwork wifi --wifiBars 3 \
        --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100

    result=build/Screenshots-$mode.xcresult
    rm -rf "$result"
    TEST_RUNNER_MEERKAT_URL="$MEERKAT_URL" TEST_RUNNER_MEERKAT_TOKEN="$MEERKAT_TOKEN" \
        xcodebuild -project MoorCat.xcodeproj -scheme MoorCatScreenshots -destination "id=$sim" \
        -test-timeouts-enabled YES -default-test-execution-time-allowance 900 -maximum-test-execution-time-allowance 900 \
        -resultBundlePath "$result" test CODE_SIGN_IDENTITY=-

    xcrun xcresulttool export attachments --path "$result" --output-path "$new/$mode" >/dev/null
    # xcresulttool adds "_<n>_<UUID>" to each attachment's name.
    jq -r '.[].attachments[] | select(.suggestedHumanReadableName | test("^[0-9]{2}-"))
        | "\(.exportedFileName)\t\(.suggestedHumanReadableName | sub("_[0-9]+_[^_]*$"; ""))"' "$new/$mode/manifest.json" \
        >"$new/names"
    while IFS="$(printf '\t')" read -r file name; do
        case " $dark_shots " in
            *" $name "*) wanted=dark ;;
            *) wanted=light ;;
        esac
        [ "$mode" = "$wanted" ] || continue
        level=$(brightness "$new/$mode/$file")
        if [ "$level" -lt 128 ]; then actual=dark; else actual=light; fi
        if [ "$actual" != "$mode" ]; then
            echo "screenshots: $name is $actual, not $mode (brightness $level); $out is unchanged" >&2
            exit 1
        fi
        cp "$new/$mode/$file" "$new/shots/$name.png"
    done <"$new/names"
done
count=$(find "$new/shots" -name '*.png' | wc -l | tr -d ' ')
if [ "$count" -ne "$shots" ]; then
    echo "screenshots: expected $shots shots, got $count; $out is unchanged" >&2
    exit 1
fi
rm -rf "$out"
mv "$new/shots" "$out"
ls "$out"
