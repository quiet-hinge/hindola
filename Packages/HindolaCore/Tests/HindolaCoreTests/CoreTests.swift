import CryptoKit
import XCTest
@testable import HindolaCore

final class StripTests: XCTestCase {
    func strip(_ ids: [WindowID], width: Double = 0.5) -> Strip {
        var s = Strip()
        for id in ids { s.insert(id, width: width) }
        return s
    }

    func testInsertGoesRightOfFocusAndTakesFocus() {
        var s = strip([1, 2, 3])
        s.focusColumn(at: 0)
        s.insert(4, width: 0.5)
        XCTAssertEqual(s.windowIDs, [1, 4, 2, 3])
        XCTAssertEqual(s.focusedWindow, 4)
    }

    func testInsertWithoutFocusKeepsFocusedWindow() {
        var s = strip([1, 2])
        s.insert(3, width: 0.5, at: 0, focus: false)
        XCTAssertEqual(s.focusedWindow, 2)
    }

    func testRemoveMovesFocusLeft() {
        var s = strip([1, 2, 3])
        s.focusColumn(at: 1)
        s.remove(2)
        XCTAssertEqual(s.focusedWindow, 1)
        s.remove(1)
        XCTAssertEqual(s.focusedWindow, 3)
        s.remove(3)
        XCTAssertNil(s.focusedWindow)
        XCTAssertEqual(s.focus, 0)
    }

    func testRemoveBeforeFocusKeepsFocusedWindow() {
        var s = strip([1, 2, 3])
        s.remove(1)
        XCTAssertEqual(s.focusedWindow, 3)
    }

    func testStackAndPopOut() {
        var s = strip([1, 2, 3])
        s.focusColumn(at: 1)
        s.stack(into: -1)
        XCTAssertEqual(s.columns.map(\.windows), [[1, 2], [3]])
        XCTAssertEqual(s.focusedWindow, 2)
        s.popOut()
        XCTAssertEqual(s.columns.map(\.windows), [[1], [2], [3]])
        XCTAssertEqual(s.focusedWindow, 2)
        s.stack(into: 1)
        XCTAssertEqual(s.columns.map(\.windows), [[1], [3, 2]])
        XCTAssertEqual(s.focusedWindow, 2)
    }

    func testStackFromMultiWindowColumnRight() {
        var s = Strip(columns: [Column(windows: [1, 2], width: 0.5), Column(windows: [3], width: 0.5)])
        s.focus(window: 1)
        s.stack(into: 1)
        XCTAssertEqual(s.columns.map(\.windows), [[2], [3, 1]])
        XCTAssertEqual(s.focusedWindow, 1)
    }

    func testRemoveInsideStackKeepsActive() {
        var s = Strip(columns: [Column(windows: [1, 2, 3], width: 0.5)])
        s.focus(window: 3)
        s.remove(1)
        XCTAssertEqual(s.focusedWindow, 3)
        s.remove(3)
        XCTAssertEqual(s.focusedWindow, 2)
    }

    func testMoveColumnAndRows() {
        var s = strip([1, 2, 3])
        s.moveColumn(by: -1)
        XCTAssertEqual(s.windowIDs, [1, 3, 2])
        XCTAssertEqual(s.focusedWindow, 3)
        s.moveColumn(by: -5)          // any step left is one place
        XCTAssertEqual(s.windowIDs, [3, 1, 2])
        s.moveColumn(by: -1)          // already first: stays without a loop
        XCTAssertEqual(s.windowIDs, [3, 1, 2])
        s.place(2, asColumnAt: 0)
        XCTAssertEqual(s.windowIDs, [2, 3, 1])
        XCTAssertEqual(s.focusedWindow, 2)
    }

    func testCycleWidth() {
        var s = strip([1], width: 0.5)
        let presets = [1.0 / 3, 0.5, 2.0 / 3]
        s.cycleWidth(presets: presets)
        XCTAssertEqual(s.columns[0].width, 2.0 / 3, accuracy: 0.001)
        s.cycleWidth(presets: presets)
        XCTAssertEqual(s.columns[0].width, 1.0 / 3, accuracy: 0.001)
        s.cycleWidth(presets: presets, backwards: true)
        XCTAssertEqual(s.columns[0].width, 2.0 / 3, accuracy: 0.001)
        s.setWidth(0.6)
        s.cycleWidth(presets: presets)
        XCTAssertEqual(s.columns[0].width, 2.0 / 3, accuracy: 0.001)
    }
}

final class LayoutTests: XCTestCase {
    let viewport = CGRect(x: 0, y: 25, width: 1000, height: 775)
    let options = LayoutOptions(gap: 10, peek: 8, centering: .never, loop: false)

