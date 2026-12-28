#!/usr/bin/env bash
# Build a distributable H2T.zip and print its checksum.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${1:?usage: ./make-release.sh 0.1.0}"

# Stamp it before building so the app and the release tag can never disagree.
echo "$VERSION" > VERSION

./build.sh
rm -rf dist && mkdir -p dist

# ditto preserves the bundle's signature and symlinks; zip does not.
ditto -c -k --keepParent build/stage.noindex/H2T.app dist/H2T.zip

echo
echo "✓ dist/H2T.zip  ($(du -h dist/H2T.zip | cut -f1))"
echo "  sha256: $(shasum -a 256 dist/H2T.zip | cut -d' ' -f1)"
echo "  arches: $(lipo -info build/stage.noindex/H2T.app/Contents/MacOS/H2T | sed 's/.*are: //')"
echo
echo "Publish with:"
echo "  gh release create v$VERSION dist/H2T.zip --title \"H2T $VERSION\" --generate-notes"
