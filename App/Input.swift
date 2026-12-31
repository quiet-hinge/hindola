import AppKit
import Carbon.HIToolbox
import HindolaEngine
import os

/// Diagnostics: the unified log plus ~/Library/Logs/Hindola/swipe.log, so a
/// gesture that misbehaves can be traced afterwards. Only timing problems
/// are logged by default; gesture positions and engine decisions (which
/// name windows) only with `debugLog` on.
enum swipeLog {
    /// `defaults write com.avisekdas.hindola debugLog -bool true`
    /// Debug builds only: in a release build no other program can switch
    /// on logging that names windows.
    #if DEBUG
    static let verbose = UserDefaults.standard.bool(forKey: "debugLog")
    #else
    static let verbose = false
    #endif
    private static let logger = Logger(subsystem: "com.avisekdas.hindola", category: "swipe")
    private static let queue = DispatchQueue(label: "hindola.log")
    private static let url: URL = {
        let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/Hindola")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("swipe.log")
    }()

    /// Logged only with `debugLog` on.
    static func debug(_ message: @autoclosure () -> String) {
        if verbose { notice(message()) }
    }

    static func notice(_ message: String) {
        logger.notice("\(message, privacy: .private)")
        let line = Date().formatted(.iso8601) + " " + message + "\n"
        queue.async {
            let fm = FileManager.default
            if let size = try? fm.attributesOfItem(atPath: url.path)[.size] as? Int, size > 200_000 {
                try? fm.removeItem(at: url)
            }
            if !fm.fileExists(atPath: url.path) {
                fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        }
    }
}
import HindolaCore

/// Global shortcuts through Carbon hot keys: no extra permission, and the
/// keys never reach the app underneath.
final class Hotkeys {
    static let shared = Hotkeys()

    private var refs: [EventHotKeyRef] = []
    private var actions: [UInt32: Action] = [:]
    private var handler: EventHandlerRef?
    var onAction: ((Action) -> Void)?
    /// Combos macOS refused (usually taken by another app).
    private(set) var failed: [KeyCombo] = []

    func install(_ settings: Preferences) {
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hotKeyID = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
                if let action = Hotkeys.shared.actions[hotKeyID.id] { Hotkeys.shared.onAction?(action) }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        suspend()
        failed = []
        var next: UInt32 = 1
        for action in Action.all {
            for combo in settings.combos(for: action) {
                var ref: EventHotKeyRef?
                let id = EventHotKeyID(signature: OSType(0x484E_444C), id: next) // 'HNDL'
                if RegisterEventHotKey(combo.keyCode, combo.modifiers.rawValue, id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                    refs.append(ref)
                    actions[next] = action
                } else {
                    failed.append(combo)
                }
                next += 1
            }
        }
    }

    /// Unregisters everything (while recording a new shortcut).
    func suspend() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        actions = [:]
    }
}

/// Modifier + scroll moves the strip. Works with any mouse wheel and with
/// two fingers on a trackpad, so it doesn't fight macOS's own swipe gestures.
///
/// The tap runs on its own thread so that scrolling in other apps never
/// waits for Hindola's main thread (which can be stuck behind a hung app's
/// Accessibility calls). Events that can't be Hindola's pass straight
/// through; only gestures that may move the strip go to the main thread.
final class ScrollTap {
    static let shared = ScrollTap()
    private var tap: CFMachPort?
    // Shared with the tap thread.
    private let lock = NSLock()
    private var _modifiers: Modifiers = [.control, .option]
    private var _titleBarSwipe = true
    private var bands: [CGRect] = []
    /// The recognizer is in the middle of a gesture (or swallowing momentum).
    private var busy = false

    var modifiers: Modifiers {
        get { lock.withLock { _modifiers } }
        set { lock.withLock { _modifiers = newValue } }
    }

    var titleBarSwipe: Bool {
        get { lock.withLock { _titleBarSwipe } }
        set {
            lock.withLock { _titleBarSwipe = newValue }
            recognizer.titleBarSwipe = newValue
        }
    }

    /// Title-bar bands of tiled windows; refreshed after each layout.
    func updateBands(_ list: [CGRect]) { lock.withLock { bands = list } }

