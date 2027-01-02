import Cocoa

// SettingsUI.swift
// ---------------------------------------------------------------------------
// The settings window (layouts, live preview, sliders, "use this window") and
// the menu bar icon that opens it. Every change is saved to config.json straight
// away, and the glider reads that file for each new window, so there is no Apply
// button. Hover over any setting and press Delete to put it back to its default.
// ---------------------------------------------------------------------------

extension Notification.Name {
    /// Posted inside this app when the menu bar changes the config, so an open settings window can refresh itself.
    static let finderGliderConfigChanged = Notification.Name("local.finderglider.configChanged")
}

/// AppKit controls report clicks to a target/selector pair. This lets us hand them a closure instead.
final class ActionTarget: NSObject {
    private let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
        super.init()
    }

    @objc func fire() {
        handler()
    }
}

// MARK: - Preview

/// A little picture of the screen. The active layout is filled in; your other layouts show as outlines.
final class PreviewView: NSView {
    var settings = GlideSettings() {
        didSet { needsDisplay = true }
    }
    var otherSettings: [GlideSettings] = [] {
        didSet { needsDisplay = true }
    }
    var screenFull = CGRect(x: 0, y: 0, width: 1440, height: 900) {
        didSet { needsDisplay = true }
    }
    var screenVisible = CGRect(x: 0, y: 25, width: 1440, height: 805) {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool {
        return true
    }

    override var intrinsicContentSize: NSSize {
        return NSSize(width: NSView.noIntrinsicMetric, height: 150)
    }

    override func draw(_ dirtyRect: NSRect) {
        let margin: CGFloat = 8
        let availableWidth = bounds.width - margin * 2
        let availableHeight = bounds.height - margin * 2
        if screenFull.width <= 0 || screenFull.height <= 0 || availableWidth <= 0 || availableHeight <= 0 { return }

        let scale = min(availableWidth / screenFull.width, availableHeight / screenFull.height)
        let originX = (bounds.width - screenFull.width * scale) / 2
        let originY = (bounds.height - screenFull.height * scale) / 2
        func map(_ rect: CGRect) -> NSRect {
            return NSRect(x: originX + (rect.minX - screenFull.minX) * scale,
                          y: originY + (rect.minY - screenFull.minY) * scale,
                          width: rect.width * scale,
                          height: rect.height * scale)
        }
        func windowRect(for layoutSettings: GlideSettings) -> NSRect {
            let size = Placement.targetSize(in: screenVisible, settings: layoutSettings)
            let origin = Placement.baseOrigin(in: screenVisible, size: size, settings: layoutSettings)
            return map(CGRect(origin: origin, size: size))
        }

        // The screen, then the part of it windows can use (below the menu bar, above the Dock).
        NSColor.black.withAlphaComponent(0.78).setFill()
        NSBezierPath(roundedRect: map(screenFull), xRadius: 6, yRadius: 6).fill()
        NSColor.white.withAlphaComponent(0.07).setFill()
        NSBezierPath(rect: map(screenVisible)).fill()

        // Your other layouts, as faint outlines.
        for other in otherSettings {
            let outline = NSBezierPath(roundedRect: windowRect(for: other), xRadius: 3, yRadius: 3)
            outline.lineWidth = 1
            NSColor.white.withAlphaComponent(0.4).setStroke()
            outline.stroke()
        }

        // The active layout.
        let active = windowRect(for: settings)
        NSColor.controlAccentColor.withAlphaComponent(0.88).setFill()
        NSBezierPath(roundedRect: active, xRadius: 4, yRadius: 4).fill()

        // A title bar strip with the three traffic lights, so it reads as a window.
        let barHeight = min(8, active.height / 4)
        NSColor.white.withAlphaComponent(0.22).setFill()
        NSBezierPath(rect: NSRect(x: active.minX, y: active.minY, width: active.width, height: barHeight)).fill()
        if active.width > 40 && barHeight > 4 {
            NSColor.white.withAlphaComponent(0.85).setFill()
            for index in 0..<3 {
                let dot = NSRect(x: active.minX + 5 + CGFloat(index) * 6, y: active.minY + (barHeight - 3) / 2, width: 3, height: 3)
                NSBezierPath(ovalIn: dot).fill()
            }
        }
    }
}

// MARK: - Settings window

final class SettingsController: NSObject {
    private let agent: FinderAgent
    private var config = GlideConfig()
    private var window: NSWindow?
    private var targets: [ActionTarget] = []
    private var resetRegions: [(view: NSView, reset: () -> Void)] = []
    private var keyMonitor: Any?
    private var changeObserver: NSObjectProtocol?

