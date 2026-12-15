import AppKit

enum HoverPolicy {
    static func trigger(_ point: CGPoint, frame: CGRect) -> Bool { frame.contains(point) }
    static func bridge(_ point: CGPoint, frame: CGRect, expanded: Bool) -> Bool {
        expanded && point.x >= frame.minX && point.x <= frame.maxX && point.y < frame.minY && point.y >= frame.minY - 8
    }
    static func browser(_ identifier: String?) -> Bool {
        guard let id = identifier?.lowercased() else { return false }
        return ["com.apple.safari", "com.apple.safaritechnologypreview", "com.google.chrome", "com.google.chrome.canary", "com.microsoft.edgemac", "org.mozilla.firefox", "company.thebrowser.browser", "com.brave.browser", "com.operasoftware.opera", "com.vivaldi.vivaldi", "app.zen-browser.zen"].contains(id)
            || id.hasPrefix("com.google.chrome.app.")
    }
    static func overview(layer: Int, width: CGFloat, height: CGFloat, screen: CGSize) -> Bool {
        layer == 18 && screen.width > 0 && screen.height > 0 && width >= screen.width * 0.8 && height >= screen.height * 0.7
    }
}

final class HoverContext {
    private(set) var overview = false
    private var reading = false
    private let queue = DispatchQueue(label: "local.flowcloud.hover-context", qos: .userInitiated)
    var browser = HoverPolicy.browser(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    var allowed: Bool { !overview }
    func refresh() {
        browser = HoverPolicy.browser(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        guard !reading else { return }
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { overview = false; return }
        let pid = Int(dock.processIdentifier), screens = NSScreen.screens.map { $0.frame.size }
        reading = true
        queue.async {
            let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
            // Match Dock by PID: its display name is localized on Chinese macOS.
            let active = windows?.contains { window in
                guard (window[kCGWindowOwnerPID as String] as? Int) == pid,
                      let layer = window[kCGWindowLayer as String] as? Int,
                      let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                      let width = bounds["Width"], let height = bounds["Height"] else { return false }
                return screens.contains { HoverPolicy.overview(layer: layer, width: width, height: height, screen: $0) }
            }
            DispatchQueue.main.async {
                self.reading = false
                if let active { self.overview = active }
            }
        }
    }
}
