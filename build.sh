#!/bin/bash
# Builds build/ClaudeBar.app with the Command Line Tools' swiftc (no Xcode needed).
set -euo pipefail
cd "$(dirname "$0")"
app=build/ClaudeBar.app
rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# Universal binary: Apple Silicon + Intel
tmp=build/obj; mkdir -p "$tmp"
for arch in arm64 x86_64; do
  swiftc -O -target $arch-apple-macos13.0 -swift-version 5 \
    -framework AppKit -framework SwiftUI -framework Network -framework ServiceManagement \
    Sources/*.swift -o "$tmp/ClaudeBar-$arch"
done
lipo -create "$tmp/ClaudeBar-arm64" "$tmp/ClaudeBar-x86_64" -output "$app/Contents/MacOS/ClaudeBar"
cat > "$app/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>ClaudeBar</string>
  <key>CFBundleDisplayName</key><string>ClaudeBar</string>
  <key>CFBundleIdentifier</key><string>app.claudebar.menubar</string>
  <key>NSHumanReadableCopyright</key><string>Personal, unofficial project. Not affiliated with Anthropic.</string>
  <key>CFBundleExecutable</key><string>ClaudeBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.1</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PL
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$app/Contents/Resources/"
codesign --force --sign - "$app" >/dev/null 2>&1
echo "built $app"
