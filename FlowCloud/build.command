#!/bin/bash
set -eu
cd "$(dirname "$0")"
bundle=$(mktemp -d /tmp/flowcloud-build.XXXXXX)/FlowCloud.app
dir="$bundle/Contents"
mkdir -p "$dir/MacOS"
mkdir -p "$dir/Resources"
conversion_modules="$HOME/Library/Application Support/FlowCloud/ConversionPython"
[[ -d "$conversion_modules/pdf2docx" ]] || { echo "请先运行：bash OfficeConversion/prepare.command"; exit 1; }
ditto "$conversion_modules" "$dir/Resources/ConversionPython"
cp OfficeConversion/worker.py "$dir/Resources/OfficeConversion.py"
swiftc -module-cache-path "/tmp/flowModules" -O main.swift ConversionEngine.swift Conversion.swift Favorites.swift Aesthetics.swift DropWell.swift PanelTheme.swift TaskReports.swift BrowserCapture.swift BrowserInbox.swift LiquidSurface.swift DeviceConnections.swift DevicePresentation.swift ActivityGlyph.swift ThinScrollBar.swift FluidTabs.swift HoverContext.swift LiveActivities.swift -o "$dir/MacOS/FlowCloud"
swiftc -module-cache-path "/tmp/flowModules" -O BrowserCapture.swift BrowserHost/main.swift -o "$dir/Resources/FlowCloudBrowserHost"
cat > "$dir/Info.plist" <<'END'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.flowcloud</string>
<key>CFBundleExecutable</key><string>FlowCloud</string>
<key>CFBundleName</key><string>FlowCloud</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSBluetoothAlwaysUsageDescription</key><string>在流体云中显示已连接蓝牙设备的状态。</string>
<key>NSAppleEventsUsageDescription</key><string>读取 Apple Music 和 Spotify 的真实播放状态。</string>
</dict></plist>
END
codesign --force --sign - "$bundle"
mkdir -p Release
if [[ -d Release/FlowCloud.app ]]; then mv Release/FlowCloud.app "$(dirname "$bundle")/Previous.app"; fi
ditto "$bundle" Release/FlowCloud.app
codesign --verify --deep --strict Release/FlowCloud.app
if [[ ${BUILD_ONLY:-0} == 1 ]]; then exit 0; fi
open Release/FlowCloud.app || exec "$dir/MacOS/FlowCloud"
