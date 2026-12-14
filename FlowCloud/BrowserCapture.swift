import Foundation

struct BrowserCapture: Codable {
    let id: UUID
    let url: String
    let title: String
    let summary: String
    let author: String
    var kind: String? = nil
    var image: String? = nil
    var valid: Bool {
        guard kind == nil || kind == "web" || kind == "image" else { return false }
        if kind == "image" {
            guard let image, image.utf8.count <= 4096, let u = URLComponents(string: image),
                  ["https", "http"].contains(u.scheme?.lowercased() ?? ""), u.host != nil,
                  u.user == nil, u.password == nil else { return false }
        }
        guard url.utf8.count <= 4096, title.count <= 240, summary.count <= 8000, author.count <= 120,
              let link = URLComponents(string: url), ["https", "http"].contains(link.scheme?.lowercased() ?? ""),
              let host = link.host, !host.isEmpty, link.user == nil, link.password == nil else { return false }
        return !url.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
}

struct BrowserReply: Codable {
    let ok: Bool
    let error: String
    init(ok: Bool, error: String = "") { self.ok = ok; self.error = error }
}

enum BrowserBridge {
    static let notification = "local.flowcloud.browser-capture"
    static let inbox = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/FlowCloud/browser-inbox")
}
