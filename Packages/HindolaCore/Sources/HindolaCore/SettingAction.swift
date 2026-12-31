import Foundation

/// Where an action to change a setting is happening: the display the
/// strip is on and the app in front, for the options that are per display
/// or per app.
public struct SettingContext: Sendable {
    public var displayClass: DisplayClass?
    public var bundleID: String?
    public var appName: String?

    public init(displayClass: DisplayClass? = nil, bundleID: String? = nil, appName: String? = nil) {
        self.displayClass = displayClass
        self.bundleID = bundleID
        self.appName = appName
    }
}

/// A Settings option a shortcut can change: toggles flip, choices cycle,
/// sliders step in pairs (bigger/smaller). None has a shortcut by default.
public enum SettingAction: String, CaseIterable, Sendable {
    case launchAtLogin, restoreSession, loop, centering, appSwitch
    case gapBigger, gapSmaller, peekBigger, peekSmaller
    case animate, glideLonger, glideShorter
    case titleBarSwipe, scrollFaster, scrollSlower, coastLonger, coastShorter
    case windowPreviews, focusBorder, borderThicker, borderThinner, stripIndicator
    case newWindowWider, newWindowNarrower
    case floatApp, stackApp

    public var title: String {
        switch self {
        case .launchAtLogin: "Launch at login: on / off"
        case .restoreSession: "Restore the strip after a restart: on / off"
        case .loop: "Loop the strip: on / off"
        case .centering: "Scrolling: next centring mode"
        case .appSwitch: "App switch: bring next / scroll to it"
        case .gapBigger: "Gap between windows: bigger"
        case .gapSmaller: "Gap between windows: smaller"
        case .peekBigger: "Edge peek: bigger"
        case .peekSmaller: "Edge peek: smaller"
        case .animate: "Glide windows into place: on / off"
        case .glideLonger: "Glide time: longer"
        case .glideShorter: "Glide time: shorter"
        case .titleBarSwipe: "Title-bar swipe: on / off"
        case .scrollFaster: "Scroll speed: faster"
        case .scrollSlower: "Scroll speed: slower"
        case .coastLonger: "Coast after a swipe: longer"
        case .coastShorter: "Coast after a swipe: shorter"
        case .windowPreviews: "Overview window previews: on / off"
        case .focusBorder: "Focus border: on / off"
        case .borderThicker: "Focus border: thicker"
        case .borderThinner: "Focus border: thinner"
        case .stripIndicator: "Strip indicator: on / off"
        case .newWindowWider: "New windows on this display: wider"
        case .newWindowNarrower: "New windows on this display: narrower"
        case .floatApp: "Float / tile the front app"
        case .stackApp: "Stack the front app's new windows: on / off"
        }
    }

    /// The step that undoes this one, for the bigger/smaller pairs.
    public var inverse: SettingAction? {
        switch self {
        case .gapBigger: .gapSmaller
        case .gapSmaller: .gapBigger
        case .peekBigger: .peekSmaller
        case .peekSmaller: .peekBigger
        case .glideLonger: .glideShorter
        case .glideShorter: .glideLonger
        case .scrollFaster: .scrollSlower
        case .scrollSlower: .scrollFaster
        case .coastLonger: .coastShorter
        case .coastShorter: .coastLonger
        case .borderThicker: .borderThinner
        case .borderThinner: .borderThicker
        case .newWindowWider: .newWindowNarrower
        case .newWindowNarrower: .newWindowWider
        default: nil
        }
    }

    /// Presses that bring a toggle or choice back to where it started
    /// (steppers: press, then the inverse).
    public var cycleLength: Int {
        self == .centering ? Centering.allCases.count : 2
    }
}