    /// Called when the "show the menu bar icon" box is ticked or cleared.
    var onIconPreferenceChanged: ((Bool) -> Void)?

    private let preview = PreviewView()
    private let layoutPopup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 200, height: 24), pullsDown: false)
    private let nameField = NSTextField(string: "")
    private let deleteButton = NSButton(title: "Delete", target: nil, action: nil)
    private let widthSlider = NSSlider(value: 72, minValue: 20, maxValue: 100, target: nil, action: nil)
    private let heightSlider = NSSlider(value: 78, minValue: 20, maxValue: 100, target: nil, action: nil)
    private let leftRightSlider = NSSlider(value: 0.5, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let topBottomSlider = NSSlider(value: 0.5, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let glideSlider = NSSlider(value: 0.32, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let widthValue = NSTextField(labelWithString: "")
    private let heightValue = NSTextField(labelWithString: "")
    private let leftRightValue = NSTextField(labelWithString: "")
    private let topBottomValue = NSTextField(labelWithString: "")
    private let glideValue = NSTextField(labelWithString: "")
    private let easingPopup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 24), pullsDown: false)
    private let enabledCheck = NSButton(checkboxWithTitle: "Glide new Finder windows", target: nil, action: nil)
    private let staggerCheck = NSButton(checkboxWithTitle: "Stagger windows so they don't pile up exactly", target: nil, action: nil)
    private let iconCheck = NSButton(checkboxWithTitle: "Show the icon in the menu bar", target: nil, action: nil)
    private let solitaireCheck = NSButton(checkboxWithTitle: "Solitaire mode (bounce windows around like you just won)", target: nil, action: nil)
    private let onlySmallCheck = NSButton(checkboxWithTitle: "Only resize small windows (leave big ones alone)", target: nil, action: nil)
    private let smallSlider = NSSlider(value: 80, minValue: 30, maxValue: 100, target: nil, action: nil)
    private let smallValue = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(wrappingLabelWithString: "")

    private let easingOptions: [(title: String, easing: GlideEasing)] = [
        ("Gentle landing", .easeOut),
        ("Slow in, slow out", .easeInOut),
        ("Constant speed", .linear)
    ]

    init(agent: FinderAgent) {
        self.agent = agent
        super.init()
        changeObserver = NotificationCenter.default.addObserver(forName: .finderGliderConfigChanged,
                                                                object: nil,
                                                                queue: .main) { [weak self] _ in
            self?.reloadFromDisk()
        }
    }

    // MARK: Showing

    func show() {
        config = loadConfig()
        convertFixedSizesToPercentages()
        if window == nil { build() }
        statusLabel.stringValue = ""
        refresh()
        window?.makeKeyAndOrderFront(nil)
        if #available(macOS 14.0, *) {
            NSApplication.shared.activate()
        } else {
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
    }

    /// The menu bar changed the config behind our back: pick it up.
    private func reloadFromDisk() {
        if window == nil { return }
        config = loadConfig()
        convertFixedSizesToPercentages()
        refresh()
    }

    /// The window works in percentages. If config.json was hand-edited to use fixed point sizes, show them as percentages.
    private func convertFixedSizesToPercentages() {
        let visible = primaryScreenGeometry().visible
        config.layouts = config.layouts.map {
            $0.convertingFixedSizes(availableWidth: Double(visible.width), availableHeight: Double(visible.height))
        }
    }

    private func primaryScreenGeometry() -> (full: CGRect, visible: CGRect) {
        let geometry = screenGeometry()
        let full = geometry.full.first ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = geometry.visible.first ?? CGRect(x: 0, y: 25, width: 1440, height: 805)
        return (full, visible)
    }

    // MARK: Building

    private func wire(_ control: NSControl, _ handler: @escaping () -> Void) {
        let target = ActionTarget(handler)
        targets.append(target)
        control.target = target
        control.action = #selector(ActionTarget.fire)
    }

    /// Hovering over `view` and pressing Delete runs `reset`.
    private func registerReset(_ view: NSView, _ reset: @escaping () -> Void) {
        view.toolTip = "Hover here and press Delete to reset this to its default."
        resetRegions.append((view: view, reset: reset))
    }

    private func build() {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 18, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.widthAnchor.constraint(equalToConstant: 520).isActive = true

        func add(_ view: NSView) {
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40).isActive = true
        }
        func rowLabel(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.widthAnchor.constraint(equalToConstant: 96).isActive = true
            return label
        }
        func addSliderRow(_ title: String, _ slider: NSSlider, _ value: NSTextField, reset: @escaping () -> Void) {
            value.alignment = .right
            value.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            value.textColor = NSColor.secondaryLabelColor
            value.widthAnchor.constraint(equalToConstant: 120).isActive = true
            slider.isContinuous = true
            slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let row = NSStackView(views: [rowLabel(title), slider, value])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.distribution = .fill
            row.spacing = 10
            add(row)
            registerReset(row, reset)
        }

        let title = NSTextField(labelWithString: "Where new Finder windows land")
        title.font = NSFont.boldSystemFont(ofSize: 15)
        add(title)

        let subtitle = NSTextField(wrappingLabelWithString: "Pick a layout, then drag the sliders, or set up a real Finder window how you like it and press Use front Finder window. Hover over any setting and press Delete to reset it. Changes save as you go and apply to the next window you open.")
        subtitle.textColor = NSColor.secondaryLabelColor
        subtitle.font = NSFont.systemFont(ofSize: 12)
        add(subtitle)

        // Layout picker.
        let newButton = NSButton(title: "New", target: nil, action: nil)
        let layoutRow = NSStackView(views: [rowLabel("Layout"), layoutPopup, newButton, deleteButton])
        layoutRow.orientation = .horizontal
        layoutRow.alignment = .centerY
        layoutRow.spacing = 10
        add(layoutRow)

        nameField.widthAnchor.constraint(equalToConstant: 260).isActive = true
        let nameRow = NSStackView(views: [rowLabel("Name"), nameField])
        nameRow.orientation = .horizontal
        nameRow.alignment = .centerY
        nameRow.spacing = 10
        add(nameRow)

        add(preview)

        addSliderRow("Width", widthSlider, widthValue) { [weak self] in self?.resetWidth() }
        addSliderRow("Height", heightSlider, heightValue) { [weak self] in self?.resetHeight() }
        addSliderRow("Left to right", leftRightSlider, leftRightValue) { [weak self] in self?.resetLeftRight() }
        addSliderRow("Top to bottom", topBottomSlider, topBottomValue) { [weak self] in self?.resetTopBottom() }

        let captureButton = NSButton(title: "Use front Finder window", target: nil, action: nil)
        let tryButton = NSButton(title: "Try it on front window", target: nil, action: nil)
        let buttonRow = NSStackView(views: [captureButton, tryButton])
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 10
        add(buttonRow)

        addSliderRow("Glide time", glideSlider, glideValue) { [weak self] in self?.resetGlideTime() }

        easingPopup.addItems(withTitles: easingOptions.map { $0.title })
        let easingRow = NSStackView(views: [rowLabel("Style"), easingPopup])
        easingRow.orientation = .horizontal
        easingRow.alignment = .centerY
        easingRow.spacing = 10
        add(easingRow)
        registerReset(easingRow) { [weak self] in self?.resetEasing() }

        add(enabledCheck)
        registerReset(enabledCheck) { [weak self] in self?.resetEnabled() }
        add(onlySmallCheck)
        registerReset(onlySmallCheck) { [weak self] in self?.resetOnlySmall() }
        addSliderRow("Small below", smallSlider, smallValue) { [weak self] in self?.resetSmallPercent() }
        add(staggerCheck)
        registerReset(staggerCheck) { [weak self] in self?.resetStagger() }
        add(iconCheck)
        registerReset(iconCheck) { [weak self] in self?.resetIcon() }
        add(solitaireCheck)
        registerReset(solitaireCheck) { [weak self] in self?.resetSolitaire() }

        let resetButton = NSButton(title: "Reset everything", target: nil, action: nil)
        statusLabel.textColor = NSColor.secondaryLabelColor
        statusLabel.font = NSFont.systemFont(ofSize: 12)
        statusLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let footer = NSStackView(views: [statusLabel, resetButton])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.distribution = .fill
        footer.spacing = 10
        add(footer)

        // Layout controls.
        wire(layoutPopup) { [weak self] in
            guard let self = self else { return }
            let index = self.layoutPopup.indexOfSelectedItem
            if index >= 0 && index < self.config.layouts.count {
                self.config.setActive(self.config.layouts[index].name)
                self.finishChange("New windows will use \(self.config.activeName).")
            }
        }
        wire(newButton) { [weak self] in
            guard let self = self else { return }
            self.config.addLayout()
            self.finishChange("Added \(self.config.activeName). Adjust it with the sliders.")
        }
        wire(deleteButton) { [weak self] in
            guard let self = self else { return }
            if self.config.deleteActive() {
                self.finishChange("Deleted. New windows will use \(self.config.activeName).")
            } else {
                self.statusLabel.stringValue = "You need at least one layout."
            }
        }
        wire(nameField) { [weak self] in
            guard let self = self else { return }
            self.config.renameActive(to: self.nameField.stringValue)
            self.finishChange("Renamed.")
        }

        // Sliders (they edit the active layout, or the options shared by every layout).
        wire(widthSlider) { [weak self] in
            guard let self = self else { return }
            let value = self.widthSlider.doubleValue.rounded()
            self.changeLayout { $0.widthPercent = value; $0.widthPoints = nil }
        }
        wire(heightSlider) { [weak self] in
            guard let self = self else { return }
            let value = self.heightSlider.doubleValue.rounded()
            self.changeLayout { $0.heightPercent = value; $0.heightPoints = nil }
        }
        wire(leftRightSlider) { [weak self] in
            guard let self = self else { return }
            let value = (self.leftRightSlider.doubleValue * 100).rounded() / 100
            self.changeLayout { $0.horizontalBias = value }
        }
        wire(topBottomSlider) { [weak self] in
            guard let self = self else { return }
            let value = (self.topBottomSlider.doubleValue * 100).rounded() / 100
            self.changeLayout { $0.verticalBias = value }
        }
        wire(glideSlider) { [weak self] in
            guard let self = self else { return }
            let value = (self.glideSlider.doubleValue * 20).rounded() / 20
            self.changeOptions { $0.animationSeconds = value }
        }

        // Pop-up and tick boxes.
        wire(easingPopup) { [weak self] in
            guard let self = self else { return }
            let index = self.easingPopup.indexOfSelectedItem
            if index >= 0 && index < self.easingOptions.count {
                let chosen = self.easingOptions[index].easing
                self.changeOptions { $0.easing = chosen }
            }
        }
        wire(enabledCheck) { [weak self] in
            guard let self = self else { return }
            let on = (self.enabledCheck.state == .on)
            self.changeOptions { $0.enabled = on }
        }
        wire(onlySmallCheck) { [weak self] in
            guard let self = self else { return }
            let on = (self.onlySmallCheck.state == .on)
            self.changeOptions { $0.onlySmallWindows = on }
        }
        wire(smallSlider) { [weak self] in
            guard let self = self else { return }
            let value = self.smallSlider.doubleValue.rounded()
            self.changeOptions { $0.smallWindowPercent = value }
        }
        wire(staggerCheck) { [weak self] in
            guard let self = self else { return }
            let step = (self.staggerCheck.state == .on) ? GlideSettings().cascadeStepPoints : 0
            self.changeOptions { $0.cascadeStepPoints = step }
        }
        wire(iconCheck) { [weak self] in
            guard let self = self else { return }
            let show = (self.iconCheck.state == .on)
            self.changeOptions { $0.showMenuBarIcon = show }
            self.onIconPreferenceChanged?(show)
            if !show {
                self.statusLabel.stringValue = "Icon hidden. To get this window back, open Finder Glider again from the Applications folder inside your home folder."
            }
        }
        wire(solitaireCheck) { [weak self] in
            guard let self = self else { return }
            let on = (self.solitaireCheck.state == .on)
            self.changeOptions { $0.solitaireMode = on }
            self.statusLabel.stringValue = self.agent.setSolitaireMode(on)
        }

        // Buttons.
        wire(captureButton) { [weak self] in
            guard let self = self else { return }
            let result = self.agent.captureFrontWindow(basedOn: self.config.effective)
            if let captured = result.settings {
                self.config.updateActive(from: captured)
                self.finishChange(result.message)
            } else {
                self.statusLabel.stringValue = result.message
            }
        }
        wire(tryButton) { [weak self] in
            guard let self = self else { return }
            self.statusLabel.stringValue = self.agent.tryOnFrontWindow(settings: self.config.effective)
        }
        wire(resetButton) { [weak self] in
            guard let self = self else { return }
            var fresh = GlideConfig()
            fresh.options.verbose = self.config.options.verbose
            self.config = fresh
            self.finishChange("Everything is back to the defaults.")
            self.onIconPreferenceChanged?(fresh.options.showMenuBarIcon)
            self.agent.setSolitaireMode(false)
        }

        installKeyMonitor()

        let newWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
                                 styleMask: [.titled, .closable, .miniaturizable],
                                 backing: .buffered,
                                 defer: false)
        newWindow.title = "Finder Glider"
        newWindow.isReleasedWhenClosed = false
        newWindow.contentView = stack
        newWindow.setContentSize(stack.fittingSize)
        newWindow.center()
        window = newWindow
    }

    // MARK: Delete to reset

    /// While the settings window is the active window, Delete (backspace) resets whichever setting the mouse is over.
    /// Typing in the Name box is left alone so Delete still deletes text there.
    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, let window = self.window else { return event }
            if event.window !== window || !window.isKeyWindow { return event }
            if event.keyCode != 51 && event.keyCode != 117 { return event }
            if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty { return event }
            if window.firstResponder is NSText { return event }

            let mouse = window.mouseLocationOutsideOfEventStream
            for region in self.resetRegions where !region.view.isHidden {
                let local = region.view.convert(mouse, from: nil)
                if region.view.bounds.contains(local) {
                    region.reset()
                    break
                }
            }
            return nil   // swallowed either way, so a stray Delete doesn't beep
        }
    }

    private func factory() -> GlideLayout {
        return GlideLayout.factoryDefault(forName: config.activeName)
    }

    private func resetWidth() {
        let original = factory()
        changeLayout("Width reset to \(Int(original.widthPercent))%.") {
            $0.widthPercent = original.widthPercent
            $0.widthPoints = nil
        }
    }

    private func resetHeight() {
        let original = factory()
        changeLayout("Height reset to \(Int(original.heightPercent))%.") {
            $0.heightPercent = original.heightPercent
            $0.heightPoints = nil
        }
    }

    private func resetLeftRight() {
        let original = factory()
        changeLayout("Left to right reset to \(positionText(original.horizontalBias)).") {
            $0.horizontalBias = original.horizontalBias
        }
    }

    private func resetTopBottom() {
        let original = factory()
        changeLayout("Top to bottom reset to \(positionText(original.verticalBias)).") {
            $0.verticalBias = original.verticalBias
        }
    }

    private func resetGlideTime() {
        let original = GlideSettings().animationSeconds
        changeOptions("Glide time reset to \(String(format: "%.2f", original)) s.") { $0.animationSeconds = original }
    }

    private func resetEasing() {
        let original = GlideSettings().easing
        let name = easingOptions.first { $0.easing == original }?.title ?? ""
        changeOptions("Style reset to \(name).") { $0.easing = original }
    }

    private func resetEnabled() {
        let original = GlideSettings().enabled
        changeOptions("Gliding is back on.") { $0.enabled = original }
    }

    private func resetOnlySmall() {
        let original = GlideSettings().onlySmallWindows
        changeOptions("Only small windows get resized again.") { $0.onlySmallWindows = original }
    }

    private func resetSmallPercent() {
        let original = GlideSettings().smallWindowPercent
        changeOptions("Small now means below \(Int(original))% of the layout.") { $0.smallWindowPercent = original }
    }

    private func resetStagger() {
        let original = GlideSettings().cascadeStepPoints
        changeOptions("Staggering is back on.") { $0.cascadeStepPoints = original }
    }

    private func resetIcon() {
        let original = GlideSettings().showMenuBarIcon
        changeOptions("The menu bar icon is back.") { $0.showMenuBarIcon = original }
        onIconPreferenceChanged?(original)
    }

    private func resetSolitaire() {
        let original = GlideSettings().solitaireMode
        changeOptions("Solitaire mode off.") { $0.solitaireMode = original }
        agent.setSolitaireMode(original)
    }

    // MARK: Changing and showing values

    private func changeLayout(_ message: String = "Saved.", _ mutate: (inout GlideLayout) -> Void) {
        config.updateActive(mutate)
        finishChange(message)
    }

    private func changeOptions(_ message: String = "Saved.", _ mutate: (inout GlideSettings) -> Void) {
        mutate(&config.options)
        finishChange(message)
    }

    private func finishChange(_ message: String) {
        if saveConfig(config) {
            statusLabel.stringValue = message
        } else {
            statusLabel.stringValue = "Could not save. See ~/Library/Logs/FinderGlider.log"
        }
        refresh()
    }

    private func positionText(_ bias: Double) -> String {
        if abs(bias - 0.5) < 0.005 { return "centred" }
        return String(format: "%.0f%%", bias * 100)
    }

    private func refresh() {
        let geometry = primaryScreenGeometry()
        let settings = config.effective
        let size = Placement.targetSize(in: geometry.visible, settings: settings)

        layoutPopup.removeAllItems()
        layoutPopup.addItems(withTitles: config.layouts.map { $0.name })
        layoutPopup.selectItem(at: config.activeIndex)
        if nameField.currentEditor() == nil {
            nameField.stringValue = config.activeLayout.name
        }
        deleteButton.isEnabled = config.layouts.count > 1

        widthSlider.doubleValue = settings.widthPercent
        heightSlider.doubleValue = settings.heightPercent
        leftRightSlider.doubleValue = settings.horizontalBias
        topBottomSlider.doubleValue = settings.verticalBias
        glideSlider.doubleValue = settings.animationSeconds

        widthValue.stringValue = String(format: "%.0f%%  (%.0f pt)", settings.widthPercent, Double(size.width))
        heightValue.stringValue = String(format: "%.0f%%  (%.0f pt)", settings.heightPercent, Double(size.height))
        leftRightValue.stringValue = positionText(settings.horizontalBias).capitalized
        topBottomValue.stringValue = positionText(settings.verticalBias).capitalized
        glideValue.stringValue = settings.animationSeconds < 0.02 ? "Off" : String(format: "%.2f s", settings.animationSeconds)

        if let index = easingOptions.firstIndex(where: { $0.easing == settings.easing }) {
            easingPopup.selectItem(at: index)
        }
        enabledCheck.state = settings.enabled ? .on : .off
        staggerCheck.state = settings.cascadeStepPoints > 0 ? .on : .off
        iconCheck.state = settings.showMenuBarIcon ? .on : .off
        solitaireCheck.state = settings.solitaireMode ? .on : .off
        onlySmallCheck.state = settings.onlySmallWindows ? .on : .off
        smallSlider.doubleValue = settings.smallWindowPercent
        smallSlider.isEnabled = settings.onlySmallWindows
        smallValue.stringValue = String(format: "%.0f%%  (%.0f x %.0f pt)", settings.smallWindowPercent,
                                        Double(size.width) * settings.smallWindowPercent / 100,
                                        Double(size.height) * settings.smallWindowPercent / 100)

        var others: [GlideSettings] = []
        for (position, layout) in config.layouts.enumerated() where position != config.activeIndex {
            others.append(config.options.applying(layout))
        }
        preview.screenFull = geometry.full
        preview.screenVisible = geometry.visible
        preview.otherSettings = others
        preview.settings = settings
    }
}

