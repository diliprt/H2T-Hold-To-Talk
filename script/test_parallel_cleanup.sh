#!/usr/bin/env bash
# Opt-in real CLI/cloud benchmark using scripted text, not audio or paste.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
case "${1:-}" in
  claude|codex) ;;
  *) echo "usage: bash script/test_parallel_cleanup.sh claude|codex" >&2; exit 2 ;;
esac
BUILD_DIR="$ROOT_DIR/build/parallel-benchmark"
mkdir -p "$BUILD_DIR/module-cache"
xcrun swiftc -swift-version 5 -parse-as-library \
  -module-cache-path "$BUILD_DIR/module-cache" \
  "$ROOT_DIR/Sources/Refinement.swift" "$ROOT_DIR/Sources/TextActions.swift" \
  "$ROOT_DIR/Sources/Vocabulary.swift" \
  "$ROOT_DIR/Sources/ClaudeLivePreview.swift" \
  "$ROOT_DIR/Sources/ParallelCleanup.swift" \
  "$ROOT_DIR/Tests/ParallelCleanupBenchmark.swift" \
  -o "$BUILD_DIR/parallel-benchmark"
"$BUILD_DIR/parallel-benchmark" "$1"
