#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$PROJECT_DIR/dist/AirPane.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
FRAMEWORKS_DIR="$CONTENTS_DIR/Frameworks"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

cd "$PROJECT_DIR"
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$FRAMEWORKS_DIR" "$RESOURCES_DIR"

cp "$BIN_DIR/ipad-air2-display" "$MACOS_DIR/ipad-air2-display"
chmod +x "$MACOS_DIR/ipad-air2-display"

# Bundle app icons for macOS Finder/LaunchServices and iPad Safari Home Screen.
if [ -f "$PROJECT_DIR/assets/AppIcon.icns" ]; then
  cp "$PROJECT_DIR/assets/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi
if [ -f "$PROJECT_DIR/assets/app-icon.png" ]; then
  cp "$PROJECT_DIR/assets/app-icon.png" "$RESOURCES_DIR/apple-touch-icon.png"
fi

# Copy WebRTC.framework so the .app runs standalone from anywhere.
WEBRTC_FW="$PROJECT_DIR/.build/artifacts/webrtc/WebRTC/WebRTC.xcframework/macos-x86_64_arm64/WebRTC.framework"
if [ -d "$WEBRTC_FW" ]; then
  cp -R "$WEBRTC_FW" "$FRAMEWORKS_DIR/"
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$MACOS_DIR/ipad-air2-display" 2>/dev/null || true
fi

cat > "$CONTENTS_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>
  <string>AirPane</string>
  <key>CFBundleDisplayName</key>
  <string>AirPane</string>
  <key>CFBundleIdentifier</key>
  <string>local.airpane</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleVersion</key>
  <string>1.0</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0</string>
  <key>CFBundleExecutable</key>
  <string>ipad-air2-display</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSScreenCaptureUsageDescription</key>
  <string>iPad Air 2 へ仮想ディスプレイの映像を配信するために画面収録権限が必要です。</string>
</dict>
</plist>
EOF

# Ad-hoc sign frameworks and app bundle directly (no shell wrapper so LaunchServices/NSStatusBar/TCC work cleanly).
if [ -d "$FRAMEWORKS_DIR/WebRTC.framework" ]; then
  codesign --force --sign - "$FRAMEWORKS_DIR/WebRTC.framework"
fi
codesign --force --sign - "$MACOS_DIR/ipad-air2-display"
codesign --force --deep --sign - "$APP_DIR"

echo "Built: $APP_DIR"