    func testTwoHalvesFillTheScreen() {
        var s = Strip()
        s.insert(1, width: 0.5)
        s.insert(2, width: 0.5)
        Layout.reveal(&s, viewportWidth: 1000, options: options)
        let p = Layout.placements(s, viewport: viewport, options: options, parkY: 5000)
        XCTAssertEqual(p[1]!.frame, CGRect(x: 10, y: 35, width: 485, height: 755))
        XCTAssertEqual(p[2]!.frame, CGRect(x: 505, y: 35, width: 485, height: 755))
        XCTAssertEqual(p[2]!.frame.maxX + 10, 1000)
    }

    func testOpeningAWindowNeverShrinksOthers() {
        var s = Strip()
        s.insert(1, width: 0.5)
        s.insert(2, width: 0.5)
        let before = Layout.spans(s, viewportWidth: 1000, gap: 10).map(\.width)
        s.insert(3, width: 0.5)
        let after = Layout.spans(s, viewportWidth: 1000, gap: 10).map(\.width)
        XCTAssertEqual(Array(after.prefix(2)), before)
    }

    func testScrollRevealsFocusAndPeeksOffscreen() {
        var s = Strip()
        for id in 1...4 { s.insert(id, width: 0.5) }
        Layout.reveal(&s, viewportWidth: 1000, options: options)
        XCTAssertEqual(s.offset, 990)
        let p = Layout.placements(s, viewport: viewport, options: options, parkY: 5000)
        XCTAssertEqual(p[4]!.frame.maxX, 990)
        // Column 1 is fully off the left edge: only the peek sliver shows.
        XCTAssertEqual(p[1]!.frame.maxX, 8)
        s.focusColumn(at: 0)
        Layout.reveal(&s, viewportWidth: 1000, options: options)
        XCTAssertEqual(s.offset, 0)
    }

    func testBlockedEdgeParksInsteadOfSpilling() {
        var s = Strip()
        for id in 1...3 { s.insert(id, width: 0.5) }
        s.focusColumn(at: 0)
        Layout.reveal(&s, viewportWidth: 1000, options: options)
        let p = Layout.placements(s, viewport: viewport, options: options, blockedRight: true, parkY: 5000)
        XCTAssertFalse(p[1]!.hidden)
        XCTAssertFalse(p[2]!.hidden)
        XCTAssertTrue(p[3]!.hidden)
        XCTAssertEqual(p[3]!.frame.minY, 5000)
        XCTAssertLessThanOrEqual(p[3]!.frame.maxX, 1000)
    }

    func testCenteringAlways() {
        var s = Strip()
        for id in 1...3 { s.insert(id, width: 1.0 / 3) }
        s.focusColumn(at: 0)
        Layout.reveal(&s, viewportWidth: 1000, options: LayoutOptions(gap: 10, peek: 8, centering: .always, loop: false))
        let span = Layout.spans(s, viewportWidth: 1000, gap: 10)[0]
        XCTAssertEqual(span.x + span.width / 2 - s.offset, 500, accuracy: 0.5)
    }

    func testOnOverflowLeavesVisibleColumnAlone() {
        var s = Strip()
        for id in 1...3 { s.insert(id, width: 1.0 / 3) }
        let o = LayoutOptions(gap: 10, peek: 8, centering: .onOverflow, loop: false)
        s.focusColumn(at: 1)
        Layout.reveal(&s, viewportWidth: 1000, options: o)
        XCTAssertEqual(s.offset, 0)
    }

    func testStackedAndTabbed() {
        var s = Strip(columns: [Column(windows: [1, 2], width: 1.0)])
        var p = Layout.placements(s, viewport: viewport, options: options, parkY: 5000)
        XCTAssertEqual(p[1]!.frame.height, p[2]!.frame.height)
        XCTAssertEqual(p[2]!.frame.minY, p[1]!.frame.maxY + 10)
        s.toggleMode()
        p = Layout.placements(s, viewport: viewport, options: options, parkY: 5000)
        XCTAssertFalse(p[1]!.hidden)
        XCTAssertTrue(p[2]!.hidden)
    }

    func testNearestColumn() {
        var s = Strip()
        for id in 1...4 { s.insert(id, width: 0.5) }
        s.offset = 700
        XCTAssertEqual(Layout.nearestColumn(s, viewportWidth: 1000, options: options), 2)
    }
}

final class LinkAndDragTests: XCTestCase {
    func strip(_ n: Int) -> Strip {
        var s = Strip()
        for id in 1...n { s.insert(id, width: 0.5) }
        return s
    }

