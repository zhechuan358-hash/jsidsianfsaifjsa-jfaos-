#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
app="$PWD/FlowCloud/Release/FlowCloud.app"
tag=${1:?需要发布标签}
output=${2:?需要输出目录}
: "${SPARKLE_PRIVATE_KEY:?缺少 Sparkle 更新签名密钥}"
: "${APPLE_API_KEY_P8:?缺少 Apple 公证 API 密钥}"
: "${APPLE_API_KEY_ID:?缺少 Apple 公证 API Key ID}"
: "${APPLE_API_ISSUER_ID:?缺少 Apple 公证 Issuer ID}"
[[ "${CODESIGN_IDENTITY:-}" == 'Developer ID Application:'* ]] || { echo "正式发布必须使用 Developer ID Application 签名。"; exit 1; }
codesign --verify --deep --strict "$app"
mkdir -p "$output"
output=$(cd "$output" && pwd)
[[ -z "$(ls -A "$output")" ]] || { echo "发布输出目录必须为空。"; exit 1; }
temporary=$(mktemp -d)
trap 'rm -rf "$temporary"' EXIT
printf '%s' "$APPLE_API_KEY_P8" > "$temporary/AuthKey.p8"
printf '%s' "$SPARKLE_PRIVATE_KEY" > "$temporary/sparkle.key"
ditto -c -k --sequesterRsrc --keepParent "$app" "$temporary/notarization.zip"
xcrun notarytool submit "$temporary/notarization.zip" --key "$temporary/AuthKey.p8" \
    --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER_ID" --wait --timeout 30m --output-format json > "$temporary/notarization.json"
/usr/bin/python3 -c 'import json,sys; result=json.load(open(sys.argv[1])); print("公证状态："+result.get("status","unknown")); sys.exit(0 if result.get("status")=="Accepted" else 1)' "$temporary/notarization.json"
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose "$app"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")
name="FlowCloud-$version-$build"
download="https://github.com/zhechuan358-hash/jsidsianfsaifjsa-jfaos-/releases/download/$tag"
ditto -c -k --sequesterRsrc --keepParent "$app" "$output/$name.zip"
sparkle=$(bash FlowCloud/Sparkle/prepare.command)
"$sparkle/bin/generate_appcast" --ed-key-file "$temporary/sparkle.key" --download-url-prefix "$download/" \
    --maximum-deltas 0 -o "$output/appcast.xml" "$output"
swiftc scripts/verify_update.swift -o "$temporary/verify-update"
/usr/bin/python3 scripts/validate_appcast.py "$output/appcast.xml" "$output/$name.zip" "$app/Contents/Info.plist" "$temporary/verify-update" "$download/$name.zip"
# The updater gets an app-only archive; first-time users also get the installer and extension.
mkdir "$temporary/FlowCloud-install"
ditto "$app" "$temporary/FlowCloud-install/FlowCloud.app"
ditto FlowCloud/BrowserExtension "$temporary/FlowCloud-install/BrowserExtension"
cp FlowCloud/安装网页收藏.command "$temporary/FlowCloud-install/安装网页收藏.command"
chmod +x "$temporary/FlowCloud-install/安装网页收藏.command"
ditto -c -k --sequesterRsrc --keepParent "$temporary/FlowCloud-install" "$output/$name-install.zip"
(cd "$output" && shasum -a 256 ./*.zip > SHA256SUMS)
