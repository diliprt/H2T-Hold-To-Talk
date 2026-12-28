#!/usr/bin/env bash
# Explicit opt-in: uses CLI subscription quota, but never activates a microphone
# or reads user dictations. The normal test suite remains offline/hermetic.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROVIDER="${1:-}"
case "$PROVIDER" in
  claude|codex) ;;
  *) echo "usage: bash script/test_cleanup_integration.sh claude|codex [--external|--legacy-deadline]" >&2; exit 2 ;;
esac
BUILD_DIR="$ROOT_DIR/build/cleanup-integration"
mkdir -p "$BUILD_DIR/module-cache"
xcrun swiftc -D H2T_DIAGNOSTICS -swift-version 5 -parse-as-library \
  -module-cache-path "$BUILD_DIR/module-cache" \
  "$ROOT_DIR/Sources/Refinement.swift" "$ROOT_DIR/Sources/TextActions.swift" \
  "$ROOT_DIR/Sources/Transcription.swift" \
  "$ROOT_DIR/Sources/ClaudeLivePreview.swift" \
  "$ROOT_DIR/Sources/Vocabulary.swift" \
  "$ROOT_DIR/Tests/CleanupIntegration.swift" \
  -o "$BUILD_DIR/cleanup-integration"
"$BUILD_DIR/cleanup-integration" "$@"
