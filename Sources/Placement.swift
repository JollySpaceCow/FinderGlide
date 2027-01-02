import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Placement.swift
// ---------------------------------------------------------------------------
// All of Finder Glider's decision-making lives here: settings, easing, screen
// coordinate maths and "where should this window go?". Nothing in this file
// touches AppKit or the Accessibility API, so it can be (and is) unit-tested
// anywhere. See Tests/main.swift.
// ---------------------------------------------------------------------------

func bounded<T: Comparable>(_ value: T, between low: T, and high: T) -> T {
    return min(max(value, low), high)
}

// MARK: - Easing

enum GlideEasing: String {
    case linear
    case easeOut
    case easeInOut

    /// Maps progress 0...1 to eased progress 0...1.
    func apply(_ t: Double) -> Double {
        let x = bounded(t, between: 0, and: 1)
        switch self {
        case .linear:
            return x
        case .easeOut:
            let inverse = 1 - x
            return 1 - inverse * inverse * inverse
        case .easeInOut:
            if x < 0.5 {
                return 4 * x * x * x
            }
            let inverse = -2 * x + 2
            return 1 - (inverse * inverse * inverse) / 2
        }
    }
}

// MARK: - Settings

struct GlideSettings: Equatable {
    var enabled = true
    /// Window size as a percentage of the usable screen area (screen minus menu bar and Dock).
    var widthPercent = 72.0
    var heightPercent = 78.0
    /// Fixed sizes in points; when set they win over the percentages.
    var widthPoints: Double? = nil
    var heightPoints: Double? = nil
    /// 0 hugs the left/top edge, 0.5 centres, 1 hugs the right/bottom edge.
    var horizontalBias = 0.5
    var verticalBias = 0.42
    /// Distance between cascaded windows. 0 turns cascading off.
    var cascadeStepPoints = 26.0
    var animationSeconds = 0.32
    /// How long to wait after Finder creates a window before moving it, so Finder has finished its own layout.
    var startDelaySeconds = 0.08
    var easing = GlideEasing.easeOut
    /// Only touch ordinary Finder windows (not Get Info panels, dialogs, etc.).
    var standardWindowsOnly = true
    /// Leave windows that are already big enough alone, and only resize the small ones.
    var onlySmallWindows = true
    /// "Big enough" means at least this percentage of the layout's size, in both width and height.
    var smallWindowPercent = 80.0
    /// Windows whose title ends with one of these are left alone (Get Info windows are called "<name> Info").
    /// A window that has a toolbar is always treated as a normal Finder window, so a folder that happens to be
    /// called "Tax Info" still gets moved.
    var skipTitlesEndingWith = [" Info"]
    /// Whether the little window icon appears in the menu bar (it opens the settings window).
    var showMenuBarIcon = true
    /// Bounces Finder windows around the screen like winning Solitaire.
    var solitaireMode = false
    var verbose = false
}

