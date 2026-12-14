import AppKit

enum HoverPolicy {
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
    var browser = HoverPolicy.browser(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    var allowed: Bool { !browser && !overview }
    func refresh() {
        browser = HoverPolicy.browser(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
              let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else { return }
        // Match Dock by PID: its display name is localized on Chinese macOS.
        overview = windows.contains { window in
            guard (window[kCGWindowOwnerPID as String] as? Int) == Int(dock.processIdentifier),
                  let layer = window[kCGWindowLayer as String] as? Int,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  let width = bounds["Width"], let height = bounds["Height"] else { return false }
            return NSScreen.screens.contains { HoverPolicy.overview(layer: layer, width: width, height: height, screen: $0.frame.size) }
        }
    }
}
