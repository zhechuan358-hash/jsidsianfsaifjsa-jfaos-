import AppKit
import Sparkle

@MainActor
final class AppUpdater: NSObject, NSMenuItemValidation {
    private let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    func addMenuItems(to menu: NSMenu) {
        menu.addItem(withTitle: "检查更新…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "").target = controller
        menu.addItem(withTitle: "自动更新", action: #selector(toggleAutomaticUpdates(_:)), keyEquivalent: "").target = self
    }

    @objc private func toggleAutomaticUpdates(_ sender: NSMenuItem) {
        let enabled = !(controller.updater.automaticallyChecksForUpdates && controller.updater.automaticallyDownloadsUpdates)
        controller.updater.automaticallyDownloadsUpdates = enabled
        controller.updater.automaticallyChecksForUpdates = enabled
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.state = controller.updater.automaticallyChecksForUpdates && controller.updater.automaticallyDownloadsUpdates ? .on : .off
        return true
    }
}