/// Escapes text for use inside a JSON string.
func jsonEscape(_ text: String) -> String {
    var result = ""
    for scalar in text.unicodeScalars {
        switch scalar {
        case "\"": result += "\\\""
        case "\\": result += "\\\\"
        case "\n": result += "\\n"
        case "\r": result += "\\r"
        case "\t": result += "\\t"
        default:
            if scalar.value < 0x20 {
                result += String(format: "\\u%04x", scalar.value)
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
    }
    return result
}

extension GlideSettings {
    /// True if a window with this title is one the settings say to leave alone (before the toolbar check).
    func titleIsSkipped(_ title: String) -> Bool {
        return skipTitlesEndingWith.contains { !$0.isEmpty && title.hasSuffix($0) }
    }

    /// Reads settings from JSON. Unknown keys are ignored and each bad value falls back to its default,
    /// so a typo never takes the whole thing down. Returns nil only if the data is not a JSON object.
    static func parse(_ data: Data) -> GlideSettings? {
        guard let root = try? JSONSerialization.jsonObject(with: data),
              let object = root as? [String: Any] else {
            return nil
        }
        var settings = GlideSettings()

        func number(_ key: String) -> Double? {
            return jsonNumber(object[key])
        }
        func flag(_ key: String) -> Bool? {
            return jsonFlag(object[key])
        }

        if let value = flag("enabled") { settings.enabled = value }
        if let value = number("widthPercent") { settings.widthPercent = bounded(value, between: 20, and: 100) }
        if let value = number("heightPercent") { settings.heightPercent = bounded(value, between: 20, and: 100) }
        if object.keys.contains("widthPoints") {
            settings.widthPoints = number("widthPoints").map { bounded($0, between: 240, and: 20000) }
        }
        if object.keys.contains("heightPoints") {
            settings.heightPoints = number("heightPoints").map { bounded($0, between: 180, and: 20000) }
        }
        if let value = number("horizontalBias") { settings.horizontalBias = bounded(value, between: 0, and: 1) }
        if let value = number("verticalBias") { settings.verticalBias = bounded(value, between: 0, and: 1) }
        if let value = number("cascadeStepPoints") { settings.cascadeStepPoints = bounded(value, between: 0, and: 200) }
        if let value = number("animationSeconds") { settings.animationSeconds = bounded(value, between: 0, and: 2.5) }
        if let value = number("startDelaySeconds") { settings.startDelaySeconds = bounded(value, between: 0, and: 1.5) }
        if let name = object["easing"] as? String, let easing = GlideEasing(rawValue: name) { settings.easing = easing }
        if let value = flag("standardWindowsOnly") { settings.standardWindowsOnly = value }
        if let value = flag("onlySmallWindows") { settings.onlySmallWindows = value }
        if let value = number("smallWindowPercent") { settings.smallWindowPercent = bounded(value, between: 30, and: 100) }
        if let list = object["skipTitlesEndingWith"] as? [Any] {
            settings.skipTitlesEndingWith = list.compactMap { $0 as? String }.filter { !$0.isEmpty }
        }
        if let value = flag("showMenuBarIcon") { settings.showMenuBarIcon = value }
        if let value = flag("solitaireMode") { settings.solitaireMode = value }
        if let value = flag("verbose") { settings.verbose = value }
        return settings
    }
}

// MARK: - Screen coordinates

enum ScreenSpace {
    /// Cocoa (NSScreen) rectangles have their origin at the bottom-left of the primary screen, y pointing up.
    /// The Accessibility API uses the top-left of the primary screen, y pointing down. This converts the former to the latter.
    static func toAccessibility(_ rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        return CGRect(x: rect.minX,
                      y: primaryScreenHeight - rect.maxY,
                      width: rect.width,
                      height: rect.height)
    }

    /// Index of the screen the window mostly sits on; if it is off every screen, the nearest one.
    static func bestScreenIndex(for window: CGRect, among screens: [CGRect]) -> Int? {
        if screens.isEmpty { return nil }

        var bestIndex = 0
        var bestArea = -1.0
        for (index, screen) in screens.enumerated() {
            let overlap = screen.intersection(window)
            let area = overlap.isNull ? 0.0 : Double(overlap.width) * Double(overlap.height)
            if area > bestArea {
                bestArea = area
                bestIndex = index
            }
        }
        if bestArea > 0 { return bestIndex }

        var nearestIndex = 0
        var nearestDistance = Double.greatestFiniteMagnitude
        for (index, screen) in screens.enumerated() {
            let dx = Double(screen.midX) - Double(window.midX)
            let dy = Double(screen.midY) - Double(window.midY)
            let distance = dx * dx + dy * dy
            if distance < nearestDistance {
                nearestDistance = distance
                nearestIndex = index
            }
        }
        return nearestIndex
    }
}

// MARK: - Placement

enum Placement {
    static let smallestWidth = 360.0
    static let smallestHeight = 260.0

    static func targetSize(in visible: CGRect, settings: GlideSettings) -> CGSize {
        let availableWidth = Double(visible.width)
        let availableHeight = Double(visible.height)
        let wantedWidth = settings.widthPoints ?? (availableWidth * settings.widthPercent / 100)
        let wantedHeight = settings.heightPoints ?? (availableHeight * settings.heightPercent / 100)
        let width = bounded(wantedWidth, between: min(smallestWidth, availableWidth), and: availableWidth)
        let height = bounded(wantedHeight, between: min(smallestHeight, availableHeight), and: availableHeight)
        return CGSize(width: CGFloat(width.rounded()), height: CGFloat(height.rounded()))
    }

    static func baseOrigin(in visible: CGRect, size: CGSize, settings: GlideSettings) -> CGPoint {
        let spareWidth = max(0, Double(visible.width) - Double(size.width))
        let spareHeight = max(0, Double(visible.height) - Double(size.height))
        let x = Double(visible.minX) + spareWidth * settings.horizontalBias
        let y = Double(visible.minY) + spareHeight * settings.verticalBias
        return CGPoint(x: CGFloat(x.rounded()), y: CGFloat(y.rounded()))
    }

    /// First free cascade slot: base, then stepping away from the edge the window is hugging (down and right
    /// normally; left when it sits against the right edge; up when it sits against the bottom). An axis with no
    /// room to step is left alone, so a full-height window on the side cascades sideways only. If every slot
    /// is taken, or there is no room at all, the base position is used.
    static func cascadedOrigin(base: CGPoint,
                               size: CGSize,
                               in visible: CGRect,
                               step: Double,
                               occupied: [CGPoint],
                               tolerance: Double = 3) -> CGPoint {
        if step <= 0 { return base }

        let spareLeft = Double(base.x) - Double(visible.minX)
        let spareRight = Double(visible.maxX) - (Double(base.x) + Double(size.width))
        let spareAbove = Double(base.y) - Double(visible.minY)
        let spareBelow = Double(visible.maxY) - (Double(base.y) + Double(size.height))

        let directionX = spareRight < spareLeft / 2 ? -1.0 : 1.0
        let directionY = spareBelow < spareAbove / 2 ? -1.0 : 1.0
        let movesX = (directionX > 0 ? spareRight : spareLeft) >= step
        let movesY = (directionY > 0 ? spareBelow : spareAbove) >= step
        if !movesX && !movesY { return base }

        for slot in 0..<64 {
            let offset = Double(slot) * step
            let x = Double(base.x) + (movesX ? offset * directionX : 0)
            let y = Double(base.y) + (movesY ? offset * directionY : 0)
            let fitsHorizontally = x >= Double(visible.minX) - 0.5 && x + Double(size.width) <= Double(visible.maxX) + 0.5
            let fitsVertically = y >= Double(visible.minY) - 0.5 && y + Double(size.height) <= Double(visible.maxY) + 0.5
            if !(fitsHorizontally && fitsVertically) { break }
            let taken = occupied.contains { other in
                abs(Double(other.x) - x) <= tolerance && abs(Double(other.y) - y) <= tolerance
            }
            if !taken {
                return CGPoint(x: CGFloat(x), y: CGFloat(y))
            }
        }
        return base
    }

    /// Everything in one go. Inputs are in Accessibility coordinates (top-left origin, y down).
    /// Returns nil if there are no screens to work with.
    static func plan(currentFrame: CGRect,
                     screenFrames: [CGRect],
                     visibleFrames: [CGRect],
                     otherWindowOrigins: [CGPoint],
                     settings: GlideSettings) -> CGRect? {
        guard !screenFrames.isEmpty,
              screenFrames.count == visibleFrames.count,
              let index = ScreenSpace.bestScreenIndex(for: currentFrame, among: screenFrames) else {
            return nil
        }
        let visible = visibleFrames[index]
        let size = targetSize(in: visible, settings: settings)
        let base = baseOrigin(in: visible, size: size, settings: settings)
        let origin = cascadedOrigin(base: base,
                                    size: size,
                                    in: visible,
                                    step: settings.cascadeStepPoints,
                                    occupied: otherWindowOrigins)
        return CGRect(origin: origin, size: size)
    }

    /// True if `frame` is already at least `percent` of the target size in both width and height.
    static func isBigEnough(_ frame: CGRect, target: CGSize, percent: Double) -> Bool {
        let needWidth = Double(target.width) * percent / 100
        let needHeight = Double(target.height) * percent / 100
        return Double(frame.width) >= needWidth - 0.5 && Double(frame.height) >= needHeight - 0.5
    }

    static func isClose(_ a: CGRect, _ b: CGRect, tolerance: Double = 1.5) -> Bool {
        return abs(Double(a.minX) - Double(b.minX)) <= tolerance
            && abs(Double(a.minY) - Double(b.minY)) <= tolerance
            && abs(Double(a.width) - Double(b.width)) <= tolerance
            && abs(Double(a.height) - Double(b.height)) <= tolerance
    }

    /// A frame part-way from `a` to `b`, rounded to whole points. `progress` is 0...1 (already eased).
    static func interpolate(from a: CGRect, to b: CGRect, progress: Double) -> CGRect {
        func mix(_ start: CGFloat, _ end: CGFloat) -> CGFloat {
            let value = Double(start) + (Double(end) - Double(start)) * progress
            return CGFloat(value.rounded())
        }
        return CGRect(x: mix(a.origin.x, b.origin.x),
                      y: mix(a.origin.y, b.origin.y),
                      width: mix(a.size.width, b.size.width),
                      height: mix(a.size.height, b.size.height))
    }

    /// Physics for Solitaire mode: windows shrink to card proportions (if large) and bounce inside `visible`.
    enum Solitaire {
        struct State: Equatable {
            var frame: CGRect
            var vx: Double
            var vy: Double
        }

        static let gravity = 1900.0
        static let floorRestitution = 0.84
        static let wallRestitution = 0.97
        static let ceilingRestitution = 0.75
        static let minBounceSpeed = 260.0

        static func cardFrame(from current: CGRect, in visible: CGRect) -> CGRect {
            let maxWidth = max(340.0, Double(visible.width) * 0.8)
            let maxHeight = max(260.0, Double(visible.height) * 0.8)
            let width = bounded(min(Double(current.width), Double(visible.width) * 0.45),
                                between: min(340.0, Double(visible.width)),
                                and: maxWidth).rounded()
            let height = bounded(min(Double(current.height), Double(visible.height) * 0.45),
                                 between: min(260.0, Double(visible.height)),
                                 and: maxHeight).rounded()
            let maxX = max(Double(visible.minX), Double(visible.maxX) - width)
            let maxY = max(Double(visible.minY), Double(visible.maxY) - height)
            let x = bounded(Double(current.minX), between: Double(visible.minX), and: maxX).rounded()
            let y = bounded(Double(current.minY), between: Double(visible.minY), and: maxY).rounded()
            return CGRect(x: x, y: y, width: width, height: height)
        }

        static func step(_ state: State,
                         in visible: CGRect,
                         dt: Double,
                         kickSpeed: () -> Double,
                         nudgeVx: () -> Double) -> State {
            let clampedDt = bounded(dt, between: 0, and: 0.05)
            var x = Double(state.frame.minX) + state.vx * clampedDt
            var y = Double(state.frame.minY) + state.vy * clampedDt
            var vx = state.vx
            var vy = state.vy + gravity * clampedDt

            let minX = Double(visible.minX)
            let maxX = max(minX, Double(visible.maxX) - Double(state.frame.width))
            let minY = Double(visible.minY)
            let maxY = max(minY, Double(visible.maxY) - Double(state.frame.height))

            if x <= minX {
                x = minX
                vx = abs(vx) * wallRestitution
            } else if x >= maxX {
                x = maxX
                vx = -abs(vx) * wallRestitution
            }

            if y <= minY {
                y = minY
                vy = abs(vy) * ceilingRestitution
            } else if y >= maxY {
                y = maxY
                vy = -abs(vy) * floorRestitution
                if abs(vy) < minBounceSpeed {
                    vy = -abs(kickSpeed())
                    if abs(vx) < 180 {
                        vx = nudgeVx()
                    }
                }
            }

            let nextFrame = CGRect(x: x.rounded(),
                                   y: y.rounded(),
                                   width: state.frame.width,
                                   height: state.frame.height)
            return State(frame: nextFrame, vx: vx, vy: vy)
        }
    }

    /// The reverse of `plan`: given where a window sits now, which percentages and biases would put a new window there?
    /// Everything else in `base` is left alone. Fixed point sizes are cleared, because the new values are percentages.
    static func settings(matching frame: CGRect, in visible: CGRect, from base: GlideSettings) -> GlideSettings {
        var result = base
        let availableWidth = Double(visible.width)
        let availableHeight = Double(visible.height)
        if availableWidth <= 0 || availableHeight <= 0 { return result }

        func hundredths(_ value: Double) -> Double {
            return (value * 100).rounded() / 100
        }

        result.widthPercent = bounded((Double(frame.width) / availableWidth * 100).rounded(), between: 20, and: 100)
        result.heightPercent = bounded((Double(frame.height) / availableHeight * 100).rounded(), between: 20, and: 100)
        result.widthPoints = nil
        result.heightPoints = nil

        let spareWidth = availableWidth - Double(frame.width)
        let spareHeight = availableHeight - Double(frame.height)
        if spareWidth > 1 {
            let across = (Double(frame.minX) - Double(visible.minX)) / spareWidth
            result.horizontalBias = hundredths(bounded(across, between: 0, and: 1))
        } else {
            result.horizontalBias = 0.5
        }
        if spareHeight > 1 {
            let down = (Double(frame.minY) - Double(visible.minY)) / spareHeight
            result.verticalBias = hundredths(bounded(down, between: 0, and: 1))
        } else {
            result.verticalBias = 0.5
        }
        return result
    }
}

// MARK: - JSON helpers

func jsonNumber(_ raw: Any?) -> Double? {
    switch raw {
    case let value as Double: return value
    case let value as Int: return Double(value)
    case let value as NSNumber: return value.doubleValue
    default: return nil
    }
}

func jsonFlag(_ raw: Any?) -> Bool? {
    switch raw {
    case let value as Bool: return value
    default: return nil
    }
}

/// 72.0 becomes "72", 0.42 stays "0.42".
func jsonNumberText(_ value: Double) -> String {
    if value == value.rounded() && abs(value) < 1e12 {
        return String(Int(value))
    }
    return "\(value)"
}

// MARK: - Layouts

/// One named place for new windows to go: how big, and where on the screen.
struct GlideLayout: Equatable {
    var name: String
    var widthPercent = 72.0
    var heightPercent = 78.0
    var widthPoints: Double? = nil
    var heightPoints: Double? = nil
    var horizontalBias = 0.5
    var verticalBias = 0.42

    static let frontAndCentre = GlideLayout(name: "Front and centre")
    static let tallOnRight = GlideLayout(name: "Tall on the right", widthPercent: 34, heightPercent: 100,
                                         widthPoints: nil, heightPoints: nil, horizontalBias: 1, verticalBias: 0.5)
    static let tallOnLeft = GlideLayout(name: "Tall on the left", widthPercent: 34, heightPercent: 100,
                                        widthPoints: nil, heightPoints: nil, horizontalBias: 0, verticalBias: 0.5)
    static let factoryLayouts = [frontAndCentre, tallOnRight, tallOnLeft]

    /// What "reset to default" means for a layout: the built-in layout of the same name, or Front and centre.
    static func factoryDefault(forName name: String) -> GlideLayout {
        return factoryLayouts.first { $0.name == name } ?? frontAndCentre
    }

    /// "Name", then "Name 2", "Name 3" ... so no two layouts share a name. Blank names become "Layout".
    static func uniqueName(_ proposed: String, among existing: [String]) -> String {
        let trimmed = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "Layout" : trimmed
        if !existing.contains(base) { return base }
        var number = 2
        while existing.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }

    static func parse(_ object: [String: Any], fallbackName: String) -> GlideLayout {
        var layout = GlideLayout(name: fallbackName)
        if let raw = object["name"] as? String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { layout.name = trimmed }
        }
        if let value = jsonNumber(object["widthPercent"]) { layout.widthPercent = bounded(value, between: 20, and: 100) }
        if let value = jsonNumber(object["heightPercent"]) { layout.heightPercent = bounded(value, between: 20, and: 100) }
        if object.keys.contains("widthPoints") {
            layout.widthPoints = jsonNumber(object["widthPoints"]).map { bounded($0, between: 240, and: 20000) }
        }
        if object.keys.contains("heightPoints") {
            layout.heightPoints = jsonNumber(object["heightPoints"]).map { bounded($0, between: 180, and: 20000) }
        }
        if let value = jsonNumber(object["horizontalBias"]) { layout.horizontalBias = bounded(value, between: 0, and: 1) }
        if let value = jsonNumber(object["verticalBias"]) { layout.verticalBias = bounded(value, between: 0, and: 1) }
        return layout
    }

    func jsonObjectString() -> String {
        func optional(_ value: Double?) -> String {
            if let value = value { return jsonNumberText(value) }
            return "null"
        }
        let parts = [
            "\"name\": \"\(jsonEscape(name))\"",
            "\"widthPercent\": \(jsonNumberText(widthPercent))",
            "\"heightPercent\": \(jsonNumberText(heightPercent))",
            "\"widthPoints\": \(optional(widthPoints))",
            "\"heightPoints\": \(optional(heightPoints))",
            "\"horizontalBias\": \(jsonNumberText(horizontalBias))",
            "\"verticalBias\": \(jsonNumberText(verticalBias))"
        ]
        return "{" + parts.joined(separator: ", ") + "}"
    }

    /// The same layout with any fixed point sizes turned into percentages of the given usable area.
    func convertingFixedSizes(availableWidth: Double, availableHeight: Double) -> GlideLayout {
        var result = self
        if let points = widthPoints, availableWidth > 0 {
            result.widthPercent = bounded((points / availableWidth * 100).rounded(), between: 20, and: 100)
            result.widthPoints = nil
        }
        if let points = heightPoints, availableHeight > 0 {
            result.heightPercent = bounded((points / availableHeight * 100).rounded(), between: 20, and: 100)
            result.heightPoints = nil
        }
        return result
    }
}

extension GlideLayout {
    init(name: String, from settings: GlideSettings) {
        self.init(name: name,
                  widthPercent: settings.widthPercent,
                  heightPercent: settings.heightPercent,
                  widthPoints: settings.widthPoints,
                  heightPoints: settings.heightPoints,
                  horizontalBias: settings.horizontalBias,
                  verticalBias: settings.verticalBias)
    }
}

extension GlideSettings {
    /// These settings with a layout's size and position filled in: what the glider actually uses.
    func applying(_ layout: GlideLayout) -> GlideSettings {
        var result = self
        result.widthPercent = layout.widthPercent
        result.heightPercent = layout.heightPercent
        result.widthPoints = layout.widthPoints
        result.heightPoints = layout.heightPoints
        result.horizontalBias = layout.horizontalBias
        result.verticalBias = layout.verticalBias
        return result
    }

    /// Only the options that apply to every layout: the size and position fields put back to their defaults.
    var optionsOnly: GlideSettings {
        return applying(GlideLayout(name: ""))
    }
}

// MARK: - The whole config file

struct GlideConfig: Equatable {
    /// Options shared by every layout (glide time, pausing, filters...). The size and position fields in here are unused.
    var options = GlideSettings()
    var layouts = GlideLayout.factoryLayouts
    /// The layout new windows use.
    var activeName = GlideLayout.frontAndCentre.name

    var activeIndex: Int {
        return layouts.firstIndex { $0.name == activeName } ?? 0
    }
    var activeLayout: GlideLayout {
        return layouts[activeIndex]
    }
    /// What the glider uses right now: the shared options plus the active layout.
    var effective: GlideSettings {
        return options.applying(activeLayout)
    }

    mutating func setActive(_ name: String) {
        if layouts.contains(where: { $0.name == name }) { activeName = name }
    }

    mutating func updateActive(_ change: (inout GlideLayout) -> Void) {
        let index = activeIndex
        change(&layouts[index])
        activeName = layouts[index].name
    }

    /// Copies the size and position from `settings` into the active layout.
    mutating func updateActive(from settings: GlideSettings) {
        updateActive { layout in
            layout.widthPercent = settings.widthPercent
            layout.heightPercent = settings.heightPercent
            layout.widthPoints = settings.widthPoints
            layout.heightPoints = settings.heightPoints
            layout.horizontalBias = settings.horizontalBias
            layout.verticalBias = settings.verticalBias
        }
    }

    /// Adds a copy of the active layout, right after it, and makes the copy active.
    mutating func addLayout() {
        var copy = activeLayout
        copy.name = GlideLayout.uniqueName(copy.name + " copy", among: layouts.map { $0.name })
        layouts.insert(copy, at: activeIndex + 1)
        activeName = copy.name
    }

    /// Removes the active layout (there must always be at least one). Returns false if it can't.
    @discardableResult
    mutating func deleteActive() -> Bool {
        if layouts.count <= 1 { return false }
        let index = activeIndex
        layouts.remove(at: index)
        activeName = layouts[min(index, layouts.count - 1)].name
        return true
    }

    mutating func renameActive(to proposed: String) {
        let index = activeIndex
        var others: [String] = []
        for (position, layout) in layouts.enumerated() where position != index {
            others.append(layout.name)
        }
        layouts[index].name = GlideLayout.uniqueName(proposed, among: others)
        activeName = layouts[index].name
    }

    // MARK: File format

    static let helpText = "Easiest way to change these: click the Finder Glider icon in the menu bar and choose Settings. You can also edit this file by hand: changes apply to the next Finder window, no restart needed. layouts is a list of window layouts and activeLayout is the one new windows use (switch it from the menu bar icon). In each layout, widthPercent and heightPercent size the window as a percentage of the usable screen (menu bar and Dock excluded), widthPoints and heightPoints (a number, or null) give a fixed size instead, and horizontalBias and verticalBias place it: 0 hugs the left or top edge, 0.5 is centred, 1 hugs the right or bottom edge. cascadeStepPoints is the offset between stacked windows (0 = no cascade). animationSeconds 0 means jump straight there. easing is linear, easeOut or easeInOut. onlySmallWindows leaves alone any window that is already at least smallWindowPercent of the layout size in both directions, so only small windows get resized. skipTitlesEndingWith lists title endings to leave alone (Get Info windows end in Info). Set enabled to false to pause the whole thing."

    /// What a brand-new config file contains.
    static var defaultJSON: String {
        return GlideConfig().jsonString()
    }

    func jsonString() -> String {
        let layoutLines = layouts.map { "    " + $0.jsonObjectString() }.joined(separator: ",\n")
        let skipList = options.skipTitlesEndingWith.map { "\"" + jsonEscape($0) + "\"" }.joined(separator: ", ")
        return """
        {
          "_help": "\(GlideConfig.helpText)",
          "enabled": \(options.enabled),
          "activeLayout": "\(jsonEscape(activeName))",
          "layouts": [
        \(layoutLines)
          ],
          "cascadeStepPoints": \(jsonNumberText(options.cascadeStepPoints)),
          "animationSeconds": \(jsonNumberText(options.animationSeconds)),
          "startDelaySeconds": \(jsonNumberText(options.startDelaySeconds)),
          "easing": "\(options.easing.rawValue)",
          "standardWindowsOnly": \(options.standardWindowsOnly),
          "onlySmallWindows": \(options.onlySmallWindows),
          "smallWindowPercent": \(jsonNumberText(options.smallWindowPercent)),
          "skipTitlesEndingWith": [\(skipList)],
          "showMenuBarIcon": \(options.showMenuBarIcon),
          "solitaireMode": \(options.solitaireMode),
          "verbose": \(options.verbose)
        }
        """
    }

    /// Reads a config file. Also understands the older single-layout format (it becomes the first layout).
    /// Returns nil only if the data is not a JSON object.
    static func parse(_ data: Data) -> GlideConfig? {
        guard let flat = GlideSettings.parse(data),
              let root = try? JSONSerialization.jsonObject(with: data),
              let object = root as? [String: Any] else {
            return nil
        }
        var config = GlideConfig()
        config.options = flat.optionsOnly

        var layouts: [GlideLayout] = []
        if let list = object["layouts"] as? [Any] {
            for item in list {
                guard let entry = item as? [String: Any] else { continue }
                var layout = GlideLayout.parse(entry, fallbackName: "Layout \(layouts.count + 1)")
                layout.name = GlideLayout.uniqueName(layout.name, among: layouts.map { $0.name })
                layouts.append(layout)
            }
            if layouts.isEmpty { layouts = GlideLayout.factoryLayouts }
        } else {
            // Older file with one size and position at the top level: that becomes the first layout,
            // and the built-in side layouts are added alongside it.
            let first = GlideLayout(name: GlideLayout.frontAndCentre.name, from: flat)
            layouts = [first] + GlideLayout.factoryLayouts.filter { $0.name != first.name }
        }
        config.layouts = layouts

        if let wanted = object["activeLayout"] as? String, layouts.contains(where: { $0.name == wanted }) {
            config.activeName = wanted
        } else {
            config.activeName = layouts[0].name
        }
        return config
    }
}
