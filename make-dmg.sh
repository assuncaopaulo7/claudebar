#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
ver=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" build/ClaudeBar.app/Contents/Info.plist)
stage=build/dmg; rm -rf "$stage"; mkdir -p "$stage/.background"
cp -R build/ClaudeBar.app "$stage/"
ln -s /Applications "$stage/Applications"
cp dist/dmg-background.tiff "$stage/.background/background.tiff"

# a ClaudeBar disk already mounted would steal the Finder layout: unmount every copy first
for v in /Volumes/ClaudeBar*; do [ -d "$v" ] && hdiutil detach -force "$v" >/dev/null 2>&1 || true; done

rw=build/rw.dmg; out="build/ClaudeBar-$ver.dmg"; rm -f "$rw" "$out"
hdiutil create -volname "ClaudeBar" -srcfolder "$stage" -ov -format UDRW -fs HFS+ "$rw" >/dev/null
att=$(hdiutil attach -readwrite -noverify -noautoopen "$rw" | grep Apple_HFS)
dev=$(echo "$att" | awk '{print $1}')
vol=$(basename "$(echo "$att" | awk -F'\t' '{print $NF}')")
sleep 1
# Window layout (needs Finder automation; if refused, the DMG still works as a plain folder)
osascript - "$vol" <<'OSA' || echo "! Finder layout skipped"
on run argv
tell application "Finder"
  tell disk (item 1 of argv)
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set bounds of container window to {200, 120, 840, 548}
    set o to icon view options of container window
    set arrangement of o to not arranged
    set icon size of o to 96
    set shows item info of o to false
    set text size of o to 13
    set background picture of o to file ".background:background.tiff"
    set position of item "ClaudeBar.app" to {180, 200}
    set position of item "Applications" to {460, 200}
    update without registering applications
    delay 1
    close
  end tell
end tell
end run
OSA
sync
hdiutil detach "$dev" >/dev/null
hdiutil convert "$rw" -format UDZO -o "$out" >/dev/null
rm -f "$rw"
echo "dmg: $out ($(du -h "$out" | cut -f1))"
