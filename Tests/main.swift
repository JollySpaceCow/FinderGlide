import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Self-check for Finder Glider's placement logic.
// Run with:  bash run-tests.sh
// It only exercises Sources/Placement.swift (pure maths and settings parsing); it does not touch Finder.

func runAllTests() -> Int32 {
    var checks = 0
    var failures = 0

    func check(_ condition: @autoclosure () -> Bool, _ label: String) {
        checks += 1
        if condition() {
            print("  ok    \(label)")
        } else {
            failures += 1
            print("  FAIL  \(label)")
        }
    }
    func same(_ a: CGFloat, _ b: Double, tolerance: Double = 0.001) -> Bool {
        return abs(Double(a) - b) <= tolerance
    }
    func sameRect(_ r: CGRect, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Bool {
        return same(r.origin.x, x) && same(r.origin.y, y) && same(r.size.width, w) && same(r.size.height, h)
    }
    func parse(_ json: String) -> GlideSettings? {
        return GlideSettings.parse(Data(json.utf8))
    }

    // A typical laptop: 1440 x 900 primary, 25 pt menu bar on top, 70 pt Dock at the bottom.
    // Cocoa visible frame is (0, 70, 1440, 805) -> Accessibility (0, 25, 1440, 805).
    let primaryHeight: CGFloat = 900
    let visible = CGRect(x: 0, y: 25, width: 1440, height: 805)
    let defaults = GlideSettings()

    print("Coordinate conversion")
    check(sameRect(ScreenSpace.toAccessibility(CGRect(x: 0, y: 70, width: 1440, height: 805), primaryScreenHeight: primaryHeight), 0, 25, 1440, 805),
          "Cocoa visible frame becomes AX (0, 25, 1440, 805)")
    check(sameRect(ScreenSpace.toAccessibility(CGRect(x: 0, y: 0, width: 1440, height: 900), primaryScreenHeight: primaryHeight), 0, 0, 1440, 900),
          "primary screen frame maps to itself")
    check(sameRect(ScreenSpace.toAccessibility(CGRect(x: 0, y: 900, width: 1920, height: 1080), primaryScreenHeight: primaryHeight), 0, -1080, 1920, 1080),
          "a display above the primary gets negative y")
    check(sameRect(ScreenSpace.toAccessibility(CGRect(x: 1440, y: -180, width: 1920, height: 1080), primaryScreenHeight: primaryHeight), 1440, 0, 1920, 1080),
          "a display to the right and lower lines up at y = 0")

    print("Screen choice")
    let twoScreens = [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 1440, y: 0, width: 1920, height: 1080)]
    check(ScreenSpace.bestScreenIndex(for: CGRect(x: 100, y: 100, width: 400, height: 300), among: twoScreens) == 0,
          "window fully on screen 0 picks screen 0")
    check(ScreenSpace.bestScreenIndex(for: CGRect(x: 1300, y: 100, width: 400, height: 300), among: twoScreens) == 1,
          "window straddling screens picks the one with more overlap")
    check(ScreenSpace.bestScreenIndex(for: CGRect(x: 5000, y: 5000, width: 100, height: 100), among: twoScreens) == 1,
          "window off every screen picks the nearest screen")
    check(ScreenSpace.bestScreenIndex(for: CGRect(x: 0, y: 0, width: 10, height: 10), among: []) == nil,
          "no screens gives nil")

    print("Target size")
    check(sameRect(CGRect(origin: .zero, size: Placement.targetSize(in: visible, settings: defaults)), 0, 0, 1037, 628),
          "defaults give 72% x 78% of the usable area")
    var fixed = GlideSettings()
    fixed.widthPoints = 1000
    fixed.heightPoints = 600
    check(sameRect(CGRect(origin: .zero, size: Placement.targetSize(in: visible, settings: fixed)), 0, 0, 1000, 600),
          "fixed point sizes win over percentages")
    fixed.widthPoints = 99999
    fixed.heightPoints = 99999
    check(sameRect(CGRect(origin: .zero, size: Placement.targetSize(in: visible, settings: fixed)), 0, 0, 1440, 805),
          "oversize requests are clamped to the usable area")
    fixed.widthPoints = 10
    fixed.heightPoints = 10
    check(sameRect(CGRect(origin: .zero, size: Placement.targetSize(in: visible, settings: fixed)), 0, 0, 360, 260),
          "tiny requests are clamped to a sensible minimum")

    print("Base position")
    let size = Placement.targetSize(in: visible, settings: defaults)
    let base = Placement.baseOrigin(in: visible, size: size, settings: defaults)
    check(same(base.x, 202) && same(base.y, 99), "default bias centres horizontally and sits a touch above centre")
    var hugTopLeft = GlideSettings()
    hugTopLeft.horizontalBias = 0
    hugTopLeft.verticalBias = 0
    let topLeft = Placement.baseOrigin(in: visible, size: size, settings: hugTopLeft)
    check(same(topLeft.x, 0) && same(topLeft.y, 25), "bias 0,0 hugs the top-left of the usable area (below the menu bar)")
    var hugBottomRight = GlideSettings()
    hugBottomRight.horizontalBias = 1
    hugBottomRight.verticalBias = 1
    let bottomRight = Placement.baseOrigin(in: visible, size: size, settings: hugBottomRight)
    check(same(bottomRight.x, 403) && same(bottomRight.y, 202), "bias 1,1 hugs the bottom-right (above the Dock)")

    print("Cascade")
    let step = 26.0
    let noneTaken = Placement.cascadedOrigin(base: base, size: size, in: visible, step: step, occupied: [])
    check(same(noneTaken.x, 202) && same(noneTaken.y, 99), "nothing else open: use the base position")
    let oneTaken = Placement.cascadedOrigin(base: base, size: size, in: visible, step: step, occupied: [base])
    check(same(oneTaken.x, 228) && same(oneTaken.y, 125), "base taken: step down and right")
    let twoTaken = Placement.cascadedOrigin(base: base, size: size, in: visible, step: step,
                                            occupied: [base, CGPoint(x: 228, y: 125)])
    check(same(twoTaken.x, 254) && same(twoTaken.y, 151), "two taken: use the third slot")
    let nearlyTaken = Placement.cascadedOrigin(base: base, size: size, in: visible, step: step,
                                               occupied: [CGPoint(x: 203, y: 100)])
    check(same(nearlyTaken.x, 228) && same(nearlyTaken.y, 125), "a window 1 pt off the slot still counts as occupying it")
    let allTaken = (0..<4).map { CGPoint(x: 202 + CGFloat($0) * 26, y: 99 + CGFloat($0) * 26) }
    let wrapped = Placement.cascadedOrigin(base: base, size: size, in: visible, step: step, occupied: allTaken)
    check(same(wrapped.x, 202) && same(wrapped.y, 99), "no room left: fall back to the base rather than running off screen")
    let noCascade = Placement.cascadedOrigin(base: base, size: size, in: visible, step: 0, occupied: [base])
    check(same(noCascade.x, 202) && same(noCascade.y, 99), "step 0 turns cascading off")

    print("Animation maths")
    let a = CGRect(x: 0, y: 0, width: 100, height: 100)
    let b = CGRect(x: 100, y: 200, width: 300, height: 500)
    check(sameRect(Placement.interpolate(from: a, to: b, progress: 0), 0, 0, 100, 100), "progress 0 is the start frame")
    check(sameRect(Placement.interpolate(from: a, to: b, progress: 1), 100, 200, 300, 500), "progress 1 is the end frame")
    check(sameRect(Placement.interpolate(from: a, to: b, progress: 0.5), 50, 100, 200, 300), "progress 0.5 is halfway")
    check(Placement.isClose(a, a), "identical frames are close")
    check(Placement.isClose(a, CGRect(x: 1, y: 1, width: 101, height: 99)), "frames 1 pt apart are close")
    check(!Placement.isClose(a, CGRect(x: 5, y: 0, width: 100, height: 100)), "frames 5 pt apart are not close")

    print("Easing")
    for easing in [GlideEasing.linear, .easeOut, .easeInOut] {
        check(same(CGFloat(easing.apply(0)), 0) && same(CGFloat(easing.apply(1)), 1), "\(easing.rawValue) starts at 0 and ends at 1")
        var previous = -1.0
        var monotonic = true
        for i in 0...100 {
            let value = easing.apply(Double(i) / 100)
            if value < previous { monotonic = false }
            previous = value
        }
        check(monotonic, "\(easing.rawValue) never goes backwards")
        check(same(CGFloat(easing.apply(-3)), 0) && same(CGFloat(easing.apply(7)), 1), "\(easing.rawValue) clamps out-of-range input")
    }
    check(same(CGFloat(GlideEasing.easeOut.apply(0.5)), 0.875), "easeOut(0.5) = 0.875 (fast start, gentle landing)")
    check(same(CGFloat(GlideEasing.easeInOut.apply(0.5)), 0.5), "easeInOut(0.5) = 0.5")
    check(same(CGFloat(GlideEasing.linear.apply(0.3)), 0.3), "linear(0.3) = 0.3")

    print("Whole plan")
    let screenFrames = [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 1440, y: 0, width: 1920, height: 1080)]
    let visibleFrames = [visible, CGRect(x: 1440, y: 0, width: 1920, height: 1050)]
    let onSecond = Placement.plan(currentFrame: CGRect(x: 1500, y: 100, width: 500, height: 300),
                                  screenFrames: screenFrames, visibleFrames: visibleFrames,
                                  otherWindowOrigins: [], settings: defaults)
    check(onSecond != nil && sameRect(onSecond!, 1709, 97, 1382, 819), "a window born on screen 2 is placed on screen 2")
    check(onSecond != nil && visibleFrames[1].contains(onSecond!), "...and fits inside that screen's usable area")
    let onFirst = Placement.plan(currentFrame: CGRect(x: 300, y: 200, width: 500, height: 300),
                                 screenFrames: screenFrames, visibleFrames: visibleFrames,
                                 otherWindowOrigins: [CGPoint(x: 202, y: 99)], settings: defaults)
    check(onFirst != nil && sameRect(onFirst!, 228, 125, 1037, 628), "a second window on screen 1 cascades")
    check(Placement.plan(currentFrame: a, screenFrames: [], visibleFrames: [], otherWindowOrigins: [], settings: defaults) == nil,
          "no screens gives no plan")
    check(Placement.plan(currentFrame: a, screenFrames: screenFrames, visibleFrames: [visible], otherWindowOrigins: [], settings: defaults) == nil,
          "mismatched screen lists give no plan")

    print("Settings file")
    check(parse(GlideConfig.defaultJSON)?.optionsOnly == GlideSettings(), "the default config file, read the old flat way, gives exactly the default options")
    check(parse("{\"widthPercent\": 50}")?.widthPercent == 50 && parse("{\"widthPercent\": 50}")?.heightPercent == 78,
          "a partial file only changes what it mentions")
    let clamped = parse("{\"widthPercent\": 5, \"animationSeconds\": 99, \"verticalBias\": -3}")
    check(clamped?.widthPercent == 20 && clamped?.animationSeconds == 2.5 && clamped?.verticalBias == 0, "out-of-range values are clamped")
    let wrongTypes = parse("{\"widthPercent\": \"wide\", \"enabled\": \"yes\", \"easing\": \"bounce\"}")
    check(wrongTypes == GlideSettings(), "wrong types and unknown easing names fall back to defaults")
    let points = parse("{\"widthPoints\": 1200, \"heightPoints\": null}")
    check(points?.widthPoints == 1200 && points?.heightPoints == nil, "fixed points can be set, and null clears them")
    check(parse("{\"easing\": \"easeInOut\"}")?.easing == .easeInOut, "easing can be chosen by name")
    let flags = parse("{\"enabled\": false, \"verbose\": true, \"standardWindowsOnly\": false}")
    check(flags?.enabled == false && flags?.verbose == true && flags?.standardWindowsOnly == false, "true/false flags are read")
    check(parse("{\"cascadeStepPoints\": 1}")?.cascadeStepPoints == 1, "the number 1 is read as a number, not as true")
    check(parse("{\"cascadeStepPoints\": 0}")?.cascadeStepPoints == 0, "the number 0 is read as a number, not as false")
    check(parse("this is not json") == nil, "garbage gives nil (caller falls back to defaults)")
    check(parse("[1, 2, 3]") == nil, "a JSON array gives nil")

    print("Saving settings")
    func loadConfig(_ text: String) -> GlideConfig? { return GlideConfig.parse(Data(text.utf8)) }
    let defaultConfig = GlideConfig()
    check(loadConfig(defaultConfig.jsonString()) == defaultConfig, "the default config survives save then load")
    check(GlideConfig.defaultJSON == defaultConfig.jsonString(), "the new-file template is the same text the settings window saves")
    var customConfig = GlideConfig()
    customConfig.options.enabled = false
    customConfig.options.cascadeStepPoints = 0
    customConfig.options.animationSeconds = 0.45
    customConfig.options.startDelaySeconds = 0.2
    customConfig.options.easing = .linear
    customConfig.options.standardWindowsOnly = false
    customConfig.options.onlySmallWindows = false
    customConfig.options.smallWindowPercent = 65
    customConfig.options.showMenuBarIcon = false
    customConfig.options.solitaireMode = true
    customConfig.options.verbose = true
    customConfig.options.skipTitlesEndingWith = [" Info", " \"Quoted\" \\ Path", "tab\there"]
    customConfig.layouts = [
        GlideLayout(name: "Wide \"special\"", widthPercent: 90, heightPercent: 95, widthPoints: 1200.5, heightPoints: nil, horizontalBias: 0.33, verticalBias: 0.7),
        GlideLayout.tallOnRight
    ]
    customConfig.activeName = GlideLayout.tallOnRight.name
    check(loadConfig(customConfig.jsonString()) == customConfig, "every option and layout survives save then load, including nulls, decimals and quotes in names")
    check(defaultConfig.jsonString().contains("\"widthPoints\": null"), "unset fixed sizes are written as null")
    check(parse("{\"showMenuBarIcon\": false}")?.showMenuBarIcon == false, "the menu bar icon setting is read")
    check(loadConfig("this is not json") == nil, "garbage config gives nil (the caller falls back to defaults)")

    print("Layouts")
    check(defaultConfig.layouts.map { $0.name } == ["Front and centre", "Tall on the right", "Tall on the left"], "there are three built-in layouts")
    check(defaultConfig.effective == GlideSettings(), "the default layout behaves exactly like the original single placement")
    var picked = GlideConfig()
    picked.setActive("Tall on the right")
    check(picked.effective.widthPercent == 34 && picked.effective.heightPercent == 100 && picked.effective.horizontalBias == 1,
          "choosing Tall on the right makes new windows tall, narrow and against the right edge")
    picked.setActive("No such layout")
    check(picked.activeName == "Tall on the right", "choosing a layout that doesn't exist changes nothing")
    check(picked.effective.animationSeconds == defaultConfig.options.animationSeconds, "shared options carry across whichever layout is active")
    check(GlideSettings().applying(GlideLayout.tallOnRight).optionsOnly == GlideSettings(), "options-only strips a layout's size and position back out")

    var edited = GlideConfig()
    edited.updateActive { $0.widthPercent = 55 }
    check(edited.layouts[0].widthPercent == 55 && edited.layouts[1].widthPercent == 34, "editing changes only the active layout")
    edited.updateActive(from: GlideSettings().applying(GlideLayout.tallOnLeft))
    check(edited.layouts[0].widthPercent == 34 && edited.layouts[0].horizontalBias == 0 && edited.layouts[0].name == "Front and centre",
          "copying a captured window into the active layout keeps its name")

    var grown = GlideConfig()
    grown.updateActive { $0.heightPercent = 61 }
    grown.addLayout()
    check(grown.layouts.count == 4 && grown.activeName == "Front and centre copy" && grown.activeIndex == 1, "New adds a copy right after the active layout and selects it")
    check(grown.activeLayout.heightPercent == 61, "...and the copy has the same size and position")
    grown.setActive("Front and centre")
    grown.addLayout()
    check(grown.activeName == "Front and centre copy 2", "a second copy gets a number so names stay unique")
    check(Set(grown.layouts.map { $0.name }).count == grown.layouts.count, "no two layouts ever share a name")

    var shrunk = GlideConfig()
    shrunk.setActive("Tall on the right")
    check(shrunk.deleteActive() && shrunk.layouts.count == 2 && shrunk.activeName == "Tall on the left", "deleting picks the next layout along")
    shrunk.setActive("Tall on the left")
    check(shrunk.deleteActive() && shrunk.activeName == "Front and centre", "deleting the last in the list falls back to the one before it")
    check(!shrunk.deleteActive() && shrunk.layouts.count == 1, "the last remaining layout can't be deleted")

    var renamed = GlideConfig()
    renamed.renameActive(to: "  Working  ")
    check(renamed.activeName == "Working" && renamed.layouts[0].name == "Working", "renaming trims spaces and keeps the layout active")
    renamed.setActive("Tall on the left")
    renamed.renameActive(to: "Working")
    check(renamed.activeName == "Working 2", "renaming to a name already in use adds a number")
    renamed.renameActive(to: "   ")
    check(renamed.activeName == "Layout", "a blank name becomes Layout")

    check(GlideLayout.factoryDefault(forName: "Tall on the right").widthPercent == 34, "reset-to-default for a built-in layout uses that layout's own values")
    check(GlideLayout.factoryDefault(forName: "My own layout").widthPercent == 72, "reset-to-default for your own layout uses Front and centre's values")
    check(GlideLayout.uniqueName("Spare", among: ["Spare", "Spare 2"]) == "Spare 3", "unique names skip the numbers already taken")

    let converted = GlideLayout(name: "x", widthPercent: 72, heightPercent: 78, widthPoints: 720, heightPoints: 403, horizontalBias: 0.5, verticalBias: 0.5)
        .convertingFixedSizes(availableWidth: 1440, availableHeight: 805)
    check(converted.widthPercent == 50 && converted.heightPercent == 50 && converted.widthPoints == nil && converted.heightPoints == nil,
          "fixed point sizes are converted to percentages")

    print("Older config files")
    let older = loadConfig("{\"widthPercent\": 90, \"heightPercent\": 95, \"horizontalBias\": 0.3, \"verticalBias\": 0.7, \"animationSeconds\": 0.5, \"easing\": \"linear\"}")
    check(older?.layouts.count == 3 && older?.layouts[0].name == "Front and centre", "an older single-layout file keeps its placement as Front and centre and gains the two side layouts")
    check(older?.layouts[0].widthPercent == 90 && older?.layouts[0].heightPercent == 95 && older?.layouts[0].horizontalBias == 0.3 && older?.layouts[0].verticalBias == 0.7,
          "...with your old size and position intact")
    check(older?.options.animationSeconds == 0.5 && older?.options.easing == .linear && older?.activeName == "Front and centre", "...your motion options carried over, and it stays the active layout")
    let messy = loadConfig("{\"activeLayout\": \"A 2\", \"layouts\": [{\"name\": \"A\", \"widthPercent\": 50}, {\"name\": \"A\", \"heightPercent\": 60}, \"junk\", {\"widthPercent\": 5}]}")
    check(messy?.layouts.map { $0.name } == ["A", "A 2", "Layout 3"], "layouts with clashing or missing names are tidied, and junk entries are dropped")
    check(messy?.layouts[2].widthPercent == 20 && messy?.activeName == "A 2", "...values are clamped and the active layout is found by name")
    check(loadConfig("{\"layouts\": []}")?.layouts == GlideLayout.factoryLayouts, "an empty layout list falls back to the built-in layouts")
    check(loadConfig("{\"layouts\": [{\"name\": \"Only\"}], \"activeLayout\": \"Gone\"}")?.activeName == "Only", "an active layout that doesn't exist falls back to the first one")
    check(loadConfig("{}")?.layouts.count == 3, "an empty file still gives a sensible set of layouts")

    print("Cascading next to an edge")
    let tallRight = GlideLayout.tallOnRight
    let tallSettings = GlideSettings().applying(tallRight)
    let tallSize = Placement.targetSize(in: visible, settings: tallSettings)
    let tallBase = Placement.baseOrigin(in: visible, size: tallSize, settings: tallSettings)
    check(sameRect(CGRect(origin: tallBase, size: tallSize), 950, 25, 490, 805), "Tall on the right is 490 wide, full height, against the right edge")
    let tallNext = Placement.cascadedOrigin(base: tallBase, size: tallSize, in: visible, step: 26, occupied: [tallBase])
    check(same(tallNext.x, 924) && same(tallNext.y, 25), "a second tall window on the right steps left, not down")
    let tallLeftSettings = GlideSettings().applying(GlideLayout.tallOnLeft)
    let tallLeftBase = Placement.baseOrigin(in: visible, size: tallSize, settings: tallLeftSettings)
    let tallLeftNext = Placement.cascadedOrigin(base: tallLeftBase, size: tallSize, in: visible, step: 26, occupied: [tallLeftBase])
    check(same(tallLeftBase.x, 0) && same(tallLeftNext.x, 26) && same(tallLeftNext.y, 25), "on the left it steps right")
    let fullArea = Placement.cascadedOrigin(base: CGPoint(x: 0, y: 25), size: CGSize(width: 1440, height: 805), in: visible, step: 26, occupied: [CGPoint(x: 0, y: 25)])
    check(same(fullArea.x, 0) && same(fullArea.y, 25), "a window filling the whole area has nowhere to cascade, so it stays put")


    print("Reading a window back into settings")
    let captured = Placement.settings(matching: CGRect(x: 202, y: 99, width: 1037, height: 628), in: visible, from: defaults)
    check(captured == defaults, "capturing the default placement gives back the default settings")
    var wanted = GlideSettings()
    wanted.widthPercent = 90
    wanted.heightPercent = 95
    wanted.horizontalBias = 0.3
    wanted.verticalBias = 0.7
    let wantedFrame = Placement.plan(currentFrame: CGRect(x: 10, y: 40, width: 400, height: 300),
                                     screenFrames: [CGRect(x: 0, y: 0, width: 1440, height: 900)],
                                     visibleFrames: [visible], otherWindowOrigins: [], settings: wanted)
    check(wantedFrame != nil && sameRect(wantedFrame!, 43, 53, 1296, 765), "90% x 95% with bias 0.3 / 0.7 lands at (43, 53), 1296 x 765")
    let recovered = Placement.settings(matching: wantedFrame!, in: visible, from: defaults)
    check(recovered.widthPercent == 90 && recovered.heightPercent == 95 && recovered.horizontalBias == 0.3 && recovered.verticalBias == 0.7,
          "reading that window back recovers 90 / 95 / 0.3 / 0.7")
    let replanned = Placement.plan(currentFrame: CGRect(x: 10, y: 40, width: 400, height: 300),
                                   screenFrames: [CGRect(x: 0, y: 0, width: 1440, height: 900)],
                                   visibleFrames: [visible], otherWindowOrigins: [], settings: recovered)
    check(replanned != nil && sameRect(replanned!, 43, 53, 1296, 765), "...and planning from the recovered settings gives the same window")
    var withPoints = GlideSettings()
    withPoints.widthPoints = 1000
    withPoints.heightPoints = 500
    let cleared = Placement.settings(matching: CGRect(x: 100, y: 100, width: 800, height: 500), in: visible, from: withPoints)
    check(cleared.widthPoints == nil && cleared.heightPoints == nil, "capturing clears fixed point sizes")
    var untouched = GlideSettings()
    untouched.animationSeconds = 0.9
    untouched.easing = .linear
    untouched.cascadeStepPoints = 40
    let kept = Placement.settings(matching: CGRect(x: 100, y: 100, width: 800, height: 500), in: visible, from: untouched)
    check(kept.animationSeconds == 0.9 && kept.easing == .linear && kept.cascadeStepPoints == 40, "capturing leaves motion settings alone")
    let fullScreenish = Placement.settings(matching: visible, in: visible, from: defaults)
    check(fullScreenish.widthPercent == 100 && fullScreenish.heightPercent == 100 && fullScreenish.horizontalBias == 0.5 && fullScreenish.verticalBias == 0.5,
          "a window filling the usable area reads back as 100% x 100%, centred")
    let oversized = Placement.settings(matching: CGRect(x: -50, y: 0, width: 2000, height: 1200), in: visible, from: defaults)
    check(oversized.widthPercent == 100 && oversized.heightPercent == 100, "an oversized window is clamped to 100%")
    let tiny = Placement.settings(matching: CGRect(x: 0, y: 25, width: 100, height: 100), in: visible, from: defaults)
    check(tiny.widthPercent == 20 && tiny.heightPercent == 20 && tiny.horizontalBias == 0 && tiny.verticalBias == 0,
          "a tiny window in the top-left corner reads back as the minimum size, bias 0 / 0")
    let secondVisible = CGRect(x: 1440, y: 0, width: 1920, height: 1050)
    let onSecond2 = Placement.settings(matching: CGRect(x: 1440 + 480, y: 0 + 105, width: 960, height: 525), in: secondVisible, from: defaults)
    check(onSecond2.widthPercent == 50 && onSecond2.heightPercent == 50 && onSecond2.horizontalBias == 0.5 && onSecond2.verticalBias == 0.2,
          "position is measured within the window's own screen (second display)")

    print("Get Info filter")
    check(defaults.titleIsSkipped("Desktop Info"), "Get Info for a folder (\"Desktop Info\") is skipped")
    check(defaults.titleIsSkipped("3 Items Info"), "Get Info for several items is skipped")
    check(defaults.titleIsSkipped("Macintosh HD Info"), "Get Info for a disk is skipped")
    check(!defaults.titleIsSkipped("Desktop"), "an ordinary folder window is not skipped")
    check(!defaults.titleIsSkipped("Info"), "a folder simply called Info is not skipped by the title rule")
    check(!defaults.titleIsSkipped("Information"), "the word Information doesn't match")
    var noFilter = GlideSettings()
    noFilter.skipTitlesEndingWith = []
    check(!noFilter.titleIsSkipped("Desktop Info"), "an empty list turns the filter off")
    check(parse("{\"skipTitlesEndingWith\": [\" Info\", \" Informationen\", 7, \"\"]}")?.skipTitlesEndingWith == [" Info", " Informationen"],
          "the skip list keeps real strings and drops numbers and blanks")
    check(parse("{\"skipTitlesEndingWith\": \"oops\"}") == GlideSettings(), "a skip list of the wrong type falls back to the default")
    check(defaultConfig.jsonString().contains("\"skipTitlesEndingWith\": [\" Info\"]"), "the default file lists the Get Info rule")

    print("Only resize small windows")
    let layoutSize = CGSize(width: 1037, height: 628)
    check(GlideSettings().onlySmallWindows && GlideSettings().smallWindowPercent == 80, "it is on by default, at 80% of the layout size")
    check(Placement.isBigEnough(CGRect(x: 0, y: 0, width: 900, height: 600), target: layoutSize, percent: 80), "a 900 x 600 window is big enough for a 1037 x 628 layout")
    check(Placement.isBigEnough(CGRect(x: 0, y: 0, width: 1037, height: 628), target: layoutSize, percent: 80), "a window exactly the layout size is big enough")
    check(Placement.isBigEnough(CGRect(x: 0, y: 0, width: 1400, height: 780), target: layoutSize, percent: 80), "a window bigger than the layout is big enough")
    check(!Placement.isBigEnough(CGRect(x: 0, y: 0, width: 700, height: 450), target: layoutSize, percent: 80), "a small default-style window (700 x 450) is not big enough")
    check(!Placement.isBigEnough(CGRect(x: 0, y: 0, width: 800, height: 600), target: layoutSize, percent: 80), "too narrow counts as small even if tall enough")
    check(!Placement.isBigEnough(CGRect(x: 0, y: 0, width: 1300, height: 400), target: layoutSize, percent: 80), "too short counts as small even if wide enough")
    check(!Placement.isBigEnough(CGRect(x: 0, y: 0, width: 1030, height: 620), target: layoutSize, percent: 100), "at 100% a window even slightly under the layout is small")
    let tallSize2 = CGSize(width: 490, height: 805)
    check(!Placement.isBigEnough(CGRect(x: 0, y: 0, width: 800, height: 500), target: tallSize2, percent: 80), "a default-style window is small next to a full-height layout")
    check(Placement.isBigEnough(CGRect(x: 950, y: 25, width: 490, height: 805), target: tallSize2, percent: 80), "a window already tall on the side is big enough for the tall layout")
    check(Placement.isBigEnough(CGRect(x: 0, y: 25, width: 1200, height: 790), target: tallSize2, percent: 80), "a big window is left alone even when a tall layout is active")
    let smallCfg = loadConfig("{\"onlySmallWindows\": false, \"smallWindowPercent\": 5}")
    check(smallCfg?.options.onlySmallWindows == false && smallCfg?.options.smallWindowPercent == 30, "the checkbox is read, and the percentage is clamped to 30-100")
    check(loadConfig("{\"smallWindowPercent\": 900}")?.options.smallWindowPercent == 100, "a percentage over 100 is clamped")
    check(loadConfig("{}")?.options.onlySmallWindows == true, "an older config with no such key gets the option switched on")

    print("Solitaire mode")
    check(GlideSettings().solitaireMode == false, "Solitaire mode is off by default")
    check(parse("{\"solitaireMode\": true}")?.solitaireMode == true, "solitaireMode flag is read")
    let card = Placement.Solitaire.cardFrame(from: CGRect(x: 100, y: 100, width: 1100, height: 700), in: visible)
    check(card.width <= visible.width * 0.45 + 1 && card.height <= visible.height * 0.45 + 1, "large windows shrink to bouncy card proportions")
    let floorStart = Placement.Solitaire.State(frame: CGRect(x: 200, y: visible.maxY - card.height - 2, width: card.width, height: card.height), vx: 300, vy: 400)
    let bouncedFloor = Placement.Solitaire.step(floorStart, in: visible, dt: 0.02, kickSpeed: { 750 }, nudgeVx: { -400 })
    check(bouncedFloor.frame.maxY <= visible.maxY && bouncedFloor.vy < 0, "hitting the bottom edge bounces upward")
    let weakFloor = Placement.Solitaire.State(frame: CGRect(x: 200, y: visible.maxY - card.height, width: card.width, height: card.height), vx: 50, vy: 100)
    let kicked = Placement.Solitaire.step(weakFloor, in: visible, dt: 0.02, kickSpeed: { 750 }, nudgeVx: { -400 })
    check(kicked.vy == -750 && kicked.vx == -400, "slow bounces get a fresh Solitaire kick")
    let rightWall = Placement.Solitaire.State(frame: CGRect(x: visible.maxX - card.width, y: 200, width: card.width, height: card.height), vx: 500, vy: 0)
    let bouncedWall = Placement.Solitaire.step(rightWall, in: visible, dt: 0.02, kickSpeed: { 750 }, nudgeVx: { -400 })
    check(bouncedWall.frame.maxX <= visible.maxX && bouncedWall.vx < 0, "hitting the right edge bounces left")

    print("")
    print("\(checks - failures)/\(checks) checks passed")
    return failures == 0 ? 0 : 1
}

exit(runAllTests())
