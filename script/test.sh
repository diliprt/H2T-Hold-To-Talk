#!/usr/bin/env bash
# Offline tests: no microphone, no network, no Claude usage.
# Each suite is compiled and run on its own, four at a time.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build/tests"
export ROOT_DIR BUILD_DIR
mkdir -p "$BUILD_DIR"

# usage: suite <test name> <source names...>
suite() {
  local name="$1"; shift
  local files=("$ROOT_DIR/Tests/$name.swift") source
  for source in "$@"; do files+=("$ROOT_DIR/Sources/$source.swift"); done
  if xcrun swiftc -swift-version 5 -parse-as-library \
      -module-cache-path "$BUILD_DIR/cache-$name" \
      -framework Cocoa -framework QuartzCore \
      "${files[@]}" -o "$BUILD_DIR/$name" >"$BUILD_DIR/$name.out" 2>&1 \
    && "$BUILD_DIR/$name" >>"$BUILD_DIR/$name.out" 2>&1; then
    grep '✓' "$BUILD_DIR/$name.out" || echo "✓ $name"
  else
    echo "✗ $name"; cat "$BUILD_DIR/$name.out"; return 1
  fi
}
export -f suite

xargs -P 4 -L 1 bash -c 'suite "$@"' _ <<'SUITES'
RefinementTests Refinement TextActions Vocabulary
HotkeyTests Hotkey
TranscriptionTests Refinement TextActions Transcription ClaudeLivePreview Vocabulary
DeliveryTimingTests DeliveryTiming
VocabularyTests Vocabulary
VocabularyWatcherTests Vocabulary VocabularyUI
HUDTranscriptTests HUDTranscript
ClaudeLivePreviewTests ClaudeLivePreview
ParallelCleanupTests Refinement TextActions Vocabulary ParallelCleanup
VocabularyMaintenanceTests Refinement TextActions Vocabulary VocabularyMaintenance
ReadySoundTests ReadySound
TextActionTests Refinement Vocabulary TextActions VoiceGuide
RefineShortcutTests RefineShortcut
PasteThenTidyTests PasteThenTidy
OrbitModelTests OrbitModel
DefaultsTests Defaults Hotkey Refinement TextActions Transcription ClaudeLivePreview Vocabulary ReadySound OrbitModel
SUITES

REPORT="$(bash "$ROOT_DIR/script/latency_report.sh" "$ROOT_DIR/Tests/latency-fixture.log" 2026-09-09)"
[[ "$REPORT" == *"0.7.9/claude/clean/fallback"* ]]
[[ "$REPORT" == *"0.7.10/codex/clean/refined"* ]]
[[ "$REPORT" == *"1.570"* ]]
[[ "$REPORT" != *"MUST_NOT_APPEAR"* ]]
echo "✓ latency report tests passed"