    func testLinkedColumnsMoveTogether() {
        var s = strip(4)              // [1][2][3][4]
        s.focusColumn(at: 1)
        s.toggleLink()                // 2 linked to 3
        XCTAssertEqual(s.group(of: 2), 1...2)
        s.moveColumn(by: 1)
        XCTAssertEqual(s.windowIDs, [1, 4, 2, 3])
        XCTAssertEqual(s.focusedWindow, 2)
        s.moveColumn(by: -1)
        s.moveColumn(by: -1)
        XCTAssertEqual(s.windowIDs, [2, 3, 1, 4])
        XCTAssertEqual(s.focusedWindow, 2)
        s.moveColumn(by: -1, wrap: true)
        XCTAssertEqual(s.windowIDs, [1, 4, 2, 3])
        XCTAssertEqual(s.focusedWindow, 2)
        XCTAssertFalse(s.columns.last!.linked)
    }

    func testNewWindowOpensAfterLinkedGroup() {
        var s = strip(3)
        s.focusColumn(at: 0)
        s.toggleLink()                // 1 linked to 2
        s.insert(9, width: 0.5)
        XCTAssertEqual(s.windowIDs, [1, 2, 9, 3])
    }

    func testClosingLinkedWindowKeepsChainHonest() {
        var s = strip(4)
        s.focusColumn(at: 0); s.toggleLink()   // 1-2
        s.focusColumn(at: 1); s.toggleLink()   // 1-2-3
        s.remove(2)
        XCTAssertEqual(s.group(of: 0), 0...1)  // 1-3 still linked
        s.remove(3)
        XCTAssertEqual(s.group(of: 0), 0...0)  // nothing left to link to
    }

    func testDropOntoColumnStacks() {
        var s = strip(3)
        s.stack(3, onto: 0)
        XCTAssertEqual(s.columns.map(\.windows), [[1, 3], [2]])
        XCTAssertEqual(s.focusedWindow, 3)
        s.place(3, asColumnAt: 2)
        XCTAssertEqual(s.columns.map(\.windows), [[1], [2], [3]])
        XCTAssertEqual(s.focusedWindow, 3)
    }

    func testTidy() {
        var s = strip(3)
        s.setWidth(1.0)
        s.setAllWidths(1.0 / 3)
        XCTAssertTrue(s.columns.allSatisfy { abs($0.width - 1.0 / 3) < 0.001 })
    }
}

final class MotionTests: XCTestCase {
    let options = LayoutOptions(gap: 10, peek: 8, centering: .never, loop: false)

    func strip(_ n: Int) -> Strip {
        var s = Strip()
        for id in 1...n { s.insert(id, width: 0.5) }
        s.focusColumn(at: 0)
        s.offset = 0
        return s
    }

    func testEaseAndShortWayRound() {
        XCTAssertEqual(Motion.easeOut(0), 0)
        XCTAssertEqual(Motion.easeOut(1), 1)
        XCTAssertGreaterThan(Motion.easeOut(0.5), 0.5)
        XCTAssertEqual(Motion.delta(from: 100, to: 900, period: 1000), -200)
        XCTAssertEqual(Motion.delta(from: 900, to: 100, period: 1000), 200)
        XCTAssertEqual(Motion.delta(from: 900, to: 100, period: nil), -800)
    }

    func testGentleReleaseSettlesOnNearestColumn() {
        var s = strip(6)
        s.offset = 300
        let rest = Motion.settle(s, viewportWidth: 1000, options: options, velocity: 0, coast: 0.3)!
        XCTAssertEqual(rest.column, 1)
    }

    func testHardThrowCarriesFurther() {
        let s = strip(8)
        let soft = Motion.settle(s, viewportWidth: 1000, options: options, velocity: 800, coast: 0.3)!
        let hard = Motion.settle(s, viewportWidth: 1000, options: options, velocity: 6000, coast: 0.3)!
        XCTAssertGreaterThan(hard.column, soft.column)
        XCTAssertGreaterThan(hard.offset, soft.offset)
        // Without a loop the throw stops at the end of the strip.
        let huge = Motion.settle(s, viewportWidth: 1000, options: options, velocity: 90000, coast: 0.3)!
        XCTAssertEqual(huge.offset, Layout.stripWidth(s, viewportWidth: 1000, gap: 10) - 1000)
        XCTAssertEqual(huge.column, 7)
    }

    func testThrowOnALoopKeepsGoingRound() {
        var o = options
        o.loop = true
        let s = strip(4)               // period 1980 pt
        let rest = Motion.settle(s, viewportWidth: 1000, options: o, velocity: 9000, coast: 0.3)!
        XCTAssertGreaterThan(rest.offset, 1980)   // passed the first window again
    }

