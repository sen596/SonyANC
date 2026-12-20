import Cocoa
import SonyANCCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MenuBarManager.shared.setupMenuBar()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MenuBarManager.shared.openSettingsWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        MenuBarManager.shared.cleanup()
        SonyHeadphonesController.shared.disconnect()
    }
}
