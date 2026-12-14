#!/bin/bash
set -eu
cd "$(dirname "$0")"
dir=Release/FlowCloud.app/Contents
mkdir -p "$dir/MacOS"
mkdir -p "$dir/Resources"
conversion_modules="$HOME/Library/Application Support/FlowCloud/ConversionPython"
[[ -d "$conversion_modules/pdf2docx" ]] || { echo "请先运行：bash OfficeConversion/prepare.command"; exit 1; }
ditto "$conversion_modules" "$dir/Resources/ConversionPython"
cp OfficeConversion/worker.py "$dir/Resources/OfficeConversion.py"
swiftc -module-cache-path "/tmp/flowModules" -O main.swift ConversionEngine.swift Conversion.swift Favorites.swift Aesthetics.swift PanelTheme.swift TaskReports.swift BrowserCapture.swift BrowserInbox.swift LiquidSurface.swift DeviceConnections.swift DevicePresentation.swift ActivityGlyph.swift ThinScrollBar.swift FluidTabs.swift HoverContext.swift -o "$dir/MacOS/FlowCloud"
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
</dict></plist>
END
codesign --force --sign - Release/FlowCloud.app
if [[ ${BUILD_ONLY:-0} == 1 ]]; then exit 0; fi
open Release/FlowCloud.app || exec "$dir/MacOS/FlowCloud"