    func testShortStripSettlesOnNearestNotFirst() {
        var s = Strip()
        s.insert(1, width: 0.4)
        s.insert(2, width: 0.4)
        s.offset = 0
        // Both columns fit; the one nearest the middle wins, not column 0.
        let rest = Motion.settle(s, viewportWidth: 1000, options: options, velocity: 0, coast: 0.3)!
        XCTAssertEqual(rest.column, Layout.nearestColumn(s, viewportWidth: 1000, options: options))
        XCTAssertEqual(rest.offset, 0)
    }

    func testHoldingStillBeforeLiftingIsNoThrow() {
        let samples: [(time: Double, delta: Double)] = [(0.00, 0), (0.01, 40), (0.02, 40)]
        XCTAssertEqual(Motion.velocity(samples, now: 1.0), 0)
        XCTAssertGreaterThan(Motion.velocity(samples, now: 0.03), 0)
    }

    func testVelocityAndDuration() {
        let samples: [(time: Double, delta: Double)] = [(0.00, 0), (0.01, 20), (0.02, 20), (0.03, 20)]
        XCTAssertEqual(Motion.velocity(samples), 2000, accuracy: 1)
        XCTAssertEqual(Motion.duration(distance: 600, velocity: 2000), 0.9)
        XCTAssertEqual(Motion.duration(distance: 100, velocity: 2000), 0.18)
        XCTAssertEqual(Motion.duration(distance: 100, velocity: 0), 0.25)
    }
}

final class LoopTests: XCTestCase {
    let viewport = CGRect(x: 0, y: 25, width: 1000, height: 775)
    let options = LayoutOptions(gap: 10, peek: 8, centering: .never, loop: true)

    func strip(_ n: Int) -> Strip {
        var s = Strip()
        for id in 1...n { s.insert(id, width: 0.5) }
        s.focusColumn(at: 0)
        Layout.reveal(&s, viewportWidth: 1000, options: options)
        return s
    }

    func testFocusAndMoveWrap() {
        var s = strip(3)
        s.focusColumn(by: -1, wrap: true)
        XCTAssertEqual(s.focusedWindow, 3)
        s.focusColumn(by: 1, wrap: true)
        XCTAssertEqual(s.focusedWindow, 1)
        s.moveColumn(by: -1, wrap: true)
        XCTAssertEqual(s.windowIDs, [2, 3, 1])
        XCTAssertEqual(s.focusedWindow, 1)
        s.moveColumn(by: 1, wrap: true)
        XCTAssertEqual(s.windowIDs, [1, 2, 3])
        XCTAssertEqual(s.focusedWindow, 1)
    }

    func testLastColumnSitsLeftOfFirst() {
        var s = strip(4)
        s.focusColumn(by: -1, wrap: true)
        Layout.reveal(&s, viewportWidth: 1000, options: options)
        let p = Layout.placements(s, viewport: viewport, options: options, parkY: 5000)
        // Column 4 comes into view on the left, one gap before column 1.
        XCTAssertEqual(p[4]!.frame.minX, 10)
        XCTAssertEqual(p[1]!.frame.minX, p[4]!.frame.maxX + 10)
        XCTAssertGreaterThanOrEqual(s.offset, 0)
    }

    func testScrollingGoesRoundForever() {
        var s = strip(3)
        let start = Layout.placements(s, viewport: viewport, options: options, parkY: 5000)
        let period = 3 * 495.0
        s.offset += period
        Layout.settle(&s, viewportWidth: 1000, options: options)
        XCTAssertEqual(Layout.placements(s, viewport: viewport, options: options, parkY: 5000), start)
        s.offset -= 2 * period + 100
        Layout.settle(&s, viewportWidth: 1000, options: options)
        XCTAssertTrue((0..<period).contains(s.offset))
    }

    func testShortStripDoesNotLoop() {
        var s = Strip()
        s.insert(1, width: 1.0 / 3)
        s.insert(2, width: 1.0 / 3)
        XCTAssertFalse(Layout.loops(s, viewportWidth: 1000, options: options))
        s.offset = 300
        Layout.settle(&s, viewportWidth: 1000, options: options)
        XCTAssertEqual(s.offset, 0)
    }

    func testNearestColumnAcrossTheSeam() {
        var s = strip(4)
        s.offset = 1990 - 250   // column 1 starts 250 pt right of the left edge
        XCTAssertEqual(Layout.nearestColumn(s, viewportWidth: 1000, options: options), 0)
    }
}

final class SettingsTests: XCTestCase {
    func testDisplayClasses() {
        XCTAssertEqual(DisplayClass.classify(width: 1512, height: 982), .laptop)
        XCTAssertEqual(DisplayClass.classify(width: 2560, height: 1440), .ultrawide)
        XCTAssertEqual(DisplayClass.classify(width: 1920, height: 1080), .desktop)
        XCTAssertEqual(DisplayClass.classify(width: 2240, height: 945), .ultrawide)
    }

