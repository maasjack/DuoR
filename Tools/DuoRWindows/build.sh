#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
app="${1:-$HOME/Applications/DuoR Windows.app}"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc -swift-version 6 -D DUOR_HELPER -O Packages/OpenScreensKit/Sources/OpenScreensUI/Session/WindowLink.swift Tools/DuoRWindows/Helper.swift Tools/DuoRWindows/InputHost.swift -o "$app/Contents/MacOS/DuoRWindows"
cp Apps/Shared/AppIcon.icon/Assets/Door.png "$app/Contents/Resources/Door.png"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.maasjack.duor.windows</string>
<key>CFBundleExecutable</key><string>DuoRWindows</string>
<key>CFBundleName</key><string>DuoR Windows</string>
<key>CFBundleIconFile</key><string>Door.png</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>NSLocalNetworkUsageDescription</key><string>允许已配对的 DuoR 设备读取和切换本机窗口。</string>
</dict></plist>
PLIST
codesign --force --sign - "$app"
