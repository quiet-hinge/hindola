import XCTest
import HindolaCore
import HindolaEngine
@testable import HindolaSim

/// A quick slice of the simulation for every test run; the full sweep is
/// `swift run hindola-sim`.
final class SimTests: XCTestCase {
    func testRandomScenariosKeepTheRules() {
        var failures: [String] = []
        for seed in UInt64(1)...25 {
            let r = Runner(Generator.scenario(seed: seed, steps: 30))
            r.run()
            if let v = r.violations.first { failures.append("seed \(seed) step \(v.step) [\(v.kind)] \(v.detail)") }
        }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }

    /// Shrunk reproductions of bugs the sweep found; each must stay clean.
    func testFixedReproductionsStayClean() throws {
        let repros: [String] = [
        // seed 49: a hidden window must not return to a strip on a Space switch
        #"{"animate":true,"centering":"never","displayConfig":2,"loop":false,"seed":49,"startApps":[6,6,2],"steps":[{"space":{"_0":1}},{"hide":{"app":1}},{"pause":{}},{"displays":{"config":4}},{"space":{"_0":0}},{"openWindow":{"app":7}}]}"#,
        // seed 200: a window leaving full screen after Hindola restarted is adopted
        #"{"animate":true,"centering":"always","displayConfig":3,"loop":false,"seed":200,"startApps":[2,3,5,2],"steps":[{"openWindow":{"app":4}},{"swipe":{"dx":668,"flick":false,"onTitleBar":true,"vertical":false}},{"close":{"window":8}},{"close":{"window":4}},{"close":{"window":7}},{"launch":{"kind":5}},{"close":{"window":7}},{"close":{"window":4}},{"fullScreen":{"window":8}},{"relaunch":{}},{"fullScreen":{"window":1}}]}"#,
        // seed 31: a window held back during a mouse-down edit catches up
        #"{"animate":true,"centering":"onOverflow","displayConfig":2,"loop":true,"seed":31,"startApps":[4,4,4,2],"steps":[{"pause":{}},{"resize":{"width":995,"window":1}},{"launch":{"kind":0}},{"resume":{}},{"key":{"_0":"cycleWidth"}},{"resize":{"width":771,"window":10}}]}"#,
        // seed 6: a display change keeps the focused window focused
        #"{"animate":true,"centering":"onOverflow","displayConfig":4,"loop":false,"seed":6,"startApps":[0,0,4],"steps":[{"drag":{"dx":-417,"dy":-77,"window":2}},{"openWindow":{"app":1}},{"displays":{"config":2}}]}"#,
        // seed 12: quiet session restore keeps the front window focused
        #"{"animate":false,"centering":"never","displayConfig":1,"loop":false,"seed":12,"startApps":[1,7,6,2,1],"steps":[{"hide":{"app":4}},{"close":{"window":9}},{"key":{"_0":"sendToNextDisplay"}},{"relaunch":{}},{"key":{"_0":"toggleFloat"}},{"openWindow":{"app":0}},{"launch":{"kind":7}},{"displays":{"config":3}}]}"#,
        // seed 305: a window leaving full screen does not steal strip focus
        #"{"animate":false,"centering":"never","displayConfig":2,"loop":true,"seed":305,"startApps":[5,3,6,5,5],"steps":[{"displays":{"config":3}},{"click":{"window":1}},{"launch":{"kind":5}},{"openWindow":{"app":2}},{"minimize":{"window":10}},{"openWindow":{"app":0}},{"fullScreen":{"window":1}},{"key":{"_0":"stackLeft"}},{"key":{"_0":"center"}},{"restoreMinimized":{"window":3}},{"fullScreen":{"window":1}}]}"#,
        // seed 59: session restore skips windows on another Space
        #"{"animate":true,"centering":"onOverflow","displayConfig":1,"loop":false,"seed":59,"startApps":[6,5,6,5],"steps":[{"launch":{"kind":3}},{"relaunch":{}},{"space":{"_0":1}},{"swipe":{"dx":15,"flick":true,"onTitleBar":true,"vertical":true}},{"swipe":{"dx":-448,"flick":false,"onTitleBar":true,"vertical":false}},{"key":{"_0":"toggleFloat"}},{"key":{"_0":"moveLeft"}},{"quit":{"app":3}},{"openWindow":{"app":7}},{"unhide":{"app":6}},{"resize":{"width":1137,"window":0}},{"swipe":{"dx":737,"flick":false,"onTitleBar":false,"vertical":false}},{"openWindow":{"app":7}},{"close":{"window":11}},{"quit":{"app":5}},{"unhide":{"app":5}},{"key":{"_0":"sendToNextDisplay"}},{"key":{"_0":"focusUp"}},{"click":{"window":1}},{"wheel":{"delta":14}},{"pause":{}},{"click":{"window":8}},{"key":{"_0":"toggleFloat"}},{"close":{"window":5}},{"key":{"_0":"toggleLink"}},{"unhide":{"app":6}},{"key":{"_0":"toggleLink"}},{"space":{"_0":0}}]}"#,
        // seed 33: resume ignores a full-screen window when noting originals
        #"{"animate":true,"centering":"onOverflow","displayConfig":3,"loop":true,"seed":33,"startApps":[2,1],"steps":[{"space":{"_0":1}},{"launch":{"kind":5}},{"openWindow":{"app":6}},{"pause":{}},{"fullScreen":{"window":7}},{"resume":{}},{"displays":{"config":1}},{"fullScreen":{"window":5}},{"openWindow":{"app":1}},{"launch":{"kind":2}}]}"#,
        // seed 733: restore after a display change lands below the menu bar
        #"{"animate":true,"centering":"never","displayConfig":0,"loop":true,"seed":733,"startApps":[4,3,0,3],"steps":[{"openWindow":{"app":6}},{"swipe":{"dx":225,"flick":false,"onTitleBar":true,"vertical":false}},{"resize":{"width":1068,"window":4}},{"swipe":{"dx":-390,"flick":false,"onTitleBar":true,"vertical":false}},{"key":{"_0":"toggleFloat"}},{"displays":{"config":2}},{"drag":{"dx":385,"dy":42,"window":11}},{"key":{"_0":"toggleFloat"}},{"close":{"window":10}},{"openWindow":{"app":2}},{"drag":{"dx":254,"dy":-98,"window":5}},{"relaunch":{}},{"displays":{"config":1}}]}"#,
        // seed 15: full screen exit after a display change is clamped
        #"{"animate":true,"centering":"never","displayConfig":3,"loop":false,"seed":15,"startApps":[4,1,1,7,6],"steps":[{"openWindow":{"app":1}},{"close":{"window":2}},{"fullScreen":{"window":8}},{"key":{"_0":"fullWidth"}},{"openWindow":{"app":4}},{"wheel":{"delta":-5}},{"wheel":{"delta":-15}},{"key":{"_0":"moveLeft"}},{"fullScreen":{"window":8}},{"displays":{"config":1}},{"relaunch":{}},{"pause":{}},{"openWindow":{"app":0}},{"fullScreen":{"window":3}}]}"#,
        // seed 21: stacked minimums settle in turn (Notes 680 with two 200 px windows) and fall back to tabs
        #"{"animate":false,"centering":"onOverflow","displayConfig":4,"loop":false,"seed":21,"startApps":[5,7,0,5,9],"steps":[{"openWindow":{"app":3}},{"quit":{"app":6}},{"close":{"window":3}},{"key":{"_0":"stackLeft"}},{"resize":{"width":539,"window":6}},{"key":{"_0":"stackRight"}}]}"#,
        // seed 30038: several apps with unknown minimums after a display change are learned together
        #"{"animate":true,"centering":"always","displayConfig":2,"loop":true,"seed":30038,"startApps":[3,5,2,2,10],"steps":[{"launch":{"kind":8}},{"swipe":{"dx":261,"flick":false,"onTitleBar":true,"vertical":false}},{"displays":{"config":0}}]}"#,
        // seed 9183: a parked window landing at a rounded size during a user resize is not a drag
        #"{"animate":true,"centering":"always","displayConfig":1,"loop":true,"seed":9183,"startApps":[8,1,1],"steps":[{"hide":{"app":0}},{"openWindow":{"app":2}},{"hide":{"app":5}},{"launch":{"kind":8}},{"resize":{"width":1111,"window":7}},{"displays":{"config":2}}]}"#,
        // seed 517: a full-width Terminal (wider than its slot) peeking at the left edge covers its neighbour
        #"{"animate":true,"centering":"always","displayConfig":0,"loop":true,"seed":517,"startApps":[6,4,4,10,8],"steps":[{"close":{"window":5}},{"displays":{"config":1}},{"close":{"window":1}},{"key":{"_0":"fullWidth"}},{"close":{"window":0}},{"relaunch":{}},{"launch":{"kind":8}},{"key":{"_0":"focusFirst"}},{"openWindow":{"app":7}},{"key":{"_0":"focusLast"}}]}"#,
        // seed 4180: a window that rounds up, peeking at the left edge, lands at its slot width
        #"{"animate":true,"centering":"never","displayConfig":0,"loop":false,"seed":4180,"startApps":[0,2],"steps":[{"minimize":{"window":9}},{"relaunch":{}},{"openWindow":{"app":7}},{"openWindow":{"app":5}},{"stackApp":{"app":7}},{"launch":{"kind":8}},{"restoreMinimized":{"window":11}},{"key":{"_0":"cycleWidthBack"}},{"openWindow":{"app":5}},{"swipe":{"dx":-671,"flick":false,"onTitleBar":true,"vertical":false}}]}"#,
        // seed 2641: a left-edge sliver placed by its real width does not glide forever
        #"{"animate":true,"centering":"always","displayConfig":3,"loop":false,"seed":2641,"startApps":[2,2,3],"steps":[{"displays":{"config":1}},{"key":{"_0":"tidy"}},{"close":{"window":5}},{"drag":{"dx":213,"dy":-30,"window":2}},{"swipe":{"dx":695,"flick":false,"onTitleBar":true,"vertical":false}},{"key":{"_0":"focusUp"}},{"drag":{"dx":-590,"dy":-92,"window":4}},{"launch":{"kind":6}},{"openWindow":{"app":1}}]}"#,
        // seed 424799: a window found by the sweep after resume does not take focus from the window you're in
        #"{"animate":true,"centering":"onOverflow","displayConfig":0,"loop":true,"seed":424799,"startApps":[5,9,1,7],"steps":[{"close":{"window":0}},{"key":{"_0":"moveLeft"}},{"swipe":{"dx":-383,"flick":true,"onTitleBar":true,"vertical":false}},{"minimize":{"window":10}},{"retitle":{"window":8}},{"close":{"window":10}},{"close":{"window":0}},{"pause":{}},{"key":{"_0":"undo"}},{"resize":{"width":647,"window":1}},{"quit":{"app":0}},{"click":{"window":4}},{"key":{"_0":"focusLast"}},{"retitle":{"window":0}},{"hide":{"app":4}},{"openWindow":{"app":4}},{"key":{"_0":"toggleZoom"}},{"unhide":{"app":3}},{"unhide":{"app":6}},{"hide":{"app":0}},{"swipe":{"dx":-524,"flick":false,"onTitleBar":true,"vertical":false}},{"openWindow":{"app":2}},{"swipe":{"dx":-48,"flick":false,"onTitleBar":true,"vertical":false}},{"wheel":{"delta":9}},{"restoreMinimized":{"window":3}},{"resume":{}}]}"#,
        ]
        for json in repros {
            let scenario = try JSONDecoder().decode(Scenario.self, from: Data(json.utf8))
            let r = Runner(scenario)
            r.run()
            XCTAssertTrue(r.violations.isEmpty, "seed \(scenario.seed): \(r.violations.first.map { "step \($0.step) [\($0.kind)] \($0.detail)" } ?? "")")
        }
    }

