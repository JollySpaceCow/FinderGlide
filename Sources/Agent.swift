import Cocoa
import ApplicationServices
import DiskArbitration

// Agent.swift
// ---------------------------------------------------------------------------
// The part that talks to macOS: watches Finder through the Accessibility API
// and glides each new Finder window into place. All decisions about *where*
// come from Placement.swift.
// ---------------------------------------------------------------------------

// MARK: - Paths, logging, settings

let finderGliderSupportDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/FinderGlider", isDirectory: true)
let finderGliderConfigURL: URL = finderGliderSupportDirectory.appendingPathComponent("config.json")

/// Writes a timestamped line to stderr (launchd sends that to ~/Library/Logs/FinderGlider.log). 24-hour clock.
func logLine(_ message: String) {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let line = "\(formatter.string(from: Date()))  \(message)\n"
    FileHandle.standardError.write(Data(line.utf8))
}

/// Read fresh for every window, so edits to config.json apply straight away.
func loadConfig() -> GlideConfig {
    guard let data = try? Data(contentsOf: finderGliderConfigURL) else {
        return GlideConfig()
    }
    guard let config = GlideConfig.parse(data) else {
        logLine("config.json is not valid JSON, so the built-in defaults are in use until it is fixed")
        return GlideConfig()
    }
    return config
}

/// The settings the glider uses right now: the shared options plus the active layout.
func loadSettings() -> GlideSettings {
    return loadConfig().effective
}

func writeDefaultConfigIfMissing() {
    let manager = FileManager.default
    if manager.fileExists(atPath: finderGliderConfigURL.path) { return }
    do {
        try manager.createDirectory(at: finderGliderSupportDirectory, withIntermediateDirectories: true)
        try GlideConfig.defaultJSON.write(to: finderGliderConfigURL, atomically: true, encoding: .utf8)
        logLine("Wrote default settings to \(finderGliderConfigURL.path)")
    } catch {
        logLine("Could not write the default config: \(error.localizedDescription)")
    }
}

/// Writes the config to config.json. Returns false (and logs why) if that failed.
@discardableResult
func saveConfig(_ config: GlideConfig) -> Bool {
    do {
        try FileManager.default.createDirectory(at: finderGliderSupportDirectory, withIntermediateDirectories: true)
        try config.jsonString().write(to: finderGliderConfigURL, atomically: true, encoding: .utf8)
        return true
    } catch {
        logLine("Could not save settings: \(error.localizedDescription)")
        return false
    }
}

/// Every screen's full frame and usable frame (minus menu bar and Dock), in Accessibility coordinates.
func screenGeometry() -> (full: [CGRect], visible: [CGRect]) {
    let screens = NSScreen.screens
    guard let primary = screens.first else { return ([], []) }
    let primaryHeight = primary.frame.height
    let full = screens.map { ScreenSpace.toAccessibility($0.frame, primaryScreenHeight: primaryHeight) }
    let visible = screens.map { ScreenSpace.toAccessibility($0.visibleFrame, primaryScreenHeight: primaryHeight) }
    return (full, visible)
}

/// Only one Finder Glider may run at a time. The lock is held for as long as the process lives.
func acquireSingleInstanceLock() -> Bool {
    try? FileManager.default.createDirectory(at: finderGliderSupportDirectory, withIntermediateDirectories: true)
    let path = finderGliderSupportDirectory.appendingPathComponent("instance.lock").path
    let descriptor = open(path, O_CREAT | O_RDWR, 0o644)
    if descriptor < 0 { return true }   // can't take a lock: carry on rather than refuse to run
    return flock(descriptor, LOCK_EX | LOCK_NB) == 0
}

func describe(_ rect: CGRect) -> String {
    return String(format: "%.0f x %.0f at (%.0f, %.0f)",
                  Double(rect.width), Double(rect.height), Double(rect.minX), Double(rect.minY))
}

// MARK: - Accessibility helpers

