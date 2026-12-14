import AppKit

func read(_ count: Int) throws -> Data {
    var data = Data()
    while data.count < count {
        guard let part = try FileHandle.standardInput.read(upToCount: count - data.count), !part.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        data.append(part)
    }
    return data
}
func respond(_ reply: BrowserReply) {
    guard let data = try? JSONEncoder().encode(reply) else { return }
    var size = UInt32(data.count).littleEndian
    FileHandle.standardOutput.write(withUnsafeBytes(of: &size) { Data($0) })
    FileHandle.standardOutput.write(data)
}
if CommandLine.arguments.dropFirst().first == "--register" {
    let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
    let manifest: [String: Any] = ["name": "local.flowcloud.favorites", "description": "FlowCloud local favorites", "path": executable,
                                 "type": "stdio", "allowed_origins": ["chrome-extension://pieioakfdegcfjchliobnckgjbemahji/"]]
    do {
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        for browser in ["Google/Chrome", "Microsoft Edge"] {
            let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/" + browser + "/NativeMessagingHosts")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent("local.flowcloud.favorites.json"), options: .atomic)
        }
        print("已注册 Chrome / Edge 的本机收藏通道")
        exit(0)
    } catch { fputs("注册失败，请检查当前用户目录的写入权限\n", stderr); exit(1) }
}
do {
    let header = try read(4)
    let count = header.enumerated().reduce(0) { $0 | (Int($1.element) << (8 * $1.offset)) }
    guard (1...65536).contains(count) else { throw CocoaError(.fileReadTooLarge) }
    let data = try read(count)
    if (try? JSONSerialization.jsonObject(with: data) as? [String: String])?["command"] == "ping" {
        respond(BrowserReply(ok: true))
        exit(0)
    }
    let capture = try JSONDecoder().decode(BrowserCapture.self, from: data)
    guard capture.valid else { throw CocoaError(.fileReadCorruptFile) }
    let directory = BrowserBridge.inbox
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let file = directory.appendingPathComponent(capture.id.uuidString).appendingPathExtension("json")
    let receipt = file.deletingPathExtension().appendingPathExtension("reply")
    try data.write(to: file, options: .atomic)
    if NSRunningApplication.runningApplications(withBundleIdentifier: "local.flowcloud").isEmpty {
        let app = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        if app.pathExtension == "app" { NSWorkspace.shared.open(app) }
    }
    DistributedNotificationCenter.default().postNotificationName(Notification.Name(BrowserBridge.notification), object: nil, userInfo: nil, deliverImmediately: true)
    let deadline = Date().addingTimeInterval(5)
    var reply: BrowserReply?
    while Date() < deadline {
        if let data = try? Data(contentsOf: receipt), let result = try? JSONDecoder().decode(BrowserReply.self, from: data) {
            reply = result
            try? FileManager.default.removeItem(at: receipt)
            break
        }
        Thread.sleep(forTimeInterval: 0.025)
    }
    respond(reply ?? BrowserReply(ok: false, error: "流体云未响应，请打开应用后重试"))
} catch { respond(BrowserReply(ok: false, error: "无法接收收藏，请检查链接或本机存储权限")) }