    /// A simulated Mac with three plain apps, Hindola running, no animation.
    private func desk(displays config: Int = 0) -> (World, SimHost, Engine) {
        let world = World(displays: Catalog.displays(config))
        let host = SimHost()
        host.settings.animate = false
        let engine = Engine(platform: SimPlatform(world: world), host: host)
        world.onLaunch = { app in engine.appLaunched(AppRef(pid: app.pid, bundleID: app.bundleID, name: app.name, regular: true)) }
        world.onActivate = { pid in engine.appActivated(pid) }
        world.onScreens = { engine.screensChanged() }
        for n in 0..<3 { world.launch(bundleID: "test.app\(n)", name: "App \(n)") }
        world.run(for: 0.5)
        engine.start()
        world.run(for: 2)
        return (world, host, engine)
    }

    /// A "Writing desk" project: three apps at a third of the screen each.
    private func writingDesk(_ world: World) -> Project {
        Project(name: "Writing desk", slots: (3..<6).map {
            Project.Slot(bundleID: "test.app\($0)", appName: "App \($0)", title: nil, width: 1.0 / 3, column: $0 - 3)
        })
    }

    /// Recalling a Project ends with its windows from the left edge of the
    /// visible area, all on screen, the first focused, wherever focus and
    /// the strip's scroll were before.
    func testProjectRecallStartsAtTheLeftEdgeWhateverTheFocus() throws {
        for focusStep in 0..<6 {
            for centering in [Centering.never, .onOverflow] {
                let (world, host, engine) = desk()
                host.settings.layout.centering = centering
                engine.settingsChanged()
                for n in 3..<6 { world.launch(bundleID: "test.app\(n)", name: "App \(n)") }
                for n in 6..<9 { world.launch(bundleID: "test.app\(n)", name: "App \(n)") }
                world.run(for: 2)
                let project = writingDesk(world)
                engine.perform(.focusFirst)
                for _ in 0..<focusStep { engine.perform(.focusRight); world.run(for: 0.5) }
                world.run(for: 1)
                engine.open(project)
                world.run(for: 2)
                let display = world.displays[0]
                let wins = (3..<6).map { n in world.allWindows.first { $0.app.bundleID == "test.app\(n)" }! }
                let label = "focus step \(focusStep), \(centering)"
                for w in wins {
                    XCTAssertTrue(display.visible.contains(w.trueFrame), "\(label): \(w.title) at \(w.trueFrame)")
                }
                XCTAssertEqual(wins[0].trueFrame.minX, display.visible.minX + 10, accuracy: 1, label)
                XCTAssertTrue(wins[0].trueFrame.maxX < wins[1].trueFrame.minX && wins[1].trueFrame.maxX < wins[2].trueFrame.minX, label)
                XCTAssertTrue(world.frontmost === wins[0].app, label)
                let snap = engine.snapshot()
                XCTAssertEqual(snap.strips[display.id]?.focusedWindow.flatMap { snap.tracked[$0] }.map { $0.isSame(wins[0]) }, true, label)
            }
        }
    }

