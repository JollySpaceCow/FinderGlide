import Cocoa

// Core-only entry point: the glider with no settings window. install.sh uses this automatically
// if the full version fails to build, so you always end up with a working glider.

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let agent = FinderAgent()

    func applicationDidFinishLaunching(_ notification: Notification) {
        writeDefaultConfigIfMissing()
        logLine("Finder Glider started (core only: no settings window in this build)")
        agent.startWhenTrusted()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        return true
    }
}

if !acquireSingleInstanceLock() {
    exit(0)
}

let finderGliderApp = NSApplication.shared
finderGliderApp.setActivationPolicy(.accessory)
let finderGliderDelegate = AppDelegate()
finderGliderApp.delegate = finderGliderDelegate
finderGliderApp.run()