    func start() {
        guard tap == nil else { return }
        let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: mask, callback: { _, type, event, _ in
            ScrollTap.shared.tapped(type, event)
        }, userInfo: nil)
        guard let tap else {
            // Right after Accessibility is granted the tap can still be refused.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.start() }
            return
        }
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            CFRunLoopRun()
        }
        thread.name = "Hindola scroll tap"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// On the tap thread.
    private func tapped(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Events were lost while disabled: start clean.
            swipeLog.notice("tap disabled by " + (type == .tapDisabledByTimeout ? "timeout" : "user input"))
            DispatchQueue.main.async { ScrollTap.shared.reset() }
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let input = Self.input(event, modifiers: modifiers)
        if passesThrough(input) { return Unmanaged.passUnretained(event) }
        let started = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let age = Double(Int64(started) - Int64(event.timestamp)) / 1e6
        var taken = false
        DispatchQueue.main.sync {
            taken = recognizer.handle(input, Engine.shared) { swipeLog.debug($0) }
            let idle = recognizer.state == .idle && !recognizer.swallowingMomentum
            lock.withLock { busy = !idle }
        }
        let spent = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - started) / 1e6
        if age > 100 || spent > 20 {
            swipeLog.notice(String(format: "slow scroll event: waited %.0f ms, handled in %.1f ms", age, spent))
        }
        return taken ? nil : Unmanaged.passUnretained(event)
    }

    /// Events the recognizer would hand back untouched: no modifier held, no
    /// gesture under way, and not a swipe starting on a title bar.
    private func passesThrough(_ e: ScrollInput) -> Bool {
        lock.withLock {
            guard !e.held, !busy else { return false }
            if e.momentum != 0 || e.phase == 0 { return true }
            guard e.phase == 1 || e.phase == 128, _titleBarSwipe else { return true }
            return !bands.contains { $0.contains(e.point) }
        }
    }

    /// Main thread only.
    private var recognizer = GestureRecognizer()

    func reset() {
        recognizer.reset(Engine.shared)
        lock.withLock { busy = false }
    }

    private static func input(_ event: CGEvent, modifiers: Modifiers) -> ScrollInput {
        ScrollInput(
            phase: event.getIntegerValueField(.scrollWheelEventScrollPhase),
            momentum: event.getIntegerValueField(.scrollWheelEventMomentumPhase),
            dx: event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2),
            dy: event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1),
            point: event.location,
            held: !modifiers.isEmpty && Self.modifiers(of: event.flags) == modifiers)
    }

    private static func modifiers(of flags: CGEventFlags) -> Modifiers {
        var m: Modifiers = []
        if flags.contains(.maskControl) { m.insert(.control) }
        if flags.contains(.maskAlternate) { m.insert(.option) }
        if flags.contains(.maskShift) { m.insert(.shift) }
        if flags.contains(.maskCommand) { m.insert(.command) }
        return m
    }
}

enum KeyNames {
    private static let special: [UInt32: String] = [
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "PgUp", 121: "PgDn",
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "Esc", 117: "⌦",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    /// The character the key produces on the current keyboard layout, so the
    /// sheet reads right on AZERTY, QWERTZ and Dvorak.
    static func name(_ keyCode: UInt32) -> String {
        if let s = special[keyCode] { return s }
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "#\(keyCode)" }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        return data.withUnsafeBytes { buffer -> String in
            guard let layout = buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return "#\(keyCode)" }
            var deadKeys: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length = 0
            let status = UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, 4, &length, &chars)
            guard status == noErr, length > 0 else { return "#\(keyCode)" }
            return String(utf16CodeUnits: chars, count: length).uppercased()
        }
    }

    static func name(_ combo: KeyCombo) -> String { combo.modifiers.symbols + name(combo.keyCode) }

    /// "⌃⌥/", or "none" when the action has no shortcut.
    static func shortcut(_ action: Action, in settings: Preferences) -> String {
        settings.combos(for: action).first.map(name) ?? "none"
    }

    static func modifiers(_ flags: NSEvent.ModifierFlags) -> Modifiers {
        var m: Modifiers = []
        if flags.contains(.control) { m.insert(.control) }
        if flags.contains(.option) { m.insert(.option) }
        if flags.contains(.shift) { m.insert(.shift) }
        if flags.contains(.command) { m.insert(.command) }
        return m
    }
}