    /// Same, when the project's apps have to be launched first.
    func testProjectRecallLaunchingAppsStartsAtTheLeftEdge() throws {
        for focusStep in [0, 1, 2] {
            let (world, _, engine) = desk()
            for n in 6..<9 { world.launch(bundleID: "test.app\(n)", name: "App \(n)") }
            world.run(for: 2)
            engine.perform(.focusFirst)
            for _ in 0..<focusStep { engine.perform(.focusRight); world.run(for: 0.5) }
            world.run(for: 1)
            engine.open(writingDesk(world))
            world.run(for: 4)
            let display = world.displays[0]
            let wins = (3..<6).compactMap { n in world.allWindows.first { $0.app.bundleID == "test.app\(n)" } }
            XCTAssertEqual(wins.count, 3)
            for w in wins { XCTAssertTrue(display.visible.contains(w.trueFrame), "focus step \(focusStep): \(w.title) at \(w.trueFrame)") }
            XCTAssertEqual(wins.first?.trueFrame.minX ?? 0, display.visible.minX + 10, accuracy: 1)
            XCTAssertTrue(world.frontmost === wins.first?.app)
        }
    }

    /// Hindola's own windows (a second copy, Sparkle's updater) never join
    /// the strip, however they are found: launch, sweep, Space change,
    /// settings change, reopen.
    func testHindolasOwnWindowsNeverJoinTheStrip() throws {
        let (world, _, engine) = desk()
        let own = world.launch(bundleID: "com.avisekdas.hindola", name: "Hindola")
        let updater = world.launch(bundleID: "org.sparkle-project.Updater", name: "Hindola")
        world.run(for: 4)
        for round in 0..<3 {
            engine.rescan(); engine.settingsChanged(); engine.sweep()
            world.run(for: 4)
            if round == 1 { world.close(own.windows[0]); world.openWindow(in: own, title: "Hindola Settings") }
            if round == 2 { world.openWindow(in: updater, title: "Hindola"); world.openWindow(in: own, title: "Welcome to Hindola") }
        }
        engine.perform(.overview)
        engine.open(writingDesk(world))
        world.run(for: 4)
        let snap = engine.snapshot()
        let tiled = snap.strips.values.flatMap(\.windowIDs).compactMap { snap.tracked[$0]?.bundleID }
        XCTAssertFalse(tiled.contains { $0.hasPrefix("com.avisekdas.hindola") || $0.hasPrefix("org.sparkle-project.") }, "\(tiled)")
        XCTAssertFalse(snap.tracked.values.contains { $0.bundleID?.hasPrefix("com.avisekdas.hindola") == true })
        for w in own.windows + updater.windows { XCTAssertEqual(w.trueFrame.size.width, 900, accuracy: 1, "moved or resized: \(w.trueFrame)") }
    }

