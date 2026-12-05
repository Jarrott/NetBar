#!/bin/bash
# 用示例数据重新生成 docs/ 下的截图
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos13.0" \
    -framework Cocoa -framework SwiftUI \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker Info.plist \
    Sources/Lookup.swift Sources/UI.swift Sources/KillSwitch.swift Sources/Updater.swift Sources/WebRTC.swift Sources/Detail.swift Sources/DetailView.swift tools/screenshots.swift -o build/screenshots
build/screenshots docs
