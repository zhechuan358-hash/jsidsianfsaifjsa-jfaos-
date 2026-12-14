#!/bin/bash
set -eu
cd "$(dirname "$0")"
dir=Release/FlowCloud.app/Contents
mkdir -p "$dir/MacOS"
swiftc -module-cache-path "/tmp/flowModules" -O main.swift Favorites.swift LiquidSurface.swift DeviceConnections.swift ActivityGlyph.swift ThinScrollBar.swift FluidTabs.swift HoverContext.swift -o "$dir/MacOS/FlowCloud"
cat > "$dir/Info.plist" <<'END'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.flowcloud</string>
<key>CFBundleExecutable</key><string>FlowCloud</string>
<key>CFBundleName</key><string>FlowCloud</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSBluetoothAlwaysUsageDescription</key><string>在流体云中显示已连接蓝牙设备的状态。</string>
</dict></plist>
END
codesign --force --sign - Release/FlowCloud.app
if [[ ${BUILD_ONLY:-0} == 1 ]]; then exit 0; fi
open Release/FlowCloud.app || exec "$dir/MacOS/FlowCloud"
