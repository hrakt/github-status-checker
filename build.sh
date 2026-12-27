#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP="PR Status.app"
mkdir -p build
swiftc -O -parse-as-library -target "$(uname -m)-apple-macos14.0" Sources/*.swift -o build/PRStatus

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp build/PRStatus "$APP/Contents/MacOS/PRStatus"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>               <string>PR Status</string>
    <key>CFBundleDisplayName</key>        <string>PR Status</string>
    <key>CFBundleIdentifier</key>         <string>com.local.prstatus</string>
    <key>CFBundleVersion</key>            <string>1</string>
    <key>CFBundleShortVersionString</key> <string>1.0</string>
    <key>CFBundlePackageType</key>        <string>APPL</string>
    <key>CFBundleExecutable</key>         <string>PRStatus</string>
    <key>LSMinimumSystemVersion</key>     <string>14.0</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"
echo "Built $(pwd)/$APP"
