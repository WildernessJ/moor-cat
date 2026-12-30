#!/bin/sh
# Runs the steps of .github/workflows/test.yml on this Mac, for a pull request that GitHub gave no
# runner (ADR-0027). Usage: scripts/ci-local.sh <pull request number>
# It tests the pull request's head merged with main, as GitHub does, in a fresh clone that it
# deletes afterwards. It refuses a pull request from a fork: its code must not run on this Mac.
set -eu
number=${1:-}
case $number in
    ''|*[!0-9]*) echo "ci-local: give a pull request number, as in: make ci-local PR=184" >&2; exit 2 ;;
esac
cd "$(dirname "$0")/.." >/dev/null

# No server or credentials: CI has none either.
unset MEERKAT_URL MEERKAT_TOKEN MEERKAT_USERNAME MEERKAT_PASSWORD MEERKAT_ALLOW_WRITES MEERKAT_WRITES_ONLY

pr=$(gh pr view "$number" --json state,isCrossRepository,headRefOid \
    --jq '"\(.state) \(.isCrossRepository) \(.headRefOid)"' 2>/dev/null) || {
    echo "ci-local: can't read pull request #$number" >&2; exit 2; }
state=${pr%% *}
head=${pr##* }
case $pr in
    "OPEN false "*) ;;
    "OPEN true "*) echo "ci-local: #$number is from a fork. Its code must not run on this Mac." >&2; exit 2 ;;
    *) echo "ci-local: #$number is not open ($state)" >&2; exit 2 ;;
esac

work=$(mktemp -d "${TMPDIR:-/tmp}/moorcat-ci.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT TERM
git clone -q "$(git remote get-url origin)" "$work/moor-cat"
cd "$work/moor-cat"
main=$(git rev-parse origin/main)
git checkout -q --detach "$head"
git -c user.name=ci-local -c user.email=ci-local@localhost merge -q --no-edit "$main" || {
    echo "ci-local: FAIL #$number conflicts with main" >&2; exit 1; }
echo "ci-local: #$number at $head, merged with main at $main"

# The same tools as the workflow, or the run proves less.
workflow=.github/workflows/test.yml
xcode=$(sed -n 's/.*Xcode_\([0-9.]*\)\.app.*/\1/p' "$workflow")
xcodegen=$(sed -n 's/.*XCODEGEN_VERSION: *//p' "$workflow")
[ "$(xcodebuild -version | sed -n 's/^Xcode //p')" = "$xcode" ] || {
    echo "ci-local: the workflow uses Xcode $xcode, this Mac has $(xcodebuild -version | head -1)" >&2; exit 2; }
[ "$(xcodegen --version)" = "Version: $xcodegen" ] || {
    echo "ci-local: the workflow uses XcodeGen $xcodegen, this Mac has $(xcodegen --version)" >&2; exit 2; }

step() {
    echo "ci-local: $*"
    "$@" || { echo "ci-local: FAIL #$number at $head: $*" >&2; exit 1; }
}
step xcodegen generate
step git diff --exit-code
step make test-build DERIVED_DATA="$work/DerivedData"
step make test SIM='iPhone 17' DERIVED_DATA="$work/DerivedData"

echo "ci-local: PASS #$number at $head, merged with main at $main"
echo "If CI got no runner for this commit: gh pr merge $number --squash --admin --match-head-commit $head"