// MARK: - Menu bar icon

final class MenuBarController: NSObject, NSMenuDelegate {
    var onOpenSettings: (() -> Void)?

    private let agent: FinderAgent
    private var statusItem: NSStatusItem?
    private var targets: [ActionTarget] = []
    private var layoutTargets: [ActionTarget] = []
    private let pauseItem = NSMenuItem(title: "Pause gliding", action: nil, keyEquivalent: "")
    private let solitaireItem = NSMenuItem(title: "Solitaire mode", action: nil, keyEquivalent: "")
    private let layoutItem = NSMenuItem(title: "New windows open as", action: nil, keyEquivalent: "")
    private let moveItem = NSMenuItem(title: "Move front window to", action: nil, keyEquivalent: "")
    private let layoutMenu = NSMenu()
    private let moveMenu = NSMenu()

    init(agent: FinderAgent) {
        self.agent = agent
        super.init()
    }

    func install() {
        if statusItem != nil { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            if let image = NSImage(systemSymbolName: "macwindow", accessibilityDescription: "Finder Glider") {
                image.isTemplate = true
                button.image = image
            } else {
                button.title = "FG"
            }
        }

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(makeItem("Settings…", key: ",") { [weak self] in self?.onOpenSettings?() })
        layoutItem.submenu = layoutMenu
        moveItem.submenu = moveMenu
        menu.addItem(layoutItem)
        menu.addItem(moveItem)
        menu.addItem(NSMenuItem.separator())
        attach({ [weak self] in self?.togglePause() }, to: pauseItem, keeping: &targets)
        menu.addItem(pauseItem)
        attach({ [weak self] in self?.toggleSolitaire() }, to: solitaireItem, keeping: &targets)
        menu.addItem(solitaireItem)
        menu.addItem(makeItem("Open log") {
            let log = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/FinderGlider.log")
            _ = NSWorkspace.shared.open(log)
        })
        menu.addItem(NSMenuItem.separator())
        menu.addItem(makeItem("Quit Finder Glider", key: "q") {
            NSApplication.shared.terminate(nil)
        })
        item.menu = menu
        statusItem = item
    }

