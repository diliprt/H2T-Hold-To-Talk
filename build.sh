#!/usr/bin/env bash
# Build H2T.app and install it to ~/Applications.
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="H2T"
# Single source of truth: the app, the menu and the release tag all read this.
VERSION="$(cat VERSION 2>/dev/null || echo 0.0.0)"
BUNDLE_ID="io.github.diliprt.h2t"
BUILD="build"
# Staged in a .noindex folder so Spotlight lists only the installed copy.
APP="$BUILD/stage.noindex/$APP_NAME.app"
DEST="$HOME/Applications/$APP_NAME.app"

echo "→ compiling"
rm -rf "$BUILD"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Regenerate with script/make-icon.swift.
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Universal: Apple Silicon AND Intel. Building arm64-only means every Intel Mac
# gets an app that refuses to launch, with no useful error.
SDK="$(xcrun --show-sdk-path)"
for ARCH in arm64 x86_64; do
  swiftc \
    -swift-version 5 \
    -O \
    -module-cache-path "$BUILD/module-cache-$ARCH" \
    -target "$ARCH-apple-macos12.0" \
    -sdk "$SDK" \
    -framework Cocoa -framework AVFoundation -framework QuartzCore \
    Sources/*.swift \
    -o "$BUILD/$APP_NAME-$ARCH"
done
lipo -create -output "$APP/Contents/MacOS/$APP_NAME" \
  "$BUILD/$APP_NAME-arm64" "$BUILD/$APP_NAME-x86_64"
rm -f "$BUILD/$APP_NAME-arm64" "$BUILD/$APP_NAME-x86_64"

# NSServices puts Proofread / Make Professional / Write as Email in the right-click
# Services menu of every app. Titles and user data must match TextAction.
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>H2T</string>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key>
  <string>H2T activates your selected CLI voice engine while you dictate. The CLI streams audio to its cloud transcription service; H2T runs no local speech model. With the planet pop-up, H2T also measures how loud your voice is; it keeps and sends no audio.</string>
  <key>NSHumanReadableCopyright</key><string>MIT licence. Based on Quill, copyright 2026 freeze.</string>
  <key>NSServices</key>
  <array>
$(for SERVICE in "proofread:Proofread with H2T" "professional:Make Professional with H2T" "email:Write as Email with H2T"; do
cat <<ENTRY
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>${SERVICE#*:}</string></dict>
      <key>NSMessage</key><string>refineSelection</string>
      <key>NSPortName</key><string>$APP_NAME</string>
      <key>NSUserData</key><string>${SERVICE%%:*}</string>
      <key>NSSendTypes</key><array><string>NSStringPboardType</string></array>
      <key>NSRequiredContext</key><dict/>
    </dict>
ENTRY
done)
  </array>
</dict>
</plist>
PLIST

# A STABLE code identity is the whole point here. Ad-hoc signing derives the
# designated requirement from the binary hash, so every rebuild looks like a
# brand-new app to macOS: Accessibility and Microphone grants silently stop
# applying and the old rows linger in System Settings looking enabled.
# Signing with a fixed self-signed cert pins the requirement to the certificate.
# The identity lives in a DEDICATED keychain whose password is known to this
# script, and codesign is pre-authorised for it via set-key-partition-list.
# In the login keychain it would prompt for the password on every single build.
SIGN_ID="H2T Local Signing"
SIGN_KEYCHAIN="$HOME/Library/Keychains/h2t-signing.keychain-db"
if [ -f "$SIGN_KEYCHAIN" ]; then
  echo "→ signing as '$SIGN_ID' (stable identity, no password prompt)"
  security unlock-keychain -p h2t "$SIGN_KEYCHAIN" 2>/dev/null || true
  # Re-assert codesign's access every build. If this lapses — or a stray copy of
  # the identity ends up in the login keychain — macOS blocks the build on a
  # password dialog instead of failing, and the build appears to hang forever.
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k h2t \
    "$SIGN_KEYCHAIN" >/dev/null 2>&1 || true
  codesign --force --keychain "$SIGN_KEYCHAIN" --sign "$SIGN_ID" \
           --identifier "$BUNDLE_ID" "$APP" >/dev/null
else
  echo "→ WARNING: '$SIGN_ID' not in the keychain; falling back to ad-hoc."
  echo "  Permissions will need re-granting after every build."
  echo "  Recreate it with: ./signing/install-identity.sh"
  codesign --force --sign - --identifier "$BUNDLE_ID" "$APP" >/dev/null 2>&1
fi

echo "→ installing to $DEST"
if pgrep -x "$APP_NAME" >/dev/null; then
  osascript -e "quit app \"$APP_NAME\"" >/dev/null 2>&1 || true
  sleep 0.4
fi
rm -rf "$DEST"
mkdir -p "$HOME/Applications"
cp -R "$APP" "$DEST"

echo "✓ built $DEST (v$VERSION)"
codesign -d -r- "$DEST" 2>&1 | grep designated | sed 's/^/  /'
