#!/bin/bash
# 编译并打包成 NetBar.app（通用二进制：Apple Silicon + Intel），并生成发布用 zip
set -euo pipefail
cd "$(dirname "$0")"

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
APP=build/NetBar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj

# 应用图标（只在第一次或删除后生成）
if [ ! -f build/AppIcon.icns ]; then
    rm -rf build/AppIcon.iconset
    swift tools/make_icon.swift build/AppIcon.iconset >/dev/null
    iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

for ARCH in arm64 x86_64; do
    swiftc -O -swift-version 5 \
        -target "$ARCH-apple-macos13.0" \
        -framework Cocoa -framework SwiftUI -framework Network \
        -framework SystemConfiguration -framework ServiceManagement \
        Sources/*.swift -o "build/obj/NetBar-$ARCH"
done
lipo -create build/obj/NetBar-arm64 build/obj/NetBar-x86_64 -output "$APP/Contents/MacOS/NetBar"

cp Info.plist "$APP/Contents/Info.plist"
install -m 755 Resources/netbar-pf.sh Resources/install-helper.sh "$APP/Contents/Resources/"
codesign --force --sign - "$APP"

ZIP="build/NetBar-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

echo "✅ 已生成 $(pwd)/$APP（$(lipo -archs "$APP/Contents/MacOS/NetBar")）"
echo "📦 发布包 $(pwd)/$ZIP"
echo "运行：open $APP"
echo "安装：cp -R $APP /Applications/"
