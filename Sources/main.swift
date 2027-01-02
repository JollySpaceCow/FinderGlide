import Cocoa

// Finder Glider: a small background app that moves every new Finder window to the size and
// place you choose, with a smooth glide. Settings: click the menu bar icon > Settings.

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let showSettingsNotification = Notification.Name("local.finderglider.showSettings")

    private let agent = FinderAgent()
    private lazy var settingsController = SettingsController(agent: agent)
    private lazy var menuBar = MenuBarController(agent: agent)

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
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

    /// Populates the hidden application menu so standard shortcuts (Cmd+W, Cmd+Q, Cmd+M, Edit) work in Settings.
    private func installMainMenu() {
        let mainMenu = NSMenu()
        func addMenu(_ title: String, build: (NSMenu) -> Void) {
            let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: title)
            build(submenu)
            root.submenu = submenu
            mainMenu.addItem(root)
        }

        addMenu("Finder Glider") { menu in
            let hideItem = NSMenuItem(title: "Hide Finder Glider",
                                      action: #selector(NSApplication.hide(_:)),
                                      keyEquivalent: "h")
            hideItem.target = NSApplication.shared
            menu.addItem(hideItem)
            menu.addItem(NSMenuItem.separator())
            let quitItem = NSMenuItem(title: "Quit Finder Glider",
                                      action: #selector(NSApplication.terminate(_:)),
                                      keyEquivalent: "q")
            quitItem.target = NSApplication.shared
            menu.addItem(quitItem)
        }

        addMenu("File") { menu in
            menu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        }

        addMenu("Edit") { menu in
            menu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
            let redo = menu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
            redo.keyEquivalentModifierMask = [.command, .shift]
            menu.addItem(NSMenuItem.separator())
            menu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
            menu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            menu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        }

        addMenu("Window") { menu in
            menu.addItem(withTitle: "Minimise", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        }

        NSApplication.shared.mainMenu = mainMenu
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