public extension Preferences {
    /// Applies a Settings action and says what changed ("Loop: off"), or nil
    /// when nothing here changed (Launch at login is the app's to do, and a
    /// per-display or per-app option needs its context).
    @discardableResult
    mutating func apply(_ action: SettingAction, context: SettingContext = SettingContext()) -> String? {
        func onOff(_ v: Bool) -> String { v ? "on" : "off" }
        func step(_ v: inout Double, _ delta: Double, _ lo: Double, _ hi: Double) {
            v = min(max(((v + delta) * 1000).rounded() / 1000, lo), hi)
        }
        switch action {
        case .launchAtLogin: return nil
        case .restoreSession: restoreSession.toggle(); return "Restore after restart: \(onOff(restoreSession))"
        case .loop: layout.loop.toggle(); return "Loop: \(onOff(layout.loop))"
        case .centering:
            let all: [Centering] = [.never, .onOverflow, .always]
            layout.centering = all[(all.firstIndex(of: layout.centering)! + 1) % all.count]
            switch layout.centering {
            case .never: return "Scrolling: just enough"
            case .onOverflow: return "Scrolling: centre when off screen"
            case .always: return "Scrolling: always centre"
            }
        case .appSwitch:
            appSwitch = appSwitch == .bringNext ? .scrollTo : .bringNext
            return appSwitch == .bringNext ? "App switch: bring next to this one" : "App switch: scroll to it"
        case .gapBigger, .gapSmaller:
            step(&layout.gap, action == .gapBigger ? 2 : -2, 0, 40)
            layout.peek = min(layout.peek, max(layout.gap, LayoutOptions.peekFloor))
            return "Gap: \(Int(layout.gap)) pt"
        case .peekBigger, .peekSmaller:
            step(&layout.peek, action == .peekBigger ? 2 : -2, 1, max(layout.gap, LayoutOptions.peekFloor)); return "Edge peek: \(Int(layout.peek)) pt"
        case .animate: animate.toggle(); return "Glide: \(onOff(animate))"
        case .glideLonger, .glideShorter:
            step(&animationDuration, action == .glideLonger ? 0.04 : -0.04, 0.1, 0.5)
            return "Glide time: \(Int((animationDuration * 1000).rounded())) ms"
        case .titleBarSwipe: titleBarSwipe.toggle(); return "Title-bar swipe: \(onOff(titleBarSwipe))"
        case .scrollFaster, .scrollSlower:
            step(&scrollSpeed, action == .scrollFaster ? 0.1 : -0.1, 0.5, 3); return String(format: "Scroll speed: %.1f×", scrollSpeed)
        case .coastLonger, .coastShorter:
            step(&coast, action == .coastLonger ? 0.1 : -0.1, 0, 0.8)
            return coast == 0 ? "Coast: off" : String(format: "Coast: %.1f s", coast)
        case .windowPreviews: windowPreviews.toggle(); return "Window previews: \(onOff(windowPreviews))"
        case .focusBorder: focusBorder.toggle(); return "Focus border: \(onOff(focusBorder))"
        case .borderThicker, .borderThinner:
            step(&borderWidth, action == .borderThicker ? 1 : -1, 1, 8); return "Border width: \(Int(borderWidth)) pt"
        case .stripIndicator: stripIndicator.toggle(); return "Strip indicator: \(onOff(stripIndicator))"
        case .newWindowWider, .newWindowNarrower:
            guard let kind = context.displayClass else { return nil }
            var profile = self.profile(for: kind)
            step(&profile.initial, action == .newWindowWider ? 0.05 : -0.05, 0.1, 1)
            widths[kind.rawValue] = profile
            return "New windows: \(Int((profile.initial * 100).rounded()))%"
        case .floatApp, .stackApp:
            guard let bundleID = context.bundleID else { return "No app in front" }
            let i = rules.firstIndex { $0.bundleID == bundleID }
            let name = i.map { rules[$0].name } ?? context.appName ?? bundleID
            var rule = i.map { rules[$0] } ?? AppRule(bundleID: bundleID, name: name)
            if action == .floatApp { rule.float.toggle() } else { rule.stack.toggle() }
            // A rule that says nothing is no rule (keeps a toggle pair neutral),
            // except the built-in ones, which Settings lists by name.
            let blank = !AppRule.defaults.contains { $0.bundleID == bundleID } && !rule.float && !rule.stack && rule.width == nil && rule.floatTitles.isEmpty
            if let i { if blank { rules.remove(at: i) } else { rules[i] = rule } } else if !blank { rules.append(rule) }
            return action == .floatApp ? "Float \(name): \(onOff(rule.float))" : "Stack \(name): \(onOff(rule.stack))"
        }
    }
}
