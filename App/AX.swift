import AppKit
import ApplicationServices
import HindolaEngine

/// Thin wrapper over an Accessibility window element. Public API only: no
/// private CGS or SkyLight calls, so nothing breaks on a macOS update.
final class AXWindow: ManagedWindow {
    let element: AXUIElement
    let pid: pid_t
    let bundleID: String?

    init(element: AXUIElement, pid: pid_t) {
        self.element = element
        self.pid = pid
        self.bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }

    func isSame(_ other: ManagedWindow) -> Bool {
        guard let other = other as? AXWindow else { return false }
        return CFEqual(element, other.element)
    }

    var role: String? { element.string(kAXRoleAttribute) }
    var subrole: String? { element.string(kAXSubroleAttribute) }
    var title: String { element.string(kAXTitleAttribute) ?? "" }
    var isMinimized: Bool { element.bool(kAXMinimizedAttribute) ?? false }
    var isFullScreen: Bool { element.bool("AXFullScreen") ?? false }
    var isHidden: Bool { NSRunningApplication(processIdentifier: pid)?.isHidden ?? false }

    /// False once the window is closed. A slow app or a window on another
    /// Space still exists.
    var exists: Bool {
        if Unresponsive.isSkipped(pid) { return true }
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &v) != .invalidUIElement
    }

    var isResizable: Bool {
        if Unresponsive.isSkipped(pid) { return false }
        var settable: DarwinBoolean = false
        let error = AXUIElementIsAttributeSettable(element, kAXSizeAttribute as CFString, &settable)
        Unresponsive.note(error, pid)
        return error == .success && settable.boolValue
    }

    /// Ordinary document windows only: dialogs, sheets, palettes and
    /// full-screen windows are left alone.
    var isTileable: Bool {
        role == kAXWindowRole && subrole == kAXStandardWindowSubrole && !isMinimized && !isFullScreen
    }

    var frame: CGRect? {
        guard let p = element.value(kAXPositionAttribute, as: CGPoint.self),
              let s = element.value(kAXSizeAttribute, as: CGSize.self) else { return nil }
        return CGRect(origin: p, size: s)
    }

    /// Size, then position, then size again: apps that clamp size to the
    /// current screen get the right answer once they've moved.
    /// `known` is the frame we last set, which saves reading it back on
    /// every animation frame.
    @discardableResult
    func setFrame(_ r: CGRect, known: CGRect? = nil) -> CGRect? {
        let current = known ?? frame
        let resizing = current?.size != r.size
        if resizing { element.set(kAXSizeAttribute, r.size) }
        if current?.origin != r.origin { element.set(kAXPositionAttribute, r.origin) }
        guard resizing, let after = frame else { return nil }
        if after.size != r.size {
            element.set(kAXSizeAttribute, r.size)
            // Report what the window really took: apps refuse sizes below
            // their minimum.
            if let settled = frame, settled.size != r.size { return settled }
        }
        return nil
    }

    func focus() {
        guard !Unresponsive.isSkipped(pid) else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(app, kAXFocusedWindowAttribute as CFString, element)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        NSRunningApplication(processIdentifier: pid)?.activate(options: [])
    }
}

/// Apps that stop answering Accessibility (hung, or busy for longer than
/// the messaging timeout) are left alone for a few seconds, instead of
/// costing a timeout on every call while Hindola's main thread waits.
enum Unresponsive {
    private static let lock = NSLock()
    private static var until: [pid_t: Double] = [:]
    static let pause = 2.0

    static func isSkipped(_ pid: pid_t) -> Bool {
        lock.withLock {
            guard let t = until[pid] else { return false }
            if CACurrentMediaTime() < t { return true }
            until[pid] = nil
            return false
        }
    }

    static func clearAll() { lock.withLock { until.removeAll() } }

    static func note(_ error: AXError, _ pid: pid_t) {
        guard error == .cannotComplete else { return }
        lock.withLock { until[pid] = CACurrentMediaTime() + pause }
        swipeLog.notice("app \(pid) is not answering Accessibility: left alone for \(Int(pause)) s")
    }
}

extension AXUIElement {
    var pid: pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(self, &pid)
        return pid
    }

    /// Reads an attribute, unless the app is known not to be answering.
    private func copy(_ attribute: String) -> CFTypeRef? {
        let pid = self.pid
        if Unresponsive.isSkipped(pid) { return nil }
        var v: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(self, attribute as CFString, &v)
        Unresponsive.note(error, pid)
        return error == .success ? v : nil
    }

    private func setValue(_ attribute: String, _ value: CFTypeRef) -> Bool {
        let pid = self.pid
        if Unresponsive.isSkipped(pid) { return false }
        let error = AXUIElementSetAttributeValue(self, attribute as CFString, value)
        Unresponsive.note(error, pid)
        return error == .success
    }

    func string(_ attribute: String) -> String? { copy(attribute) as? String }

    func bool(_ attribute: String) -> Bool? { (copy(attribute) as? NSNumber)?.boolValue }

    func element(_ attribute: String) -> AXUIElement? {
        guard let v = copy(attribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    func elements(_ attribute: String) -> [AXUIElement] { (copy(attribute) as? [AXUIElement]) ?? [] }

    func value<T>(_ attribute: String, as: T.Type) -> T? {
        guard let v = copy(attribute), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        let axValue = v as! AXValue
        if T.self == CGPoint.self {
            var p = CGPoint.zero
            return AXValueGetValue(axValue, .cgPoint, &p) ? p as? T : nil
        }
        if T.self == CGSize.self {
            var s = CGSize.zero
            return AXValueGetValue(axValue, .cgSize, &s) ? s as? T : nil
        }
        return nil
    }

    @discardableResult
    func set(_ attribute: String, _ point: CGPoint) -> Bool {
        var p = point
        guard let v = AXValueCreate(.cgPoint, &p) else { return false }
        return setValue(attribute, v)
    }

    @discardableResult
    func set(_ attribute: String, _ size: CGSize) -> Bool {
        var s = size
        guard let v = AXValueCreate(.cgSize, &s) else { return false }
        return setValue(attribute, v)
    }
}

enum Permissions {
    static var accessibility: Bool { AXIsProcessTrusted() }

    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}
