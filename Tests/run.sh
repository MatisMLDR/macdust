#!/bin/zsh
# Standalone checks (no XCTest): path guard, artifact rules, parsers, disk usage and the project walk,
# compiled with swiftc against the app's model, engine and scanners (not its UI).
# The suites run in MACDUST_SHARDS processes at once (4 by default): each has its own temporary home, log and cache.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
SHARDS="${MACDUST_SHARDS:-4}"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
xcrun swiftc -Onone -j8 -parse-as-library -swift-version 6 -default-isolation MainActor \
  -enable-upcoming-feature NonisolatedNonsendingByDefault \
  Tests/MacDustChecks.swift App/Model/*.swift App/Engine/*.swift App/Scanners/*.swift \
  -o "$OUT/MacDustChecks"
pids=()
for i in {1..$SHARDS}; do
  MACDUST_SHARD="$i/$SHARDS" "$OUT/MacDustChecks" > "$OUT/shard-$i.log" 2>&1 &
  pids+=($!)
done
failed=0
for pid in $pids; do wait "$pid" || failed=1; done
cat "$OUT"/shard-*.log
exit $failed
