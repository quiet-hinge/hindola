import Foundation

/// The Hindola key: the modifier combination every default shortcut is built
/// on. Control-Option out of the box; Settings can change it.
public enum HindolaKey {
    public static let standard: Modifiers = [.control, .option]

    /// The choices Settings offers before "Custom".
    public static let presets: [(name: String, modifiers: Modifiers)] = [
        ("Control-Option", [.control, .option]),
        ("Option-Command", [.option, .command]),
        ("Control-Command", [.control, .command]),
        ("Control-Option-Command", [.control, .option, .command]),
    ]

    /// A key that can't swallow typing: at least two modifiers, one of them
    /// Control or Command (Option and Shift alone type letters and symbols),
    /// and no Shift, which the Move shortcuts add themselves.
    public static func isValid(_ key: Modifiers) -> Bool {
        !key.contains(.shift) && key.rawValue.nonzeroBitCount >= 2
            && (key.contains(.control) || key.contains(.command))
    }

    /// Key plus Shift: move, previous width, pop out, float, pause.
    public static func shifted(_ key: Modifiers) -> Modifiers { key.union(.shift) }

    /// Projects open with the key plus one more modifier: Command, or when
    /// the key already has it, Control, else Option. A key with all three
    /// takes Shift (no project shortcut uses Shift and a digit otherwise).
    public static func projects(_ key: Modifiers) -> Modifiers {
        for extra in [Modifiers.command, .control, .option] where !key.contains(extra) { return key.union(extra) }
        return key.union(.shift)
    }

    /// "Control-Option", for text people read.
    public static func words(_ key: Modifiers) -> String { key.words }

    /// A built-in shortcut the Hindola key would shadow.
    public struct Clash: Equatable, Sendable {
        public var combo: KeyCombo
        public var actions: [String]
        /// What the other shortcut does, in plain words.
        public var what: String
    }

    // Virtual key codes (kVK_ANSI_*).
    private static let left: UInt32 = 123, right: UInt32 = 124, esc: UInt32 = 53

    /// Well-known macOS and app shortcuts that Hindola's defaults can land on.
    /// Only combinations a Hindola key can produce are listed.
    static let known: [(keyCode: UInt32, modifiers: Modifiers, what: String)] = {
        let oc: Modifiers = [.option, .command], cc: Modifiers = [.control, .command], coc: Modifiers = [.control, .option, .command]
        return [
            (left, oc, "switches to the previous tab in Chrome and other browsers"),
            (right, oc, "switches to the next tab in Chrome and other browsers"),
            (4, oc, "hides every other app (Hide Others)"),
            (esc, oc, "opens Force Quit"),
            (2, oc, "shows or hides the Dock"),
            (34, oc, "opens Get Info in the Finder and the inspector in other apps"),
            (46, oc, "minimises all of an app's windows"),
            (13, oc, "closes all of an app's windows"),
            (17, oc, "shows or hides the Finder toolbar"),
            (1, oc, "shows or hides the Finder sidebar"),
            (35, oc, "shows or hides the Finder path bar"),
            (37, oc, "opens Downloads in the Finder"),
            (45, oc, "makes a new smart folder in the Finder"),
            (38, oc, "opens the browser's JavaScript console"),
            (32, oc, "shows page source in Safari and Chrome"),
            (8, oc, "starts Inspect Element in Chrome"),
            (28, oc, "turns Accessibility zoom on or off, if you use it"),
            (24, oc, "zooms in with Accessibility zoom, if you use it"),
            (27, oc, "zooms out with Accessibility zoom, if you use it"),
            (12, cc, "locks the screen"),
            (3, cc, "makes the window full screen"),
            (2, cc, "looks up the word under the pointer"),
            (1, cc, "shows or hides the sidebar in many apps"),
            (28, coc, "inverts colours, if you use that Accessibility shortcut"),
        ]
    }()

    /// Shortcuts in `bindings` that land on a well-known one, leaving out
    /// combinations already bound in `existing` (they were there before).
    public static func clashes(in bindings: [String: [KeyCombo]], existing: [String: [KeyCombo]] = [:]) -> [Clash] {
        let before = Set(existing.values.flatMap { $0 })
        var found: [Clash] = []
        for entry in known {
            let combo = KeyCombo(entry.keyCode, entry.modifiers)
            guard !before.contains(combo) else { continue }
            let ids = Action.all.map(\.id).filter { bindings[$0]?.contains(combo) == true }
            if !ids.isEmpty { found.append(Clash(combo: combo, actions: ids, what: entry.what)) }
        }
        return found
    }
}

public extension Modifiers {
    /// "Control-Option-Command": modifier names in the order the symbols use.
    var words: String {
        var names: [String] = []
        if contains(.control) { names.append("Control") }
        if contains(.option) { names.append("Option") }
        if contains(.shift) { names.append("Shift") }
        if contains(.command) { names.append("Command") }
        return names.joined(separator: "-")
    }
}