    /// Side by side: the focused window and the next one at half width each,
    /// both fully in view, undoable; at the end of the strip the previous one.
    func testSideBySidePairsFocusedWindowWithTheNext() throws {
        let (world, _, engine) = desk()
        for n in 3..<6 { world.launch(bundleID: "test.app\(n)", name: "App \(n)") }
        world.run(for: 2)
        let display = world.displays[0]
        func shown() -> [World.Window] {
            world.allWindows.filter { display.visible.contains($0.trueFrame) }.sorted { $0.trueFrame.minX < $1.trueFrame.minX }
        }
        engine.perform(.focusFirst)
        engine.perform(.focusRight); engine.perform(.focusRight)
        world.run(for: 1)
        let focused = world.frontmost!
        let widthBefore = focused.windows[0].trueFrame.width
        engine.perform(.sideBySide)
        world.run(for: 1)
        var pair = shown()
        XCTAssertEqual(pair.count, 2, "\(pair.map(\.title))")
        XCTAssertTrue(pair.first?.app === focused, "focused one on the left")
        XCTAssertEqual(pair[0].trueFrame.width, pair[1].trueFrame.width, accuracy: 1)
        XCTAssertEqual(pair[0].trueFrame.width, (display.visible.width - 30) / 2, accuracy: 2)
        XCTAssertEqual(pair[0].trueFrame.minX, display.visible.minX + 10, accuracy: 1)
        engine.perform(.undo)
        world.run(for: 1)
        XCTAssertEqual(focused.windows[0].trueFrame.width, widthBefore, accuracy: 1, "undo restores the width")
        // At the last column: pair with the previous one.
        engine.perform(.focusLast)
        world.run(for: 1)
        let last = world.frontmost!
        engine.perform(.sideBySide)
        world.run(for: 1)
        pair = shown()
        XCTAssertEqual(pair.count, 2)
        XCTAssertTrue(pair.last?.app === last)
    }

    /// Switching to an app brings its window next to the one you were in;
    /// "scroll" leaves the order alone; Hindola's own focus moves never reorder.
    func testSwitchingToAnAppBringsItsWindowNextToTheCurrentOne() throws {
        func setup(_ mode: AppSwitch) -> (World, Engine, SimHost) {
            let (world, host, engine) = desk()
            host.settings.appSwitch = mode
            engine.settingsChanged()
            for n in 3..<7 { world.launch(bundleID: "test.app\(n)", name: "App \(n)") }
            world.run(for: 2)
            return (world, engine, host)
        }
        func order(_ engine: Engine, _ world: World) -> [String] {
            let snap = engine.snapshot()
            return snap.strips.values.flatMap(\.windowIDs).compactMap { snap.tracked[$0]?.bundleID }
        }
        let (world, engine, _) = setup(.bringNext)
        engine.perform(.focusFirst)
        world.run(for: 1)
        let before = order(engine, world)
        // Hindola's own focus moves keep the order.
        engine.perform(.focusRight); engine.perform(.focusRight); engine.perform(.focusFirst)
        world.run(for: 2)
        XCTAssertEqual(order(engine, world), before)
        let current = world.frontmost!
        // The user clicks the Dock icon of the last app (its window is off screen).
        let target = world.apps.last!
        XCTAssertFalse(world.displays[0].visible.contains(target.windows[0].trueFrame))
        world.activate(target.windows[0])
        world.run(for: 2)
        let after = order(engine, world)
        let i = after.firstIndex(of: current.bundleID)!
        XCTAssertEqual(after[(i + 1) % after.count], target.bundleID, "\(after)")
        let visible = world.displays[0].visible
        XCTAssertTrue(visible.contains(target.windows[0].trueFrame) && visible.contains(current.windows[0].trueFrame))
        XCTAssertTrue(world.frontmost === target)
        // A window already fully in view is only focused.
        let orderNow = order(engine, world)
        world.activate(current.windows[0])
        world.run(for: 2)
        XCTAssertEqual(order(engine, world), orderNow)
        // "Scroll to where it is" leaves the order alone.
        let (w2, e2, _) = setup(.scrollTo)
        e2.perform(.focusFirst); w2.run(for: 1)
        let o2 = order(e2, w2)
        w2.activate(w2.apps.last!.windows[0]); w2.run(for: 2)
        XCTAssertEqual(order(e2, w2), o2)
    }

