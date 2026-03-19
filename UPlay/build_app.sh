#!/bin/bash

# Exit on error
set -e

echo "Building UPlay..."
swift build -c release

BIN_PATH=".build/release/UPlay"
APP_NAME="UPlay.app"
APP_DIR="$APP_NAME/Contents/MacOS"

echo "Creating App Bundle..."
rm -rf "$APP_NAME"
mkdir -p "$APP_DIR"
cp "$BIN_PATH" "$APP_DIR/UPlay"

# Create Info.plist
cat > "$APP_NAME/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>UPlay</string>
    <key>CFBundleIdentifier</key>
    <string>com.ducpham.UPlay</string>
    <key>CFBundleName</key>
    <string>UPlay</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>UIBackgroundModes</key>
    <array>
        <string>audio</string>
    </array>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
</dict>
</plist>
EOF

echo "Done! The app bundle is at $APP_NAME."
echo "You can run it with: open $APP_NAME"