    func testOldSettingsGainNewDefaults() throws {
        let json = #"{"layout":{"gap":4,"peek":2,"centering":"always"},"bindings":{"focusLeft":[]}}"#
        let s = try JSONDecoder().decode(Preferences.self, from: Data(json.utf8))
        XCTAssertEqual(s.layout.gap, 4)
        XCTAssertEqual(s.combos(for: .focusLeft), [])
        XCTAssertFalse(s.combos(for: .overview).isEmpty)
        XCTAssertEqual(s.rules, AppRule.defaults)
    }

    func testActionsRoundTripAndBindingsAreUnique() {
        for a in Action.all { XCTAssertEqual(Action(id: a.id), a) }
        var seen = [KeyCombo: String]()
        for (id, combos) in Action.defaultBindings {
            for c in combos {
                XCTAssertNil(seen[c], "\(id) clashes with \(seen[c] ?? "")")
                seen[c] = id
            }
        }
    }
}

final class ProjectTests: XCTestCase {
    func testMatchPrefersTitleThenAnyWindow() {
        let project = Project(name: "Desk", slots: [
            .init(bundleID: "a", appName: "A", title: "Inbox", width: 0.5, column: 0),
            .init(bundleID: "a", appName: "A", title: "Gone", width: 0.5, column: 0),
            .init(bundleID: "b", appName: "B", title: nil, width: 1.0 / 3, column: 1),
            .init(bundleID: "c", appName: "C", title: nil, width: 0.5, column: 2),
        ])
        let windows = [
            WindowInfo(id: 10, bundleID: "a", title: "Other"),
            WindowInfo(id: 11, bundleID: "a", title: "Inbox"),
            WindowInfo(id: 12, bundleID: "b", title: "x"),
        ]
        let m = ProjectMatcher.match(project, windows: windows)
        XCTAssertEqual(m, [0: 11, 1: 10, 2: 12])
        let columns = ProjectMatcher.columns(project, matched: m)
        XCTAssertEqual(columns.map(\.windows), [[11, 10], [12]])
        XCTAssertEqual(columns[1].width, 1.0 / 3, accuracy: 0.001)
    }

    func testCaptureRoundTrip() {
        let s = Strip(columns: [Column(windows: [1, 2], width: 0.5), Column(windows: [3], width: 1.0 / 3)])
        let info: [WindowID: WindowInfo] = [
            1: .init(id: 1, bundleID: "a", title: "one"),
            2: .init(id: 2, bundleID: "b", title: "two"),
            3: .init(id: 3, bundleID: "a", title: "three"),
        ]
        let p = ProjectMatcher.capture(name: "x", strip: s, info: { info[$0] }, appName: { $0.uppercased() })
        let m = ProjectMatcher.match(p, windows: Array(info.values).sorted { $0.id > $1.id })
        XCTAssertEqual(ProjectMatcher.columns(p, matched: m).map(\.windows), [[1, 2], [3]])
    }
}

final class LicenseTests: XCTestCase {
    func testSignVerifyAndTamper() throws {
        let key = Curve25519.Signing.PrivateKey()
        let license = License(email: "a@b.com", seats: 3, issued: Date(timeIntervalSince1970: 1_800_000_000), order: "o-1")
        let text = try LicenseCodec.sign(license, privateKey: key)
        XCTAssertEqual(LicenseCodec.verify(text, publicKey: key.publicKey), license)
        XCTAssertEqual(LicenseCodec.verify("  " + text + "\n", publicKey: key.publicKey), license)
        XCTAssertNil(LicenseCodec.verify(text, publicKey: Curve25519.Signing.PrivateKey().publicKey))
        var chars = Array(text)
        chars[10] = chars[10] == "A" ? "B" : "A"
        XCTAssertNil(LicenseCodec.verify(String(chars), publicKey: key.publicKey))
        XCTAssertNil(LicenseCodec.verify("nonsense", publicKey: key.publicKey))
    }

    func testTrial() {
        let start = Date(timeIntervalSince1970: 0)
        let t = Trial(started: start)
        XCTAssertEqual(t.daysLeft(now: start), 14)
        XCTAssertEqual(t.daysLeft(now: start.addingTimeInterval(86_400 * 13.5)), 1)
        XCTAssertTrue(t.expired(now: start.addingTimeInterval(86_400 * 14)))
    }
}

final class StackMinimumTests: XCTestCase {
    func placed(_ minimums: [WindowID: Double]) -> [WindowID: Placement] {
        let strip = Strip(columns: [Column(windows: [1, 2, 3], width: 0.5)])
        return Layout.placements(strip, viewport: CGRect(x: 0, y: 38, width: 1512, height: 944), options: LayoutOptions(),
                                 parkY: 5000, minimumHeights: minimums)
    }

