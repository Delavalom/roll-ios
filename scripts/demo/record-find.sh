#!/usr/bin/env bash
# Roll 1.1's Clear + Find demo: FindDemoTests/testFindShowcase on the Roll-Demo simulator with the real EmbeddingGemma 2.
# Usage: scripts/demo/record-find.sh "Lisbon 2024" [out-dir]
# Pick the trip query first: TEST=RollUITests/FindDemoTests/testFindScout record-find.sh "Lisbon 2024|Lisbon|beach"
# The library needs the CC0 Lisbon demo trip: scripts/make_demo_trip.py, then simctl addmedia (its header).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
labs="${LABS:-$(cd "$repo/.." && pwd)}" # the folder holding roll-ios and its sibling checkouts

QUERIES=${1:?usage: record-find.sh "<trip query>[|<more>]" [out-dir]}
export APP_REPO="${APP_REPO:-$repo}"
export SCHEME=Roll
# The seeded simulator, found by name (README.md says how to make it); UDID overrides it.
if [ -z "${UDID:-}" ]; then
  UDID=$(xcrun simctl list devices available | sed -nE 's/^ *Roll-Demo \(([0-9A-F-]{36})\).*/\1/p' | head -1)
  [ -n "$UDID" ] || { echo "no Roll-Demo simulator: make and seed one first (scripts/demo/README.md)" >&2; exit 2; }
fi
export UDID
export TEST="${TEST:-RollUITests/FindDemoTests/testFindShowcase}"
export TEST_FILE="$here/FindDemoTests.swift"
export OUT="${2:-$labs/showcase/work/find-raw}"

export TEST_RUNNER_ROLL_MODEL_PATH="${ROLL_MODEL_PATH:-$labs/embeddinggemma-coreml/artifacts/s7_publish/upload}"
export TEST_RUNNER_DEMO_QUERIES="$QUERIES"
export TEST_RUNNER_ROLL_SHOTS="${ROLL_SHOTS:-$OUT/shots}"
mkdir -p "$TEST_RUNNER_ROLL_SHOTS"

exec "$here/record-demo.sh"
