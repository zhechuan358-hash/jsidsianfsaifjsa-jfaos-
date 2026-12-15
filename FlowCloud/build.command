#!/bin/bash
set -eu
cd "$(dirname "$0")"
source version.env
[[ "$APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$APP_BUILD" =~ ^[1-9][0-9]{0,3}$ ]] || { echo "应用版本或构建号无效。"; exit 1; }
sparkle=$(bash Sparkle/prepare.command)
bundle=$(mktemp -d /tmp/flowcloud-build.XXXXXX)/FlowCloud.app
dir="$bundle/Contents"
mkdir -p "$dir/MacOS"
mkdir -p "$dir/Resources"
mkdir -p "$dir/Frameworks"
ditto "$sparkle/Sparkle.framework" "$dir/Frameworks/Sparkle.framework"
conversion_modules="$HOME/Library/Application Support/FlowCloud/ConversionPython"
[[ -d "$conversion_modules/pdf2docx" ]] || { echo "请先运行：bash OfficeConversion/prepare.command"; exit 1; }
[[ -d "$conversion_modules/PIL" ]] || { echo "请先运行：bash OfficeConversion/prepare.command"; exit 1; }
ditto "$conversion_modules" "$dir/Resources/ConversionPython"
cp OfficeConversion/worker.py "$dir/Resources/OfficeConversion.py"
cp OfficeConversion/compress.py "$dir/Resources/Compression.py"
swiftc -module-cache-path "/tmp/flowModules" -O -F "$sparkle" -framework Sparkle -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' main.swift AppUpdater.swift ScreenRecorder.swift ConversionEngine.swift CompressionEngine.swift Conversion.swift DownloadShelf.swift Favorites.swift Aesthetics.swift DropWell.swift PanelTheme.swift TaskReports.swift ClientTasks.swift BrowserCapture.swift BrowserInbox.swift LiquidSurface.swift DeviceConnections.swift DevicePresentation.swift ActivityGlyph.swift ThinScrollBar.swift FluidTabs.swift HoverContext.swift LiveActivities.swift -o "$dir/MacOS/FlowCloud"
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
<key>SUFeedURL</key><string>https://github.com/zhechuan358-hash/jsidsianfsaifjsa-jfaos-/releases/latest/download/appcast.xml</string>
<key>SUPublicEDKey</key><string>Ly+TQLq5KDiISxAPY+s06RX6cWAxngyhsxRVt9Kjvmo=</string>
<key>SUEnableAutomaticChecks</key><true/>
<key>SUAutomaticallyUpdate</key><true/>
<key>SUAllowsAutomaticUpdates</key><true/>
<key>SUScheduledCheckInterval</key><integer>3600</integer>
<key>SUVerifyUpdateBeforeExtraction</key><true/>
<key>SUAllowsPackageUpdates</key><false/>
</dict></plist>
END
/usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string $APP_VERSION" "$dir/Info.plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleVersion string $APP_BUILD" "$dir/Info.plist"
bash Sparkle/sign.command "$bundle" "${CODESIGN_IDENTITY:--}"
mkdir -p Release
if [[ -d Release/FlowCloud.app ]]; then mv Release/FlowCloud.app "$(dirname "$bundle")/Previous.app"; fi
ditto "$bundle" Release/FlowCloud.app
codesign --verify --deep --strict Release/FlowCloud.app
if [[ ${BUILD_ONLY:-0} == 1 ]]; then exit 0; fi
open Release/FlowCloud.app || exec "$dir/MacOS/FlowCloud"