    func testAppSwitchPreferenceDefaultsToBringNextForOldSettings() throws {
        let old = try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8))
        XCTAssertEqual(old.appSwitch, .bringNext)
        let scroll = try JSONDecoder().decode(Preferences.self, from: Data(#"{"appSwitch":"scrollTo"}"#.utf8))
        XCTAssertEqual(scroll.appSwitch, .scrollTo)
        let junk = try JSONDecoder().decode(Preferences.self, from: Data(#"{"appSwitch":"nonsense"}"#.utf8))
        XCTAssertEqual(junk.appSwitch, .bringNext)
    }

    /// Dragging a window by its title bar shows where it will land; letting
    /// go drops it there (undoable); Escape puts it back.
    func testDragShowsAnInsertionMarkerAndEscapeCancels() throws {
        func setup() -> (World, Engine, [String], World.Window) {
            let (world, _, engine) = desk()
            for n in 3..<5 { world.launch(bundleID: "test.app\(n)", name: "App \(n)") }
            world.run(for: 2)
            engine.perform(.focusFirst)
            world.run(for: 1)
            let snap = engine.snapshot()
            let order = snap.strips.values.flatMap(\.windowIDs).compactMap { snap.tracked[$0]?.bundleID }
            let first = world.allWindows.first { $0.app.bundleID == order[0] }!
            return (world, engine, order, first)
        }
        func order(_ engine: Engine) -> [String] {
            let snap = engine.snapshot()
            return snap.strips.values.flatMap(\.windowIDs).compactMap { snap.tracked[$0]?.bundleID }
        }
        // Escape cancels.
        var (world, engine, original, window) = setup()
        let home = window.trueFrame
        XCTAssertNil(engine.dropMarker)
        world.drag(window, by: CGPoint(x: 1100, y: 0))
        world.run(for: 0.31)
        let marker = try XCTUnwrap(engine.dropMarker, "marker while dragging")
        XCTAssertTrue(world.displays[0].visible.insetBy(dx: -5, dy: -5).contains(marker), "\(marker)")
        XCTAssertTrue(engine.cancelWindowDrag())
        XCTAssertNil(engine.dropMarker)
        world.run(for: 2)
        XCTAssertEqual(order(engine), original)
        XCTAssertEqual(window.trueFrame.origin.x, home.origin.x, accuracy: 1)
        XCTAssertNil(engine.dropMarker)
        // Letting go drops it where the marker was.
        (world, engine, original, window) = setup()
        world.drag(window, by: CGPoint(x: 1100, y: 0))
        world.run(for: 0.31)
        XCTAssertNotNil(engine.dropMarker)
        world.run(for: 2)
        XCTAssertNil(engine.dropMarker)
        XCTAssertNotEqual(order(engine), original, "dropped further along")
        engine.perform(.undo)
        world.run(for: 1)
        XCTAssertEqual(order(engine), original)
    }

    func testZoomFillsTheScreenAndFollowsFocus() throws {
        let (world, _, engine) = desk()
        let display = world.displays[0]
        let full = display.visible
        func shown() -> [World.Window] {
            world.allWindows.filter { let v = $0.trueFrame.intersection(display.visible); return v.width > 12 && v.height > 12 }
        }
        engine.perform(.toggleZoom)
        world.run(for: 1)
        XCTAssertEqual(shown().count, 1)
        XCTAssertEqual(shown().first?.trueFrame, full)
        let first = shown().first
        engine.perform(.focusRight)
        world.run(for: 1)
        XCTAssertEqual(shown().count, 1)
        XCTAssertEqual(shown().first?.trueFrame, full)
        XCTAssertFalse(shown().first === first)
        engine.perform(.toggleZoom)
        world.run(for: 1)
        XCTAssertGreaterThan(shown().count, 1)
        XCTAssertFalse(shown().contains { $0.trueFrame == full })
    }

    func testFloatRuleLetsGoOfOpenWindowsAndTakesThemBack() throws {
        let (world, host, engine) = desk()
        let window = try XCTUnwrap(world.allWindows.first)
        let before = try XCTUnwrap(engine.snapshot().original.first { World.unwrap(engine.snapshot().tracked[$0.key]!) === window }?.value)
        func tracked() -> Bool { engine.snapshot().tracked.values.contains { World.unwrap($0) === window } }
        XCTAssertTrue(tracked())
        host.settings.rules.append(AppRule(bundleID: window.app.bundleID, name: window.app.name, float: true))
        engine.settingsChanged()
        world.run(for: 1)
        XCTAssertFalse(tracked())
        XCTAssertEqual(window.trueFrame, before)
        host.settings.rules.removeAll { $0.bundleID == window.app.bundleID }
        engine.settingsChanged()
        world.run(for: 1)
        XCTAssertTrue(tracked())
    }

    private func placed(_ engine: Engine) -> Set<WindowID> { Set(engine.snapshot().strips.values.flatMap(\.windowIDs)) }

    func testUndockedWindowsGoHomeOnRedock() throws {
        let (world, _, engine) = desk(displays: 1)
        let laptop = world.displays[0], external = world.displays[1]
        engine.perform(.sendToNextDisplay)
        world.run(for: 1)
        let moved = try XCTUnwrap(world.allWindows.first { external.frame.contains(CGPoint(x: $0.trueFrame.midX, y: $0.trueFrame.midY)) })
        world.setDisplays([laptop])
        world.run(for: 2)
        XCTAssertTrue(laptop.frame.intersects(moved.trueFrame))
        world.setDisplays([laptop, external])
        world.run(for: 2)
        XCTAssertTrue(external.frame.contains(CGPoint(x: moved.trueFrame.midX, y: moved.trueFrame.midY)), "\(moved.trueFrame)")
    }

    func testNoDisplaysForAMomentLosesNothing() throws {
        let (world, _, engine) = desk()
        let laptop = world.displays[0]
        let before = placed(engine)
        world.setDisplays([])
        world.run(for: 0.5)
        XCTAssertEqual(placed(engine), before)
        XCTAssertEqual(engine.snapshot().displays.count, 1)
        world.setDisplays([laptop])
        world.run(for: 3)
        XCTAssertEqual(placed(engine), before)
    }

    func testSlowAppIsPickedUpLater() throws {
        let (world, _, engine) = desk()
        var slow = AppQuirks()
        slow.slowStart = 20
        let app = world.launch(bundleID: "test.slow", name: "Slow", quirks: slow)
        world.run(for: 10)
        let window = try XCTUnwrap(app.windows.first)
        XCTAssertTrue(engine.snapshot().tracked.values.contains { World.unwrap($0) === window })
    }

    private func window(_ engine: Engine, _ w: World.Window) -> WindowID? {
        engine.snapshot().tracked.first { World.unwrap($0.value) === w }?.key
    }

    private func strip(_ engine: Engine) -> Strip { engine.snapshot().strips.values.first ?? Strip() }

    func testUndoStepsBackThroughLayoutChanges() throws {
        let (world, _, engine) = desk()
        let start = strip(engine).columns
        engine.perform(.cycleWidth)
        world.run(for: 1)
        let wider = strip(engine).columns
        XCTAssertNotEqual(wider, start)
        engine.perform(.moveLeft)
        world.run(for: 1)
        XCTAssertNotEqual(strip(engine).columns, wider)
        engine.perform(.focusLeft)  // focus moves are not layout changes
        engine.perform(.undo)
        world.run(for: 1)
        XCTAssertEqual(strip(engine).columns, wider)
        engine.perform(.undo)
        world.run(for: 1)
        XCTAssertEqual(strip(engine).columns, start)
    }

    func testUndoTakesBackAHandResize() throws {
        let (world, _, engine) = desk()
        let start = strip(engine).columns
        let w = try XCTUnwrap(world.allWindows.first { world.displays[0].visible.contains($0.trueFrame) })
        world.activate(w)
        world.resize(w, toWidth: 420)
        world.run(for: 2)
        XCTAssertNotEqual(strip(engine).columns, start)
        engine.perform(.undo)
        world.run(for: 1)
        XCTAssertEqual(strip(engine).columns, start)
    }

    func testUndoSkipsClosedWindowsAndKeepsNewOnes() throws {
        let (world, _, engine) = desk()
        let order = strip(engine).windowIDs
        engine.perform(.moveRight)
        world.run(for: 1)
        XCTAssertNotEqual(strip(engine).windowIDs, order)
        let gone = try XCTUnwrap(world.allWindows.first { window(engine, $0) == order[0] })
        world.close(gone)
        let added = world.openWindow(in: world.apps[1])
        world.run(for: 2)
        let new = try XCTUnwrap(window(engine, added))
        let at = try XCTUnwrap(strip(engine).locate(new)).column
        XCTAssertGreaterThan(at, 0)
        let neighbour = strip(engine).columns[at - 1].activeWindow
        engine.perform(.undo)
        world.run(for: 1)
        let s = strip(engine)
        XCTAssertFalse(s.windowIDs.contains(order[0]))
        XCTAssertEqual(s.windowIDs.filter { $0 != new }, Array(order.dropFirst()))
        // The new window keeps its place: just after the window it opened next to.
        XCTAssertEqual(s.locate(new)?.column, s.locate(neighbour).map { $0.column + 1 })
    }

    func testWindowsFloatByTitleAndComeBack() throws {
        let (world, host, engine) = desk()
        let app = world.apps[0]
        host.settings.rules.append(AppRule(bundleID: app.bundleID, name: app.name, floatTitles: ["meeting"]))
        engine.settingsChanged()
        let w = try XCTUnwrap(app.windows.first)
        let call = world.openWindow(in: app, title: "Weekly Meeting")
        world.run(for: 2)
        XCTAssertNil(window(engine, call), "opens floating")
        XCTAssertNotNil(window(engine, w))
        world.retitle(w, to: "Zoom MEETING")
        world.run(for: 4)
        XCTAssertNil(window(engine, w), "lets go once the title changes")
        world.retitle(w, to: "Notes")
        world.run(for: 4)
        XCTAssertNotNil(window(engine, w), "comes back when the title no longer matches")
    }

    func testStackRuleOpensNewWindowsInTheAppsColumn() throws {
        let (world, host, engine) = desk()
        let app = world.apps[0]
        host.settings.rules.append(AppRule(bundleID: app.bundleID, name: app.name, stack: true))
        engine.settingsChanged()
        let first = try XCTUnwrap(app.windows.first)
        world.activate(world.apps[1].windows[0])
        world.run(for: 1)
        world.activate(first)
        world.run(for: 1)
        let columns = strip(engine).columns.count
        let second = world.openWindow(in: app)
        world.run(for: 2)
        let s = strip(engine)
        XCTAssertEqual(s.columns.count, columns)
        let a = try XCTUnwrap(window(engine, first)), b = try XCTUnwrap(window(engine, second))
        XCTAssertEqual(s.locate(b)?.column, s.locate(a)?.column)
    }

    func testMacOSTilingFloatsTheWindowWhereItLands() throws {
        let (world, _, engine) = desk()
        let visible = world.displays[0].visible
        let w = try XCTUnwrap(world.allWindows.first { visible.contains($0.trueFrame) })
        let id = try XCTUnwrap(window(engine, w))
        let left = CGRect(x: visible.minX, y: visible.minY, width: visible.width / 2, height: visible.height)
        world.activate(w)
        world.tile(w, to: left)
        world.run(for: 2)
        XCTAssertTrue(engine.snapshot().floating.contains(id))
        XCTAssertEqual(w.trueFrame, left)
        XCTAssertFalse(strip(engine).contains(id))
        // By keyboard or the Window menu: no drag, the same result.
        let other = try XCTUnwrap(world.allWindows.first { $0 !== w && visible.intersects($0.trueFrame) && window(engine, $0) != nil })
        let otherID = try XCTUnwrap(window(engine, other))
        let quarter = CGRect(x: visible.midX, y: visible.midY, width: visible.width / 2, height: visible.height / 2)
        world.activate(other)
        world.tile(other, to: quarter, byMouse: false)
        world.run(for: 2)
        XCTAssertTrue(engine.snapshot().floating.contains(otherID))
        XCTAssertEqual(other.trueFrame, quarter)
    }

    /// A macOS zoom (double-click on the title bar, the green button,
    /// Window > Zoom) on a tiled window is Hindola's own zoom: the window
    /// fills the visible area edge to edge and the others are parked; the
    /// next zoom puts the strip back exactly as it was, with no gap and no
    /// overlap, however many times it is repeated.
    func testMacOSZoomTogglesHindolaZoomAndRestoresTheStripExactly() throws {
        struct Case { var name: String; var std: (CGRect, CGRect) -> CGRect; var menu: Bool; var double: Bool }
        let cases = [
            Case(name: "double-click, app zoom narrower than the screen", std: { v, _ in CGRect(x: v.minX + 10, y: v.minY, width: v.width * 0.8, height: v.height) }, menu: false, double: true),
            Case(name: "double-click, app zoom is the whole screen", std: { v, _ in v }, menu: false, double: true),
            Case(name: "green button, app zoom is the whole screen", std: { v, _ in v }, menu: false, double: false),
            Case(name: "green button, app zoom narrower", std: { v, _ in CGRect(x: v.minX + 10, y: v.minY, width: v.width * 0.8, height: v.height) }, menu: false, double: false),
            Case(name: "Window > Zoom, narrower", std: { v, _ in CGRect(x: v.minX + 10, y: v.minY, width: v.width * 0.8, height: v.height) }, menu: true, double: false),
            Case(name: "Window > Zoom, whole screen", std: { v, _ in v }, menu: true, double: false),
            Case(name: "green button, app zoom keeps the width and differs by 10 pt", std: { v, cur in CGRect(x: cur.minX, y: v.minY, width: cur.width, height: v.height) }, menu: false, double: false),
            Case(name: "double-click, app zoom 6 pt taller", std: { _, cur in CGRect(x: cur.minX, y: cur.minY, width: cur.width, height: cur.height + 6) }, menu: false, double: true),
        ]
        for c in cases {
            let (world, host, engine) = desk()
            host.settings.layout.loop = false
            engine.settingsChanged()
            world.run(for: 1)
            let display = world.displays[0]
            let visible = display.visible
            world.run(for: 1)
            engine.perform(.focusFirst)
            world.run(for: 1)
            let w = try XCTUnwrap(world.allWindows.first { abs($0.trueFrame.minX - 10) < 2 })
            let first = try XCTUnwrap(window(engine, w))
            world.activate(w)
            world.run(for: 1)
            func frames() -> [Int: CGRect] { Dictionary(uniqueKeysWithValues: world.allWindows.map { ($0.serial, $0.trueFrame) }) }
            let before = frames(), stripBefore = strip(engine)
            let std = c.std(visible, w.trueFrame)
            for cycle in 1...4 {
                world.macOSZoom(w, std: std, fromMenu: c.menu, doubleClick: c.double)
                world.run(for: 3)
                XCTAssertTrue(engine.snapshot().zoomed.contains(display.id), "\(c.name) \(cycle): not zoomed")
                XCTAssertFalse(engine.snapshot().floating.contains(first), "\(c.name) \(cycle): floated")
                XCTAssertEqual(w.trueFrame, visible, "\(c.name) \(cycle): not edge to edge")
                let others = world.allWindows.filter { $0 !== w && $0.trueFrame.intersection(visible).width > 12 && $0.trueFrame.intersection(visible).height > 12 }
                XCTAssertTrue(others.isEmpty, "\(c.name) \(cycle): windows showing behind the zoom")
                world.macOSZoom(w, std: std, fromMenu: c.menu, doubleClick: c.double)
                world.run(for: 3)
                XCTAssertFalse(engine.snapshot().zoomed.contains(display.id), "\(c.name) \(cycle): still zoomed")
                XCTAssertFalse(engine.snapshot().floating.contains(first), "\(c.name) \(cycle): floated after")
                XCTAssertEqual(frames(), before, "\(c.name) \(cycle): strip not restored")
                XCTAssertEqual(strip(engine).columns, stripBefore.columns, "\(c.name) \(cycle): columns changed")
                XCTAssertEqual(strip(engine).offset, stripBefore.offset, accuracy: 0.01, "\(c.name) \(cycle): scrolled")
            }
        }
    }

    /// Control-Option-Z and a macOS zoom share one state: one ends what the other began.
    func testKeyboardZoomAndMacOSZoomAgree() throws {
        let (world, _, engine) = desk()
        let display = world.displays[0]
        let w = try XCTUnwrap(world.frontmost?.focused)
        engine.perform(.toggleZoom)
        world.run(for: 1)
        XCTAssertTrue(engine.snapshot().zoomed.contains(display.id))
        world.macOSZoom(w, std: display.visible.insetBy(dx: 100, dy: 0), doubleClick: true)
        world.run(for: 3)
        XCTAssertFalse(engine.snapshot().zoomed.contains(display.id))
    }

    /// A terminal rounds to whole characters: zoomed it is within a few
    /// points of the full area, and zooming out and in again is stable.
    func testMacOSZoomOfASteppedAppIsStable() throws {
        let (world, host, engine) = desk()
        host.settings.layout.loop = false
        engine.settingsChanged()
        var terminal = AppQuirks()
        terminal.stepWidth = 8; terminal.roundWidthDown = true; terminal.stepHeight = 16
        _ = world.launch(bundleID: "test.term", name: "Term", quirks: terminal)
        world.run(for: 2)
        let display = world.displays[0]
        let w = try XCTUnwrap(world.allWindows.first { $0.app.bundleID == "test.term" })
        world.activate(w)
        world.run(for: 1)
        func shown() -> [World.Window] { world.allWindows.filter { let v = $0.trueFrame.intersection(display.visible); return v.width > 12 && v.height > 12 } }
        let id = try XCTUnwrap(window(engine, w))
        let before = shown().count
        for cycle in 1...4 {
            world.macOSZoom(w, std: display.visible.insetBy(dx: 100, dy: 0), doubleClick: true)
            world.run(for: 3)
            XCTAssertTrue(engine.snapshot().zoomed.contains(display.id), "cycle \(cycle)")
            XCTAssertEqual(shown().count, 1, "cycle \(cycle): \(shown().map(\.trueFrame))")
            XCTAssertGreaterThan(w.trueFrame.width, display.visible.width - 30, "cycle \(cycle)")
            XCTAssertFalse(engine.snapshot().floating.contains(id))
            world.macOSZoom(w, std: display.visible.insetBy(dx: 100, dy: 0), doubleClick: true)
            world.run(for: 3)
            XCTAssertFalse(engine.snapshot().zoomed.contains(display.id), "cycle \(cycle)")
            XCTAssertEqual(shown().count, before, "cycle \(cycle)")
            let rects = shown().map(\.trueFrame).sorted { $0.minX < $1.minX }
            for (a, b) in zip(rects, rects.dropFirst()) { XCTAssertLessThanOrEqual(a.maxX, b.minX + 0.5, "cycle \(cycle): overlap \(rects)") }
        }
    }

    /// A terminal zoomed by Hindola sits a few points inside its slot; the
    /// next macOS zoom puts it at its own standard frame, also inside the
    /// slot. That is still a zoom (the click says so), not rounding.
    func testMacOSZoomOutOfAZoomedTerminalWithinItsSlot() throws {
        let (world, host, engine) = desk()
        host.settings.layout.loop = false
        engine.settingsChanged()
        var terminal = AppQuirks()
        terminal.stepWidth = 8; terminal.roundWidthDown = true; terminal.stepHeight = 16
        _ = world.launch(bundleID: "test.term", name: "Term", quirks: terminal)
        world.run(for: 2)
        let display = world.displays[0]
        let v = display.visible
        let w = try XCTUnwrap(world.allWindows.first { $0.app.bundleID == "test.term" })
        world.activate(w)
        world.run(for: 1)
        let before = Dictionary(uniqueKeysWithValues: world.allWindows.map { ($0.serial, $0.trueFrame) })
        for cycle in 1...3 {
            world.zoom(w, to: CGRect(x: v.minX, y: v.minY, width: v.width, height: v.height - 11), doubleClick: true)
            world.run(for: 3)
            XCTAssertTrue(engine.snapshot().zoomed.contains(display.id), "cycle \(cycle): zoom")
            world.zoom(w, to: CGRect(x: v.minX, y: v.minY, width: v.width, height: v.height - 11), doubleClick: true)
            world.run(for: 3)
            XCTAssertFalse(engine.snapshot().zoomed.contains(display.id), "cycle \(cycle): un-zoom")
        }
        let after = Dictionary(uniqueKeysWithValues: world.allWindows.map { ($0.serial, $0.trueFrame) })
        XCTAssertEqual(before.keys.sorted(), after.keys.sorted())
        let rects = world.allWindows.map(\.trueFrame).filter { $0.intersection(v).width > 12 }.sorted { $0.minX < $1.minX }
        for (a, b) in zip(rects, rects.dropFirst()) { XCTAssertLessThanOrEqual(a.maxX, b.minX + 0.5, "overlap \(rects)") }
    }

    func testMacOSTileShapes() {
        let v = CGRect(x: 0, y: 38, width: 1512, height: 944)
        XCTAssertEqual(Layout.tileShape(of: CGRect(x: 3, y: 40, width: 752, height: 940), in: v), CGRect(x: 0, y: 38, width: 756, height: 944))
        XCTAssertEqual(Layout.tileShape(of: CGRect(x: 756, y: 510, width: 756, height: 472), in: v), CGRect(x: 756, y: 510, width: 756, height: 472))
        // Hindola's own half column sits inside its gaps, not on the tile.
        XCTAssertNil(Layout.tileShape(of: CGRect(x: 10, y: 48, width: 741, height: 924), in: v))
    }

    func testOldRulesDecodeWithTheNewFields() throws {
        let json = #"[{"bundleID":"com.example","name":"Example","float":true}]"#
        let rules = try JSONDecoder().decode([AppRule].self, from: Data(json.utf8))
        XCTAssertEqual(rules, [AppRule(bundleID: "com.example", name: "Example", float: true)])
        XCTAssertTrue(AppRule(bundleID: "a", name: "A", floatTitles: ["picture in picture"]).floats(title: "Picture in Picture"))
    }

    func testCrashRecordTellsSameTitledWindowsApart() {
        let a = CGRect(x: 10, y: 48, width: 700, height: 900), b = CGRect(x: 730, y: 48, width: 700, height: 900)
        let records = [OriginalFrame(pid: 7, title: "Start Page", frame: .init(x: 290, y: 146, width: 1024, height: 678), placed: a),
                       OriginalFrame(pid: 7, title: "Start Page", frame: .init(x: 319, y: 175, width: 1024, height: 678), placed: b)]
        XCTAssertEqual(OriginalFrame.match(records, pid: 7, title: "Start Page", frame: b), 1)
        XCTAssertEqual(OriginalFrame.match(records, pid: 7, title: "Start Page", frame: a), 0)
        XCTAssertNil(OriginalFrame.match(records, pid: 8, title: "Start Page", frame: a))
    }
}