    func testWindowsOverTheirMinimumTakeItBeforeTheRestShare() {
        // 904 px for three: 680 is fixed, then 224 left for two that each need 100.
        let p = placed([1: 100, 2: 100, 3: 680])
        XCTAssertEqual(p[3]?.frame.height, 680)
        XCTAssertEqual(p[1]?.frame.height, 112)
        XCTAssertEqual(p[2]?.frame.height, 112)
    }

    func testSharesThatFallUnderAMinimumPushMoreWindowsToTheirMinimum() {
        // The equal share (301) clears both 200s, but what is left after 680 (112) does not.
        let p = placed([1: 200, 2: 200, 3: 680])
        XCTAssertTrue(p.values.filter { !$0.hidden }.count == 1, "minimums cannot fit: tabs")
    }
}

final class SettingsSafetyTests: XCTestCase {
    func testHandEditedValuesAreClamped() throws {
        let json = #"{"layout":{"gap":1e9,"peek":-1e9},"scrollSpeed":1e300,"coast":-5,"widths":{"laptop":{"presets":[0,7],"initial":-1}}}"#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(json.utf8))
        XCTAssertEqual(p.layout.gap, 40)
        XCTAssertEqual(p.layout.peek, 1)
        XCTAssertEqual(p.scrollSpeed, 3)
        XCTAssertEqual(p.coast, 0)
        XCTAssertEqual(p.profile(for: .laptop).presets, [0.1, 1])
        XCTAssertEqual(p.profile(for: .laptop).initial, 0.1)
    }
}

final class HindolaKeyTests: XCTestCase {
    private let keys: [Modifiers] = HindolaKey.presets.map(\.modifiers) + [[.option, .control, .command], [.control, .command]]

    func testDefaultsAreDerivedFromAnyKey() {
        for key in HindolaKey.presets.map(\.modifiers) {
            let b = Action.defaultBindings(for: key)
            XCTAssertEqual(b[Action.focusLeft.id]?.first?.modifiers, key)
            XCTAssertEqual(b[Action.moveLeft.id]?.first?.modifiers, key.union(.shift))
            XCTAssertEqual(b[Action.togglePaused.id]?.first?.modifiers, key.union(.shift))
            XCTAssertEqual(b[Action.focusColumn(3).id]?.first?.modifiers, key)
            XCTAssertEqual(b[Action.openProject(3).id]?.first?.modifiers, HindolaKey.projects(key))
            var seen = [KeyCombo: String]()
            for (id, combos) in b { for c in combos { XCTAssertNil(seen[c], "\(id) clashes with \(seen[c] ?? "") for \(key.words)"); seen[c] = id } }
        }
        XCTAssertEqual(Action.defaultBindings(for: HindolaKey.standard), Action.defaultBindings)
    }

    func testProjectsModifier() {
        XCTAssertEqual(HindolaKey.projects([.control, .option]), [.control, .option, .command])
        XCTAssertEqual(HindolaKey.projects([.option, .command]), [.control, .option, .command])
        XCTAssertEqual(HindolaKey.projects([.control, .command]), [.control, .option, .command])
        XCTAssertEqual(HindolaKey.projects([.control, .option, .command]), [.control, .option, .command, .shift])
        // Projects never share a combo with the key's own shortcuts.
        for key in keys where HindolaKey.isValid(key) {
            XCTAssertNotEqual(HindolaKey.projects(key), key)
        }
    }

    func testValidKeys() {
        XCTAssertTrue(HindolaKey.isValid([.control, .option]))
        XCTAssertTrue(HindolaKey.isValid([.option, .command]))
        XCTAssertFalse(HindolaKey.isValid([.option]))
        XCTAssertFalse(HindolaKey.isValid([.shift, .option]))
        XCTAssertFalse(HindolaKey.isValid([.control]))
        XCTAssertFalse(HindolaKey.isValid([.control, .option, .shift]))
        XCTAssertFalse(HindolaKey.isValid([]))
        var p = Preferences()
        XCTAssertFalse(p.setHindolaKey([.option]))
        XCTAssertEqual(p.hindolaKey, HindolaKey.standard)
    }

