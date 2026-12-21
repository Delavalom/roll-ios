#!/usr/bin/env bash
# Records a simulator's screen while one XCUITest drives the real app through a scripted demo.
#
# The demo test lives in scripts/demo/, not in UITests/: it is copied there for the run and removed afterwards (even on
# failure), so `just uitest` and CI never run it.
#
# Required env:
#   APP_REPO    app checkout with an xcodegen project.yml whose UI test target reads UITests/
#   SCHEME      xcodebuild scheme (e.g. Roll)
#   UDID        simulator to record (seeded and warmed up beforehand, see README.md)
#   TEST        -only-testing id, e.g. RollUITests/ShowcaseDemoTests/testShowcase
#   TEST_FILE   the demo test (.swift) to copy into APP_REPO/UITests/
#   OUT         output folder: showcase.mp4, start.txt, markers.txt, record.log, test.log
# Optional env:
#   SKIP_BUILD=1   reuse the last build in OUT/dd (test-without-building only)
#   JOBS=N         parallel build jobs (default 4, for a 16 GB Mac)
#   TEST_RUNNER_*  passed through to the test (xcodebuild strips the prefix), e.g. TEST_RUNNER_DEMO_QUERIES
#
# The test should append "<unix time> <segment>" lines to $DEMO_MARKERS; this script points it at OUT/markers.txt.
# Subtract start.txt from a marker to get its time in showcase.mp4.
set -euo pipefail

for v in APP_REPO SCHEME UDID TEST TEST_FILE OUT; do
  [ -n "${!v:-}" ] || { echo "record-demo: $v is required (see the header of $0)" >&2; exit 2; }
done
[ -f "$TEST_FILE" ] || { echo "record-demo: TEST_FILE not found: $TEST_FILE" >&2; exit 2; }

if [ -n "${TEST_RUNNER_ROLL_MODEL_PATH:-}" ] && [ ! -e "$TEST_RUNNER_ROLL_MODEL_PATH" ]; then
  echo "record-demo: no model at $TEST_RUNNER_ROLL_MODEL_PATH (set ROLL_MODEL_PATH, or LABS in a worktree)" >&2; exit 2
fi

mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
placed="$APP_REPO/UITests/$(basename "$TEST_FILE")"
[ -e "$placed" ] && { echo "record-demo: $placed already exists in the app repo; refusing to overwrite" >&2; exit 2; }

rec_pid=""
# shellcheck disable=SC2329 # runs from the EXIT trap
cleanup() {
  [ -n "$rec_pid" ] && kill -INT "$rec_pid" 2>/dev/null && wait "$rec_pid" 2>/dev/null || true
  xcrun simctl status_bar "$UDID" clear 2>/dev/null || true
  rm -f "$placed"
  if [ -f "$APP_REPO/project.yml" ]; then (cd "$APP_REPO" && xcodegen generate --quiet) || true; fi
}
trap cleanup EXIT

cp "$TEST_FILE" "$placed"
cd "$APP_REPO"
[ -f project.yml ] && xcodegen generate --quiet

if [ "${SKIP_BUILD:-}" != 1 ]; then
  echo "building $SCHEME for testing (log: $OUT/build.log)"
  xcodebuild build-for-testing -scheme "$SCHEME" -destination "id=$UDID" -derivedDataPath "$OUT/dd" -jobs "${JOBS:-4}" \
    > "$OUT/build.log" 2>&1 || { echo "build failed, see $OUT/build.log" >&2; exit 1; }
fi

rm -f "$OUT/markers.txt" "$OUT/showcase.mp4"
xcrun simctl bootstatus "$UDID" -b > /dev/null # boots it when it is shut down
xcrun simctl status_bar "$UDID" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
  --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100

xcrun simctl io "$UDID" recordVideo --codec=h264 --force "$OUT/showcase.mp4" > "$OUT/record.log" 2>&1 &
rec_pid=$!
# recordVideo prints "Recording started" once the first frame is captured.
for _ in $(seq 1 100); do grep -q "Recording started" "$OUT/record.log" && break; sleep 0.1; done
python3 -c 'import time; print(f"{time.time():.3f}")' > "$OUT/start.txt"

status=0
TEST_RUNNER_DEMO_MARKERS="$OUT/markers.txt" \
  xcodebuild test-without-building -scheme "$SCHEME" -destination "id=$UDID" -derivedDataPath "$OUT/dd" \
  -only-testing:"$TEST" > "$OUT/test.log" 2>&1 || status=$?

kill -INT "$rec_pid" 2>/dev/null || echo "record-demo: the recording stopped early, see $OUT/record.log" >&2
wait "$rec_pid" || true
rec_pid=""

grep -E "Test Case .* (passed|failed)|error:" "$OUT/test.log" | head -10 || true
[ -f "$OUT/markers.txt" ] && cat "$OUT/markers.txt"
echo "recording: $OUT/showcase.mp4"
exit "$status"