    func remove() {
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
        }
        statusItem = nil
    }

    /// Runs each time the menu is about to open, so the layout lists always match config.json.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let config = loadConfig()
        pauseItem.state = config.options.enabled ? .off : .on
        solitaireItem.state = config.options.solitaireMode ? .on : .off

        layoutMenu.removeAllItems()
        moveMenu.removeAllItems()
        layoutTargets.removeAll()
        for layout in config.layouts {
            let choose = NSMenuItem(title: layout.name, action: nil, keyEquivalent: "")
            choose.state = (layout.name == config.activeName) ? .on : .off
            attach({ [weak self] in self?.choose(layout.name) }, to: choose, keeping: &layoutTargets)
            layoutMenu.addItem(choose)

            let move = NSMenuItem(title: layout.name, action: nil, keyEquivalent: "")
            attach({ [weak self] in _ = self?.agent.moveFrontWindow(to: layout) }, to: move, keeping: &layoutTargets)
            moveMenu.addItem(move)
        }
    }

    private func choose(_ name: String) {
        var config = loadConfig()
        config.setActive(name)
        saveConfig(config)
        NotificationCenter.default.post(name: .finderGliderConfigChanged, object: nil)
    }

    private func togglePause() {
        var config = loadConfig()
        config.options.enabled = !config.options.enabled
        saveConfig(config)
        NotificationCenter.default.post(name: .finderGliderConfigChanged, object: nil)
    }

    private func toggleSolitaire() {
        var config = loadConfig()
        config.options.solitaireMode = !config.options.solitaireMode
        saveConfig(config)
        agent.setSolitaireMode(config.options.solitaireMode)
        NotificationCenter.default.post(name: .finderGliderConfigChanged, object: nil)
    }

    private func makeItem(_ title: String, key: String = "", handler: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: key)
        attach(handler, to: item, keeping: &targets)
        return item
    }

    private func attach(_ handler: @escaping () -> Void, to item: NSMenuItem, keeping store: inout [ActionTarget]) {
        let target = ActionTarget(handler)
        store.append(target)
        item.target = target
        item.action = #selector(ActionTarget.fire)
    }
}