    func testRemapSkipsCustomisedBindings() {
        var p = Preferences()
        let mine = KeyCombo(4, [.control, .shift])
        p.record([mine], for: .focusLeft)
        XCTAssertTrue(p.isCustomized(.focusLeft))
        XCTAssertTrue(p.setHindolaKey([.option, .command]))
        XCTAssertEqual(p.combos(for: .focusLeft), [mine])
        XCTAssertEqual(p.combos(for: .focusRight).first?.modifiers, [.option, .command])
        XCTAssertEqual(p.combos(for: .moveRight).first?.modifiers, [.option, .command, .shift])
        XCTAssertEqual(p.combos(for: .openProject(1)).first?.modifiers, [.control, .option, .command])
        // Scrolling followed the key; back again restores everything uncustomised.
        XCTAssertEqual(p.scrollModifiers, [.option, .command])
        p.setHindolaKey(HindolaKey.standard)
        XCTAssertEqual(p.scrollModifiers, HindolaKey.standard)
        var expected = Action.defaultBindings
        expected[Action.focusLeft.id] = [mine]
        for (id, combos) in expected { XCTAssertEqual(p.bindings[id], combos, id) }
        // Restoring defaults clears the record.
        p.restoreDefaultBindings()
        XCTAssertEqual(p.customizedBindings, [])
        XCTAssertEqual(p.bindings.filter { !$0.value.isEmpty }, Action.defaultBindings)
    }

    func testScrollFollowsOnlyWhenAsked() {
        var p = Preferences()
        p.setScrollWithHindolaKey(false)
        p.scrollModifiers = [.option, .shift]
        p.setHindolaKey([.control, .command])
        XCTAssertEqual(p.scrollModifiers, [.option, .shift])
        p.setScrollWithHindolaKey(true)
        XCTAssertEqual(p.scrollModifiers, [.control, .command])
    }

    func testMigrationDetectsCustomisedBindings() throws {
        // An old file: focusLeft rebound, focusRight cleared, overview as shipped, scroll differs.
        let h = Action.focusLeft, r = Action.focusRight, o = Action.overview
        let old = Action.defaultBindings
        var stored = old
        stored[h.id] = [KeyCombo(4, [.command, .shift])]
        stored[r.id] = []
        let data = try JSONEncoder().encode(["bindings": stored])
        let p = try JSONDecoder().decode(Preferences.self, from: data)
        XCTAssertEqual(p.customizedBindings, [h.id, r.id].sorted())
        XCTAssertEqual(p.combos(for: o), old[o.id])
        XCTAssertEqual(p.hindolaKey, HindolaKey.standard)
        XCTAssertTrue(p.scrollWithHindolaKey)
    }

    func testMigrationOfScrollModifiers() throws {
        let same = try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8))
        XCTAssertTrue(same.scrollWithHindolaKey)
        XCTAssertEqual(same.scrollModifiers, HindolaKey.standard)
        let json = #"{"scrollModifiers":\#(Modifiers([.option, .shift]).rawValue)}"#
        let other = try JSONDecoder().decode(Preferences.self, from: Data(json.utf8))
        XCTAssertFalse(other.scrollWithHindolaKey)
        XCTAssertEqual(other.scrollModifiers, [.option, .shift])
    }

    func testSavedSettingsRoundTripWithKey() throws {
        var p = Preferences()
        p.setHindolaKey([.control, .command])
        p.record([KeyCombo(4, [.control, .shift])], for: .focusLeft)
        let back = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back, p)
    }

    func testBadKeyInFileFallsBack() throws {
        let json = #"{"hindolaKey":\#(Modifiers.option.rawValue)}"#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(json.utf8))
        XCTAssertEqual(p.hindolaKey, HindolaKey.standard)
    }

    func testClashesNameWhatTheKeyShadows() {
        var p = Preferences()
        // Out of the box only Option-Control-Command-8 (project 8) meets one: Accessibility's invert colours.
        XCTAssertEqual(HindolaKey.clashes(in: p.bindings).map(\.combo), [KeyCombo(28, [.control, .option, .command])])
        let before = p.bindings
        p.setHindolaKey([.option, .command])
        let found = HindolaKey.clashes(in: p.bindings, existing: before)
        let combos = Set(found.map(\.combo))
        XCTAssertTrue(combos.contains(KeyCombo(4, [.option, .command])))      // Hide Others
        XCTAssertTrue(combos.contains(KeyCombo(123, [.option, .command])))    // browser tabs
        XCTAssertTrue(found.contains { $0.actions.contains(Action.focusLeft.id) })
        p.setHindolaKey([.control, .command])
        let lock = HindolaKey.clashes(in: p.bindings, existing: before)
        XCTAssertTrue(lock.contains { $0.combo == KeyCombo(3, [.control, .command]) })   // full screen
    }
}

final class SettingActionTests: XCTestCase {
    private let context = SettingContext(displayClass: .laptop, bundleID: "com.example.app", appName: "Example")

