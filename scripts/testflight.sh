#!/bin/sh
# Archives the Release app and uploads it to App Store Connect for TestFlight (#18).
# Signing uses the Apple ID that Xcode is signed in to (Xcode > Settings > Accounts). Xcode makes
# the distribution certificate in Apple's cloud, so no signing secret is on disk or in the repo.
# The build number is the UTC time, YYYYMMDD.HHMM, so each upload has a new one and no tracked
# file changes. NO_UPLOAD=1 stops after the archive.
set -eu
cd "$(dirname "$0")/.." >/dev/null

if [ -n "$(git status --porcelain)" ]; then
    echo "testflight: commit or remove your changes first, so the upload matches a commit." >&2
    git status --short >&2
    exit 2
fi

build=$(date -u +%Y%m%d.%H%M)
commit=$(git rev-parse --short HEAD)
out=build/testflight/$build
archive=$out/MoorCat.xcarchive

echo "Archiving build $build from commit $commit"
xcodebuild -project MoorCat.xcodeproj -scheme MoorCat -configuration Release -quiet \
    -destination 'generic/platform=iOS' -archivePath "$archive" \
    -allowProvisioningUpdates archive CURRENT_PROJECT_VERSION="$build"

if [ "${NO_UPLOAD:-}" = 1 ]; then
    echo "Archived to $archive (NO_UPLOAD=1: not uploaded)"
    exit 0
fi

echo "Uploading build $build to App Store Connect"
# /usr/bin first: Xcode runs /usr/bin/rsync (openrsync), which starts its other side with the
# first rsync on PATH. Homebrew's rsync 3.x rejects openrsync's -E, and the export fails with
# "Copy failed".
PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH xcodebuild -exportArchive -archivePath "$archive" -exportPath "$out/export" \
    -exportOptionsPlist scripts/testflight-export.plist -allowProvisioningUpdates
echo "Uploaded build $build (commit $commit). App Store Connect processes it before TestFlight shows it."
