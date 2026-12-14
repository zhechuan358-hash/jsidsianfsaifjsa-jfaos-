import AppKit

// File reads run off the UI thread; persistence and acknowledgment stay ordered.
final class BrowserInbox {
    private let directory: URL
    private let receive: (BrowserCapture) -> BrowserReply
    private let queue = DispatchQueue(label: "local.flowcloud.browser-inbox", qos: .userInitiated)
    private var reading = false
    private var again = false
    private var observer: NSObjectProtocol?
    init(directory: URL = BrowserBridge.inbox, receive: @escaping (BrowserCapture) -> BrowserReply) {
        self.directory = directory
        self.receive = receive
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        observer = DistributedNotificationCenter.default().addObserver(forName: Notification.Name(BrowserBridge.notification), object: nil, queue: .main) { [weak self] _ in self?.scan() }
        scan()
    }
    deinit { if let observer { DistributedNotificationCenter.default().removeObserver(observer) } }
    func scan() {
        guard !reading else { again = true; return }
        reading = true
        let directory = directory
        queue.async {
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])) ?? []
            let requests = files.filter { $0.pathExtension == "json" }.prefix(200).compactMap { file -> (URL, BrowserCapture)? in
                guard let info = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
                      info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? Int.max) <= 65536,
                      let data = try? Data(contentsOf: file), let capture = try? JSONDecoder().decode(BrowserCapture.self, from: data),
                      capture.valid, UUID(uuidString: file.deletingPathExtension().lastPathComponent) == capture.id else { return nil }
                return (file, capture)
            }
            DispatchQueue.main.async {
                for (file, capture) in requests {
                    let reply = self.receive(capture)
                    do {
                        try JSONEncoder().encode(reply).write(to: file.deletingPathExtension().appendingPathExtension("reply"), options: .atomic)
                        try FileManager.default.removeItem(at: file)
                    } catch { /* Keep the request for a later retry if acknowledgment fails. */ }
                }
                self.reading = false
                if self.again { self.again = false; self.scan() }
            }
        }
    }
}
