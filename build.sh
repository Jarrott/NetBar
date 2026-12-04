#!/bin/bash
# 编译并打包成 NetBar.app
set -euo pipefail
cd "$(dirname "$0")"

APP=build/NetBar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# 应用图标（只在第一次或删除后生成）
if [ ! -f build/AppIcon.icns ]; then
    rm -rf build/AppIcon.iconset
    swift tools/make_icon.swift build/AppIcon.iconset >/dev/null
    iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

swiftc -O -swift-version 5 \
    -target "$(uname -m)-apple-macos13.0" \
    -framework Cocoa -framework SwiftUI -framework Network \
    -framework SystemConfiguration -framework ServiceManagement \
    Sources/*.swift -o "$APP/Contents/MacOS/NetBar"

cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

echo "✅ 已生成 $(pwd)/$APP"
echo "运行：open $APP"
echo "安装：cp -R $APP /Applications/"