enum AX {
    static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &result)
        return error == .success ? result : nil
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        return value(element, attribute) as? String
    }

    static func fileURL(_ element: AXUIElement, _ attribute: String) -> URL? {
        guard let raw = value(element, attribute) else { return nil }
        if let url = raw as? URL {
            return url.isFileURL ? url : nil
        }
        if let text = raw as? String {
            if let url = URL(string: text), url.isFileURL { return url }
            if text.hasPrefix("/") { return URL(fileURLWithPath: text) }
        }
        return nil
    }

    /// Resolves the folder or volume URL a Finder window represents, if exposed by Accessibility.
    static func documentURL(of window: AXUIElement) -> URL? {
        if let url = fileURL(window, kAXDocumentAttribute) ?? fileURL(window, kAXURLAttribute) {
            return url
        }
        if let rawProxy = value(window, kAXProxyAttribute), CFGetTypeID(rawProxy) == AXUIElementGetTypeID() {
            return fileURL(rawProxy as! AXUIElement, kAXURLAttribute)
        }
        return nil
    }

    static func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        guard let raw = value(element, attribute), CFGetTypeID(raw) == CFBooleanGetTypeID() else {
            return nil
        }
        return CFBooleanGetValue(raw as! CFBoolean)
    }

    static func pointValue(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
        guard let raw = value(element, attribute), CFGetTypeID(raw) == AXValueGetTypeID() else {
            return nil
        }
        var point = CGPoint.zero
        guard AXValueGetValue(raw as! AXValue, .cgPoint, &point) else { return nil }
        return point
    }

    static func sizeValue(_ element: AXUIElement, _ attribute: String) -> CGSize? {
        guard let raw = value(element, attribute), CFGetTypeID(raw) == AXValueGetTypeID() else {
            return nil
        }
        var size = CGSize.zero
        guard AXValueGetValue(raw as! AXValue, .cgSize, &size) else { return nil }
        return size
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        guard let origin = pointValue(element, kAXPositionAttribute),
              let extent = sizeValue(element, kAXSizeAttribute) else {
            return nil
        }
        return CGRect(origin: origin, size: extent)
    }

    static func isSettable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        let error = AXUIElementIsAttributeSettable(element, attribute as CFString, &settable)
        return error == .success && settable.boolValue
    }

    static func childRoles(of element: AXUIElement) -> [String] {
        let children = (value(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        return children.compactMap { string($0, kAXRoleAttribute) }
    }

    /// Looks for an element with this role below `root`, a few levels deep, giving up after `maxNodes` elements
    /// so a huge window can never make this slow.
    static func containsRole(_ root: AXUIElement, _ role: String, maxDepth: Int, maxNodes: Int = 120) -> Bool {
        var queue: [(element: AXUIElement, depth: Int)] = [(root, 0)]
        var index = 0
        while index < queue.count && index < maxNodes {
            let item = queue[index]
            index += 1
            if item.depth > 0 && string(item.element, kAXRoleAttribute) == role { return true }
            if item.depth < maxDepth {
                let children = (value(item.element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
                for child in children { queue.append((element: child, depth: item.depth + 1)) }
            }
        }
        return false
    }

    static func windows(of application: AXUIElement) -> [AXUIElement] {
        return (value(application, kAXWindowsAttribute) as? [AXUIElement]) ?? []
    }

    @discardableResult
    static func setPosition(_ element: AXUIElement, _ origin: CGPoint) -> AXError {
        var origin = origin
        guard let boxed = AXValueCreate(.cgPoint, &origin) else { return .failure }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, boxed)
    }

    @discardableResult
    static func setSize(_ element: AXUIElement, _ size: CGSize) -> AXError {
        var size = size
        guard let boxed = AXValueCreate(.cgSize, &size) else { return .failure }
        return AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, boxed)
    }

    @discardableResult
    static func setBool(_ element: AXUIElement, _ attribute: String, _ flag: Bool) -> AXError {
        let boxed: AnyObject = NSNumber(value: flag)
        return AXUIElementSetAttributeValue(element, attribute as CFString, boxed)
    }

    /// One animation frame: size, then position. Returns the first error, if any.
    static func setFrameQuickly(_ window: AXUIElement, _ frame: CGRect) -> AXError {
        let sizeError = setSize(window, frame.size)
        let positionError = setPosition(window, frame.origin)
        return sizeError != .success ? sizeError : positionError
    }

    /// The final frame: size, position, size again. macOS can clamp a window's size while it is
    /// still at its old position, so the second size call makes sure it lands exactly.
    static func settleFrame(_ window: AXUIElement, _ frame: CGRect) {
        setSize(window, frame.size)
        setPosition(window, frame.origin)
        setSize(window, frame.size)
    }
}

// MARK: - One animation

/// Glides one window from `from` to `to`. Hands off immediately if the user grabs the window.
final class Glide {
    private let window: AXUIElement
    private let application: AXUIElement
    private let from: CGRect
    private let to: CGRect
    private let seconds: Double
    private let easing: GlideEasing
    private let onFinish: (Glide, Bool) -> Void

    private var timer: Timer?
    private var startedAt = 0.0
    private var sawMouseUp = true
    private var restoreEnhancedUI = false
    private var finished = false

    init(window: AXUIElement,
         application: AXUIElement,
         from: CGRect,
         to: CGRect,
         seconds: Double,
         easing: GlideEasing,
         onFinish: @escaping (Glide, Bool) -> Void) {
        self.window = window
        self.application = application
        self.from = from
        self.to = to
        self.seconds = seconds
        self.easing = easing
        self.onFinish = onFinish
    }

    func start() {
        startedAt = ProcessInfo.processInfo.systemUptime
        // If the click that opened this window is still held down, don't treat it as "the user grabbed the window".
        sawMouseUp = (NSEvent.pressedMouseButtons == 0)

        // With "enhanced user interface" on (VoiceOver and friends) macOS adds its own slow animation to every
        // programmatic move, which fights ours. Switch it off for the length of the glide and put it back after.
        if AX.bool(application, "AXEnhancedUserInterface") == true {
            restoreEnhancedUI = (AX.setBool(application, "AXEnhancedUserInterface", false) == .success)
        }

        let ticker = Timer(timeInterval: 1.0 / 90.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
    }

    private func tick() {
        if finished { return }

        if NSEvent.pressedMouseButtons != 0 {
            if sawMouseUp {
                finish(snapToTarget: false)   // a fresh click: the user wants the window, so hands off
                return
            }
        } else {
            sawMouseUp = true
        }

        let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
        let progress = elapsed / max(seconds, 0.001)
        if progress >= 1 {
            finish(snapToTarget: true)
            return
        }

        let frame = Placement.interpolate(from: from, to: to, progress: easing.apply(progress))
        let error = AX.setFrameQuickly(window, frame)
        if error == .invalidUIElement || error == .apiDisabled {
            finish(snapToTarget: false)       // window closed mid-glide, or permission was pulled
        }
    }

    private func finish(snapToTarget: Bool) {
        if finished { return }
        finished = true
        timer?.invalidate()
        timer = nil
        if snapToTarget {
            AX.settleFrame(window, to)
        }
        if restoreEnhancedUI {
            AX.setBool(application, "AXEnhancedUserInterface", true)
        }
        onFinish(self, snapToTarget)
    }
}

/// Bounces one Finder window around its screen with Solitaire-style gravity until stopped or clicked.
final class SolitaireBounce {
    let window: AXUIElement
    private let application: AXUIElement
    private let visible: CGRect
    private let onFinish: (SolitaireBounce) -> Void

    private var state: Placement.Solitaire.State
    private var timer: Timer?
    private var lastTickAt = 0.0
    private var sawMouseUp = true
    private var restoreEnhancedUI = false
    private var stopped = false

    init(window: AXUIElement,
         application: AXUIElement,
         visible: CGRect,
         initialState: Placement.Solitaire.State,
         onFinish: @escaping (SolitaireBounce) -> Void) {
        self.window = window
        self.application = application
        self.visible = visible
        self.state = initialState
        self.onFinish = onFinish
    }

    func start() {
        if stopped { return }
        sawMouseUp = (NSEvent.pressedMouseButtons == 0)
        AX.settleFrame(window, state.frame)

        if AX.bool(application, "AXEnhancedUserInterface") == true {
            restoreEnhancedUI = (AX.setBool(application, "AXEnhancedUserInterface", false) == .success)
        }

        lastTickAt = ProcessInfo.processInfo.systemUptime
        let ticker = Timer(timeInterval: 1.0 / 75.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
    }

    func stop() {
        if stopped { return }
        stopped = true
        timer?.invalidate()
        timer = nil
        if restoreEnhancedUI {
            AX.setBool(application, "AXEnhancedUserInterface", true)
        }
        onFinish(self)
    }

    private func tick() {
        if stopped { return }

        if NSEvent.pressedMouseButtons != 0 {
            if sawMouseUp && mouseIsInsideWindow() {
                stop()
                return
            }
        } else {
            sawMouseUp = true
        }

        let now = ProcessInfo.processInfo.systemUptime
        let dt = now - lastTickAt
        lastTickAt = now

        state = Placement.Solitaire.step(
            state,
            in: visible,
            dt: dt,
            kickSpeed: { Double.random(in: 620...960) },
            nudgeVx: {
                let speed = Double.random(in: 300...560)
                return Bool.random() ? speed : -speed
            }
        )

        let error = AX.setPosition(window, state.frame.origin)
        if error == .invalidUIElement || error == .apiDisabled {
            stop()
        }
    }

    private func mouseIsInsideWindow() -> Bool {
        guard let primaryHeight = NSScreen.screens.first?.frame.height else { return true }
        let cocoa = NSEvent.mouseLocation
        let axPoint = CGPoint(x: cocoa.x, y: primaryHeight - cocoa.y)
        return state.frame.insetBy(dx: -8, dy: -8).contains(axPoint)
    }
}

// MARK: - Waiting for Finder, and holding the result

/// Finder animates some new windows open (the zoom from a Desktop icon, for example) and can apply a remembered
/// size a moment later. This polls until the window's frame has stopped changing, so we don't fight that.
final class StableFrameWatcher {
    private let window: AXUIElement
    private let quietFor: Double
    private let giveUpAfter: Double
    private let completion: (StableFrameWatcher, CGRect?) -> Void

    private var timer: Timer?
    private var startedAt = 0.0
    private var lastFrame: CGRect?
    private var lastChangeAt = 0.0
    private var done = false

    init(window: AXUIElement,
         quietFor: Double,
         giveUpAfter: Double,
         completion: @escaping (StableFrameWatcher, CGRect?) -> Void) {
        self.window = window
        self.quietFor = quietFor
        self.giveUpAfter = giveUpAfter
        self.completion = completion
    }

    func start() {
        startedAt = ProcessInfo.processInfo.systemUptime
        lastChangeAt = startedAt
        let ticker = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
    }

    private func tick() {
        if done { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let frame = AX.frame(of: window) {
            if let previous = lastFrame, Placement.isClose(previous, frame, tolerance: 0.5) {
                if now - lastChangeAt >= quietFor {
                    finish(frame)
                    return
                }
            } else {
                lastFrame = frame
                lastChangeAt = now
            }
        }
        if now - startedAt >= giveUpAfter {
            finish(lastFrame)
        }
    }

    private func finish(_ frame: CGRect?) {
        if done { return }
        done = true
        timer?.invalidate()
        timer = nil
        completion(self, frame)
    }
}

/// After a window has been placed, watches it for a moment. If Finder moves it again, put it back.
/// Stops at once if the mouse is pressed, so it never fights you.
final class HoldWatcher {
    private let window: AXUIElement
    private let target: CGRect
    private let seconds: Double
    private let isFine: (CGRect) -> Bool
    private let onFinish: (HoldWatcher) -> Void

    private var timer: Timer?
    private var startedAt = 0.0
    private var corrections = 0
    private var done = false

    /// `isFine` says whether a frame needs no correction (it's at the target, or it's one we've agreed to leave alone).
    init(window: AXUIElement,
         target: CGRect,
         seconds: Double,
         isFine: @escaping (CGRect) -> Bool,
         onFinish: @escaping (HoldWatcher) -> Void) {
        self.window = window
        self.target = target
        self.seconds = seconds
        self.isFine = isFine
        self.onFinish = onFinish
    }

    func start() {
        startedAt = ProcessInfo.processInfo.systemUptime
        let ticker = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
    }

    private func tick() {
        if done { return }
        if NSEvent.pressedMouseButtons != 0 { return stop() }
        if ProcessInfo.processInfo.systemUptime - startedAt >= seconds { return stop() }
        guard let frame = AX.frame(of: window) else { return stop() }
        if !isFine(frame) {
            corrections += 1
            if corrections > 3 { return stop() }
            AX.settleFrame(window, target)
        }
    }

    private func stop() {
        if done { return }
        done = true
        timer?.invalidate()
        timer = nil
        onFinish(self)
    }
}

// MARK: - Watching Finder

/// Called by the Accessibility observer (on the main run loop) whenever Finder makes a window.
private let windowCreatedCallback: AXObserverCallback = { _, element, _, refcon in
    guard let refcon = refcon else { return }
    let agent = Unmanaged<FinderAgent>.fromOpaque(refcon).takeUnretainedValue()
    agent.windowCreated(element)
}

final class FinderAgent {
    static let finderBundleID = "com.apple.finder"

    private var finderPID: pid_t = 0
    private var observer: AXObserver?
    private var finderElement: AXUIElement?
    private var recentWindows: [AXUIElement] = []
    private var retained: [AnyObject] = []   // glides and watchers that are still running
    private var bounces: [SolitaireBounce] = []
    private var solitaireGeneration = 0
    private var workspaceTokens: [NSObjectProtocol] = []
    private var started = false

    // MARK: Permission

    /// Asks for Accessibility permission (once), then starts as soon as it has been granted.
    func startWhenTrusted() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options) {
            start()
            return
        }
        logLine("Needs Accessibility permission: System Settings > Privacy & Security > Accessibility > switch Finder Glider on. Waiting...")
        let poller = Timer(timeInterval: 2, repeats: true) { [weak self] timer in
            if AXIsProcessTrusted() {
                timer.invalidate()
                logLine("Accessibility permission granted")
                self?.start()
            }
        }
        RunLoop.main.add(poller, forMode: .common)
    }

    // MARK: Start-up and Finder relaunches

    private func start() {
        if started { return }
        started = true

        let center = NSWorkspace.shared.notificationCenter
        let launched = center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification,
                                          object: nil,
                                          queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == FinderAgent.finderBundleID else { return }
            self?.attach(to: app.processIdentifier, retries: 12)
        }
        let terminated = center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification,
                                            object: nil,
                                            queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == FinderAgent.finderBundleID,
                  app.processIdentifier == self?.finderPID else { return }
            self?.detach()
            logLine("Finder quit; waiting for it to come back")
        }
        workspaceTokens = [launched, terminated]

        if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: FinderAgent.finderBundleID).first {
            attach(to: finder.processIdentifier, retries: 12)
        } else {
            logLine("Finder is not running yet; waiting for it")
        }
    }

    private func attach(to pid: pid_t, retries: Int) {
        if observer != nil && finderPID == pid { return }
        detach()

        let element = AXUIElementCreateApplication(pid)
        var created: AXObserver?
        let createError = AXObserverCreate(pid, windowCreatedCallback, &created)
        guard createError == .success, let newObserver = created else {
            retryAttach(to: pid, retries: retries, reason: "could not create observer (error \(createError.rawValue))")
            return
        }

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let addError = AXObserverAddNotification(newObserver, element, kAXWindowCreatedNotification as CFString, refcon)
        guard addError == .success || addError == .notificationAlreadyRegistered else {
            retryAttach(to: pid, retries: retries, reason: "could not subscribe to window events (error \(addError.rawValue))")
            return
        }

        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(newObserver), .commonModes)
        observer = newObserver
        finderElement = element
        finderPID = pid
        logLine("Watching Finder (pid \(pid))")
    }

    private func retryAttach(to pid: pid_t, retries: Int, reason: String) {
        if retries <= 0 {
            logLine("Gave up attaching to Finder: \(reason)")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
            guard let self = self, self.observer == nil else { return }
            if NSRunningApplication(processIdentifier: pid) != nil {
                self.attach(to: pid, retries: retries - 1)
            }
        }
    }

    private func detach() {
        stopAllSolitaire()
        if let current = observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(current), .commonModes)
        }
        observer = nil
        finderElement = nil
        finderPID = 0
        recentWindows.removeAll()
    }

    // MARK: Windows

    func windowCreated(_ window: AXUIElement) {
        if recentWindows.contains(where: { CFEqual($0, window) }) { return }
        recentWindows.append(window)
        if recentWindows.count > 40 {
            recentWindows.removeFirst(recentWindows.count - 40)
        }
        let delay = loadSettings().startDelaySeconds
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.begin(window, attempt: 0)
        }
    }

    /// Checks this is a window we should move, waits for Finder to finish animating it open, then moves it.
    private func begin(_ window: AXUIElement, attempt: Int) {
        guard let application = finderElement else { return }
        let settings = loadSettings()

        func skip(_ reason: String) {
            if settings.verbose { logLine("Left a window alone: \(reason)") }
        }
        func notReadyYet(_ reason: String) {
            if attempt < 8 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.begin(window, attempt: attempt + 1)
                }
            } else {
                skip(reason)
            }
        }

        guard settings.enabled else { return skip("paused in config.json") }
        guard let role = AX.string(window, kAXRoleAttribute) else { return notReadyYet("the window never became readable") }
        guard role == kAXWindowRole else { return skip("not a window") }
        let subrole = AX.string(window, kAXSubroleAttribute) ?? "none"
        if settings.verbose && attempt == 0 { logLine("New window: \(describeWindow(window))") }
        if settings.standardWindowsOnly && subrole != kAXStandardWindowSubrole {
            return skip("it is a \(subrole), not an ordinary Finder window")
        }
        if let reason = reasonToSkip(window, settings: settings, application: application, settled: false) { return skip(reason) }
        if AX.bool(window, "AXFullScreen") == true { return skip("full screen") }
        if AX.bool(window, kAXMinimizedAttribute) == true { return skip("minimised") }
        guard AX.isSettable(window, kAXPositionAttribute), AX.isSettable(window, kAXSizeAttribute) else {
            return notReadyYet("it can't be moved or resized")
        }

        let watcher = StableFrameWatcher(window: window, quietFor: 0.1, giveUpAfter: 0.9) { [weak self] finished, frame in
            guard let self = self else { return }
            self.retained.removeAll { $0 === finished }
            if frame == nil { return }
            let latest = loadSettings()
            if let reason = self.reasonToSkip(window, settings: latest, application: application, settled: true) {
                if latest.verbose { logLine("Left a window alone: \(reason)") }
                return
            }
            if latest.solitaireMode {
                let outcome = self.launchSolitaire(window, application: application)
                if latest.verbose { logLine(outcome) }
                return
            }
            let outcome = self.placeAndGlide(window,
                                             application: application,
                                             settings: latest,
                                             holdAfterwards: true,
                                             respectBigWindows: latest.onlySmallWindows)
            if settings.verbose { logLine(outcome) }
        }
        retained.append(watcher)
        watcher.start()
    }

    /// Get Info windows are ordinary windows as far as macOS is concerned, so go by title: "<name> Info", and no toolbar.
    private func isGetInfoLike(_ window: AXUIElement, settings: GlideSettings) -> Bool {
        guard let title = AX.string(window, kAXTitleAttribute), settings.titleIsSkipped(title) else { return false }
        return !AX.childRoles(of: window).contains(kAXToolbarRole)
    }

    /// Copy, move and delete progress windows are ordinary windows to macOS. They have a progress bar and, unlike a
    /// folder window, no sidebar. (A sidebar means "folder window", so a spinner inside a folder window doesn't count.)
    private func isProgressLike(_ window: AXUIElement) -> Bool {
        if AX.childRoles(of: window).contains(kAXSplitGroupRole) { return false }
        return AX.containsRole(window, kAXProgressIndicatorRole, maxDepth: 4)
    }

    /// Each Finder tab is its own window underneath. A tab shows up as a "new window" but belongs to an existing one,
    /// so it has a tab bar, or sits exactly on top of another Finder window.
    private func isTabLike(_ window: AXUIElement, application: AXUIElement) -> Bool {
        if AX.childRoles(of: window).contains(kAXTabGroupRole) { return true }
        guard let frame = AX.frame(of: window) else { return false }
        for other in AX.windows(of: application) where !CFEqual(other, window) {
            if AX.string(other, kAXSubroleAttribute) == kAXStandardWindowSubrole,
               let otherFrame = AX.frame(of: other),
               Placement.isClose(frame, otherFrame, tolerance: 2) {
                return true
            }
        }
        return false
    }

    /// Checks whether a local URL lives on a mounted disk image (such as a .dmg).
    private func isDiskImageURL(_ url: URL) -> Bool {
        var info = statfs()
        guard statfs(url.path, &info) == 0 else { return false }
        let device = withUnsafePointer(to: &info.f_mntfromname) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        guard device.hasPrefix("/dev/"),
              let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromBSDName(kCFAllocatorDefault, session, device),
              let description = DADiskCopyDescription(disk) as? [String: Any] else {
            return false
        }
        if let model = description[kDADiskDescriptionDeviceModelKey as String] as? String,
           model == "Disk Image" {
            return true
        }
        if let devicePath = description[kDADiskDescriptionDevicePathKey as String] as? String,
           devicePath.contains("DiskImage") || devicePath.contains("IOHDIX") {
            return true
        }
        return false
    }

    private func isDiskImageLike(_ window: AXUIElement) -> Bool {
        guard let url = AX.documentURL(of: window) else { return false }
        return isDiskImageURL(url)
    }

    /// Connect to Server (Cmd+K), utility panels, and custom DMG installer windows have no toolbar or sidebar
    /// and no non-DMG folder URL. Checked after settle so normal windows still loading their toolbar aren't skipped.
    private func isNonBrowserLike(_ window: AXUIElement) -> Bool {
        let roles = AX.childRoles(of: window)
        if roles.contains(kAXToolbarRole) || roles.contains(kAXSplitGroupRole) { return false }
        if let url = AX.documentURL(of: window), !isDiskImageURL(url) { return false }
        return true
    }

    /// Why a window should be left alone, or nil if it looks like a normal new Finder window.
    private func reasonToSkip(_ window: AXUIElement,
                              settings: GlideSettings,
                              application: AXUIElement,
                              settled: Bool) -> String? {
        if isGetInfoLike(window, settings: settings) { return "it looks like a Get Info window" }
        if isProgressLike(window) { return "it looks like a copy or progress window" }
        if isDiskImageLike(window) { return "it is a disk image (DMG) window" }
        if isTabLike(window, application: application) { return "it looks like a new tab in an existing window, not a new window" }
        if settled && isNonBrowserLike(window) { return "it has no toolbar or sidebar (such as Connect to Server or a utility window)" }
        return nil
    }

    private func describeWindow(_ window: AXUIElement) -> String {
        let title = AX.string(window, kAXTitleAttribute) ?? "(no title)"
        let subrole = AX.string(window, kAXSubroleAttribute) ?? "none"
        let roles = AX.childRoles(of: window).prefix(14).joined(separator: ", ")
        return "\"\(title)\", subrole \(subrole), contains [\(roles)]"
    }

    /// Works out where `window` should go and starts the glide. Returns a one-line description of what happened.
    @discardableResult
    private func placeAndGlide(_ window: AXUIElement,
                               application: AXUIElement,
                               settings: GlideSettings,
                               holdAfterwards: Bool = false,
                               respectBigWindows: Bool = false) -> String {
        guard let current = AX.frame(of: window) else { return "The window has gone." }
        let geometry = screenGeometry()

        var otherOrigins: [CGPoint] = []
        for other in AX.windows(of: application) where !CFEqual(other, window) {
            if AX.string(other, kAXSubroleAttribute) == kAXStandardWindowSubrole,
               !isGetInfoLike(other, settings: settings),
               !isProgressLike(other),
               !isDiskImageLike(other),
               !isNonBrowserLike(other),
               let origin = AX.pointValue(other, kAXPositionAttribute) {
                otherOrigins.append(origin)
            }
        }

        guard let target = Placement.plan(currentFrame: current,
                                          screenFrames: geometry.full,
                                          visibleFrames: geometry.visible,
                                          otherWindowOrigins: otherOrigins,
                                          settings: settings) else {
            return "No screens found."
        }
        // "Only resize small windows": a window that is already big enough is left exactly as it is.
        let bigEnoughPercent: Double? = respectBigWindows ? settings.smallWindowPercent : nil
        if let percent = bigEnoughPercent,
           Placement.isBigEnough(current, target: target.size, percent: percent) {
            let limit = String(format: "%.0f x %.0f", Double(target.width) * percent / 100, Double(target.height) * percent / 100)
            return "Left alone: already big enough (\(describe(current)); it only counts as small below \(limit))."
        }
        if Placement.isClose(current, target) {
            if holdAfterwards { startHolding(window, at: target, leaveBigAloneAbove: bigEnoughPercent) }
            return "Already in place."
        }

        let summary = "Gliding \(describe(current)) -> \(describe(target))"
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if settings.animationSeconds < 0.02 || reduceMotion {
            AX.settleFrame(window, target)
            if holdAfterwards { startHolding(window, at: target, leaveBigAloneAbove: bigEnoughPercent) }
            return summary + " (no animation)"
        }

        let glide = Glide(window: window,
                          application: application,
                          from: current,
                          to: target,
                          seconds: settings.animationSeconds,
                          easing: settings.easing) { [weak self] finished, completed in
            guard let self = self else { return }
            self.retained.removeAll { $0 === finished }
            if completed && holdAfterwards { self.startHolding(window, at: target, leaveBigAloneAbove: bigEnoughPercent) }
        }
        retained.append(glide)
        glide.start()
        return summary
    }

    /// For a moment after placing a window, put it back if Finder moves it again.
    /// With `leaveBigAloneAbove` set, a window Finder makes bigger than that fraction of the layout is accepted, not undone.
    private func startHolding(_ window: AXUIElement, at target: CGRect, leaveBigAloneAbove percent: Double?) {
        let isFine: (CGRect) -> Bool = { frame in
            if Placement.isClose(frame, target, tolerance: 3) { return true }
            if let percent = percent {
                return Placement.isBigEnough(frame, target: target.size, percent: percent)
            }
            return false
        }
        let watcher = HoldWatcher(window: window, target: target, seconds: 1.2, isFine: isFine) { [weak self] finished in
            self?.retained.removeAll { $0 === finished }
        }
        retained.append(watcher)
        watcher.start()
    }

    // MARK: Solitaire mode

    /// Turns Solitaire mode on or off: launches open Finder browser windows when enabled, or stops bouncing.
    @discardableResult
    func setSolitaireMode(_ enabled: Bool) -> String {
        if !enabled {
            stopAllSolitaire()
            return "Solitaire mode off."
        }
        guard let application = finderElement else {
            return "Solitaire mode on (open Finder windows will bounce once Finder is watched)."
        }
        let settings = loadSettings()
        let windows = AX.windows(of: application).filter { isBrowserWindow($0, settings: settings) }
        guard !windows.isEmpty else {
            return "Solitaire mode on. Open a Finder window to see it bounce!"
        }
        solitaireGeneration += 1
        let generation = solitaireGeneration
        for (index, window) in windows.enumerated() {
            let delay = Double(index) * 0.12
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self, self.solitaireGeneration == generation else { return }
                self.launchSolitaire(window, application: application)
            }
        }
        return "Solitaire mode on! Click a bouncing window or toggle Solitaire mode off to stop."
    }

    private func stopAllSolitaire() {
        solitaireGeneration += 1
        let active = bounces
        bounces.removeAll()
        for bounce in active {
            bounce.stop()
        }
    }

    @discardableResult
    private func launchSolitaire(_ window: AXUIElement, application: AXUIElement) -> String {
        guard !bounces.contains(where: { CFEqual($0.window, window) }) else {
            return "Already bouncing."
        }
        guard let current = AX.frame(of: window),
              AX.isSettable(window, kAXPositionAttribute),
              AX.isSettable(window, kAXSizeAttribute) else {
            return "That window can't bounce."
        }
        let geometry = screenGeometry()
        guard let index = ScreenSpace.bestScreenIndex(for: current, among: geometry.full),
              index < geometry.visible.count else {
            return "No screens found."
        }
        let visible = geometry.visible[index]
        let cardFrame = Placement.Solitaire.cardFrame(from: current, in: visible)
        let speed = Double.random(in: 340...620)
        let vx = Bool.random() ? speed : -speed
        let vy = -Double.random(in: 240...540)
        let initialState = Placement.Solitaire.State(frame: cardFrame, vx: vx, vy: vy)

        let bounce = SolitaireBounce(window: window,
                                     application: application,
                                     visible: visible,
                                     initialState: initialState) { [weak self] finished in
            self?.bounces.removeAll { $0 === finished }
        }
        bounces.append(bounce)
        bounce.start()
        return "Solitaire bounce started (\(describe(cardFrame)))"
    }

    // MARK: Used by the settings window

    private func isBrowserWindow(_ candidate: AXUIElement, settings: GlideSettings) -> Bool {
        return AX.string(candidate, kAXSubroleAttribute) == kAXStandardWindowSubrole
            && !isGetInfoLike(candidate, settings: settings)
            && !isProgressLike(candidate)
            && !isDiskImageLike(candidate)
            && !isNonBrowserLike(candidate)
    }

    /// Finder's front browser window, even while Finder Glider itself is the active app.
    private func frontWindow(of application: AXUIElement) -> AXUIElement? {
        let settings = loadSettings()
        for attribute in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
            if let raw = AX.value(application, attribute), CFGetTypeID(raw) == AXUIElementGetTypeID() {
                let candidate = raw as! AXUIElement
                if isBrowserWindow(candidate, settings: settings) {
                    return candidate
                }
            }
        }
        return AX.windows(of: application).first { isBrowserWindow($0, settings: settings) }
    }

    /// Moves the front Finder window to where `settings` say, as a demonstration.
    func tryOnFrontWindow(settings: GlideSettings) -> String {
        guard let application = finderElement else {
            return "Finder Glider isn't connected to Finder yet. Check the Accessibility permission."
        }
        guard let window = frontWindow(of: application) else { return "Open a Finder window first." }
        guard AX.isSettable(window, kAXPositionAttribute), AX.isSettable(window, kAXSizeAttribute) else {
            return "That window can't be moved or resized."
        }
        return placeAndGlide(window, application: application, settings: settings)
    }

    /// Glides the front Finder window to the given layout (used by the menu bar's "Move front window to" list).
    func moveFrontWindow(to layout: GlideLayout) -> String {
        return tryOnFrontWindow(settings: loadConfig().options.applying(layout))
    }

    /// Reads the front Finder window's size and position back into settings.
    func captureFrontWindow(basedOn settings: GlideSettings) -> (settings: GlideSettings?, message: String) {
        guard let application = finderElement else {
            return (nil, "Finder Glider isn't connected to Finder yet. Check the Accessibility permission.")
        }
        guard let window = frontWindow(of: application), let frame = AX.frame(of: window) else {
            return (nil, "Open a Finder window, set it up how you like, then press this again.")
        }
        let geometry = screenGeometry()
        guard let index = ScreenSpace.bestScreenIndex(for: frame, among: geometry.full),
              index < geometry.visible.count else {
            return (nil, "Couldn't work out which screen that window is on.")
        }
        let captured = Placement.settings(matching: frame, in: geometry.visible[index], from: settings)
        return (captured, "Copied that window's size and position.")
    }
}
