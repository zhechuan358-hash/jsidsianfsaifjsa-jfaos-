#!/bin/bash
set -euo pipefail
app=${1:?需要应用包路径}
identity=${2:--}
flags=(--force --sign "$identity")
if [[ "$identity" != - ]]; then flags+=(--options runtime --timestamp); fi
framework="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
# Keep Sparkle's helper entitlements and sign nested code before its container.
for helper in "$framework/XPCServices/Downloader.xpc" "$framework/XPCServices/Installer.xpc" \
              "$framework/Autoupdate" "$framework/Updater.app"; do
    codesign "${flags[@]}" --preserve-metadata=entitlements "$helper"
done
codesign "${flags[@]}" "$app/Contents/Frameworks/Sparkle.framework"
while IFS= read -r -d '' library; do
    codesign "${flags[@]}" "$library"
done < <(find "$app/Contents/Resources/ConversionPython" -type f \( -name '*.so' -o -name '*.dylib' \) -print0)
codesign "${flags[@]}" "$app/Contents/Resources/FlowCloudBrowserHost"
codesign "${flags[@]}" --entitlements "$(dirname "$0")/FlowCloud.entitlements" "$app"
codesign --verify --deep --strict "$app"
