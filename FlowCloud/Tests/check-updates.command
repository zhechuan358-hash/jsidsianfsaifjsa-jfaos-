#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
temporary=$(mktemp -d)
trap 'rm -rf "$temporary"' EXIT
sparkle=$(bash Sparkle/prepare.command)
app="$temporary/UpdateTest.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$temporary/archives"
cp Release/FlowCloud.app/Contents/Info.plist "$app/Contents/Info.plist"
ditto "$sparkle/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
identifier="local.flowcloud.update-test.$(uuidgen)"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $identifier" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable UpdateTest' "$app/Contents/Info.plist"
# Only this fixture permits a local HTTP feed. Production keeps HTTPS.
/usr/libexec/PlistBuddy -c 'Add :NSAppTransportSecurity dict' "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Add :NSAppTransportSecurity:NSAllowsArbitraryLoads bool true' "$app/Contents/Info.plist"
cat > "$temporary/main.swift" <<'SWIFT'
import AppKit
import Sparkle
import CryptoKit

@MainActor
final class Discovery: NSObject, SPUUpdaterDelegate {
    var found = false
    func feedURLString(for updater: SPUUpdater) -> String? { CommandLine.arguments[2] }
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        precondition(item.versionString == "2")
        found = true
    }
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        fputs("更新发现失败：\(error)\n", stderr)
        exit(1)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    if CommandLine.arguments[1] == "discovery" {
        UserDefaults.standard.set(false, forKey: "SUEnableAutomaticChecks")
        defer { UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!) }
        let delegate = Discovery()
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: delegate, userDriverDelegate: nil)
        controller.updater.checkForUpdateInformation()
        let deadline = Date().addingTimeInterval(10)
        while !delegate.found && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        precondition(delegate.found, "Sparkle 未发现较新的隔离版本")
        print("Sparkle 实际读取订阅并发现较新的版本通过。")
        return
    }
    let menu = NSMenu()
    let owner = AppUpdater()
    owner.addMenuItems(to: menu)
    precondition(menu.items.map(\.title) == ["检查更新…", "自动更新"])
    let controller = menu.items[0].target as! SPUStandardUpdaterController
    if CommandLine.arguments[1] == "defaults" {
        precondition(controller.updater.automaticallyChecksForUpdates && controller.updater.automaticallyDownloadsUpdates)
        precondition(menu.items[0].action == #selector(SPUStandardUpdaterController.checkForUpdates(_:)))
        precondition(owner.validateMenuItem(menu.items[1]) && menu.items[1].state == .on)
        menu.performActionForItem(at: 1)
        precondition(!controller.updater.automaticallyChecksForUpdates && !controller.updater.automaticallyDownloadsUpdates)
        precondition(owner.validateMenuItem(menu.items[1]) && menu.items[1].state == .off)
    } else {
        precondition(!controller.updater.automaticallyChecksForUpdates && !controller.updater.automaticallyDownloadsUpdates)
        menu.performActionForItem(at: 1)
        precondition(controller.updater.automaticallyChecksForUpdates && controller.updater.automaticallyDownloadsUpdates)
        menu.performActionForItem(at: 1)
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
    }
    print("更新默认值、菜单入口、关闭/开启与跨进程设置保存通过。")
}
SWIFT
swiftc -module-cache-path /tmp/flowModules -F "$sparkle" -framework Sparkle -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' AppUpdater.swift "$temporary/main.swift" -o "$app/Contents/MacOS/UpdateTest"
codesign --force --sign - "$app"
"$app/Contents/MacOS/UpdateTest" defaults
"$app/Contents/MacOS/UpdateTest" persisted
cat > "$temporary/key.swift" <<'SWIFT'
import Foundation
import CryptoKit
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.base64EncodedString().write(toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8)
print(key.publicKey.rawRepresentation.base64EncodedString())
SWIFT
swiftc "$temporary/key.swift" -o "$temporary/key"
public_key=$("$temporary/key" "$temporary/test.key")
/usr/libexec/PlistBuddy -c "Set :SUPublicEDKey $public_key" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleVersion 2' "$app/Contents/Info.plist"
cp "$app/Contents/Info.plist" "$temporary/update.plist"
codesign --force --sign - "$app"
archive="$temporary/archives/UpdateTest.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$archive"
"$sparkle/bin/generate_appcast" --ed-key-file "$temporary/test.key" --download-url-prefix 'https://example.com/updates/' --maximum-deltas 0 -o "$temporary/archives/appcast.xml" "$temporary/archives"
swiftc ../scripts/verify_update.swift -o "$temporary/verify-update"
/usr/bin/python3 ../scripts/validate_appcast.py "$temporary/archives/appcast.xml" "$archive" "$temporary/update.plist" "$temporary/verify-update" 'https://example.com/updates/UpdateTest.zip'
/usr/libexec/PlistBuddy -c 'Set :CFBundleVersion 1' "$app/Contents/Info.plist"
codesign --force --sign - "$app"
/usr/bin/python3 - "$temporary/archives" "$app/Contents/MacOS/UpdateTest" <<'PYTHON'
import functools
import http.server
import subprocess
import sys
import threading

server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(http.server.SimpleHTTPRequestHandler, directory=sys.argv[1]))
threading.Thread(target=server.serve_forever, daemon=True).start()
try:
    subprocess.run([sys.argv[2], "discovery", "http://127.0.0.1:{}/appcast.xml".format(server.server_port)], check=True, timeout=15)
finally:
    server.shutdown()
    server.server_close()
PYTHON
signature=$("$sparkle/bin/sign_update" --ed-key-file "$temporary/test.key" -p "$archive")
printf 'tampered' >> "$archive"
if "$temporary/verify-update" "$archive" "$public_key" "$signature"; then
    echo "错误：篡改的更新包未被拒绝。" >&2
    exit 1
fi
echo "更新包生成、版本/大小/系统校验、Ed25519 签名和篡改拒绝通过。"
