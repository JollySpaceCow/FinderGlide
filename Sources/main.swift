import Cocoa

// Finder Glider: a small background app that moves every new Finder window to the size and
// place you choose, with a smooth glide. Settings: click the menu bar icon > Settings.

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let showSettingsNotification = Notification.Name("local.finderglider.showSettings")

    private let agent = FinderAgent()
    private lazy var settingsController = SettingsController(agent: agent)
    private lazy var menuBar = MenuBarController(agent: agent)

    func applicationDidFinishLaunching(_ notification: Notification) {
        writeDefaultConfigIfMissing()
        logLine("Finder Glider started")
        agent.startWhenTrusted()

        menuBar.onOpenSettings = { [weak self] in self?.settingsController.show() }
        settingsController.onIconPreferenceChanged = { [weak self] show in
            if show { self?.menuBar.install() } else { self?.menuBar.remove() }
        }
        if loadSettings().showMenuBarIcon {
            menuBar.install()
        }

        // A second copy of the app (for example you opened it again from the Applications folder) asks this one to show its settings.
        DistributedNotificationCenter.default().addObserver(forName: AppDelegate.showSettingsNotification,
                                                            object: nil,
                                                            queue: .main) { [weak self] _ in
            self?.settingsController.show()
        }

        if CommandLine.arguments.contains("--settings") {
            settingsController.show()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsController.show()
        return true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        return true
    }
}

if !acquireSingleInstanceLock() {
    // Already running: just ask that copy to show its settings, then step aside.
    DistributedNotificationCenter.default().postNotificationName(AppDelegate.showSettingsNotification,
                                                                 object: nil,
                                                                 userInfo: nil,
                                                                 deliverImmediately: true)
    exit(0)
}

let finderGliderApp = NSApplication.shared
finderGliderApp.setActivationPolicy(.accessory)
let finderGliderDelegate = AppDelegate()
finderGliderApp.delegate = finderGliderDelegate
finderGliderApp.run()