    func testEveryActionToggleOrStepRoundTrips() {
        for setting in SettingAction.allCases {
            var p = Preferences()
            let original = p
            if let inverse = setting.inverse {
                p.apply(setting, context: context)
                p.apply(inverse, context: context)
            } else {
                for _ in 0..<setting.cycleLength { p.apply(setting, context: context) }
            }
            XCTAssertEqual(p, original, "\(setting)")
        }
    }

    func testStepsClampAtTheEnds() {
        var p = Preferences()
        for _ in 0..<50 { p.apply(.gapBigger) }
        XCTAssertEqual(p.layout.gap, 40)
        for _ in 0..<50 { p.apply(.gapSmaller) }
        XCTAssertEqual(p.layout.gap, 0)
        for _ in 0..<50 { p.apply(.scrollFaster) }
        XCTAssertEqual(p.scrollSpeed, 3)
        for _ in 0..<50 { p.apply(.coastShorter) }
        XCTAssertEqual(p.coast, 0)
        for _ in 0..<50 { p.apply(.glideShorter) }
        XCTAssertEqual(p.animationDuration, 0.1)
    }

    func testMessagesSayWhatChanged() {
        var p = Preferences()
        XCTAssertEqual(p.apply(.loop), "Loop: off")
        XCTAssertEqual(p.apply(.loop), "Loop: on")
        XCTAssertEqual(p.apply(.gapBigger), "Gap: 12 pt")
        XCTAssertEqual(p.apply(.centering), "Scrolling: centre when off screen")
        XCTAssertEqual(p.apply(.floatApp, context: context), "Float Example: on")
        XCTAssertTrue(p.rule(for: "com.example.app")?.float == true)
        XCTAssertEqual(p.apply(.newWindowWider, context: context), "New windows: 55%")
        XCTAssertNil(p.apply(.newWindowWider))      // no display: nothing to change
        XCTAssertNil(p.apply(.launchAtLogin))       // the app's to do
    }

    func testBuiltInRulesSurviveAToggleRoundTrip() {
        var p = Preferences()
        let original = p
        let calc = SettingContext(bundleID: "com.apple.calculator", appName: "Calculator")
        p.apply(.floatApp, context: calc)
        XCTAssertEqual(p.rule(for: "com.apple.calculator")?.float, false)
        p.apply(.floatApp, context: calc)
        XCTAssertEqual(p, original)
    }

    func testActionsAreUnboundByDefaultAndInTheirOwnGroup() {
        for action in Action.settings {
            XCTAssertEqual(action.group, "Settings")
            XCTAssertEqual(Action.defaultBindings[action.id] ?? [], [])
            XCTAssertEqual(Preferences().combos(for: action), [])
            XCTAssertEqual(Action(id: action.id), action)
        }
        XCTAssertEqual(Set(Action.all.map(\.id)).count, Action.all.count)
        XCTAssertEqual(Action.settings.count, SettingAction.allCases.count)
    }

    func testOldSettingsFilesDecodeWithoutTheNewFields() throws {
        let json = #"{"layout":{"gap":6},"animate":false,"scrollModifiers":6144,"bindings":{"overview":[{"keyCode":31,"modifiers":6144}]}}"#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(json.utf8))
        XCTAssertEqual(p.layout.gap, 6)
        XCTAssertFalse(p.animate)
        XCTAssertEqual(p.hindolaKey, [.control, .option])
        XCTAssertTrue(p.scrollWithHindolaKey)
        XCTAssertEqual(p.customizedBindings, [])
        XCTAssertEqual(p.combos(for: .overview), Action.defaultBindings[Action.overview.id])
        XCTAssertEqual(p.combos(for: .setting(.loop)), [])
    }

    func testPeekNeverWiderThanGap() throws {
        var p = Preferences()
        p.layout.gap = 20
        for _ in 0..<20 { _ = p.apply(.peekBigger) }
        XCTAssertEqual(p.layout.peek, 20)
        p.layout.gap = 10; p.layout.peek = 10
        for _ in 0..<5 { _ = p.apply(.gapSmaller) }
        XCTAssertEqual(p.layout.gap, 0)
        XCTAssertEqual(p.layout.peek, 8, "the cap never goes under 8 pt")
        var o = LayoutOptions(gap: 30, peek: 40)
        XCTAssertEqual(o.effectivePeek, 30)
        o.gap = 2
        XCTAssertEqual(o.effectivePeek, 8)
        o.peek = 4
        XCTAssertEqual(o.effectivePeek, 4, "a peek the user set below the floor is kept")
        let old = Data(#"{"layout":{"gap":12,"peek":40}}"#.utf8)
        let decoded = try JSONDecoder().decode(Preferences.self, from: old)
        XCTAssertEqual(decoded.layout.peek, 12)
    }
}
