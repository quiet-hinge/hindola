// Runs inside the test VM. Posts real input and reports window frames.
//   driver frames                      JSON list of on-screen app windows
//   driver key <keycode> <mods>        mods: c=control o=option s=shift m=command
//   driver swipe <x> <y> <dx> <flick>  two-finger swipe with gesture phases
//   driver wheel <x> <y> <dy> <mods>   mouse-wheel notches with modifiers held
//   driver drag <x1> <y1> <x2> <y2>    press, drag and release the left button
//   driver click <x> <y>
//   driver dclick <x> <y>              double-click
//   driver resize-edge <x> <y> <dx>    drag a window's right edge
//   driver shot <path>                 screenshot of the main display
//   driver trusted                     prints whether this process may post events
import AppKit
import CoreGraphics

let args = Array(CommandLine.arguments.dropFirst())
func num(_ i: Int) -> Double { Double(args[i]) ?? 0 }
func pause(_ s: Double) { usleep(useconds_t(s * 1_000_000)) }

func flags(_ s: String) -> CGEventFlags {
    var f: CGEventFlags = []
    if s.contains("c") { f.insert(.maskControl) }
    if s.contains("o") { f.insert(.maskAlternate) }
    if s.contains("s") { f.insert(.maskShift) }
    if s.contains("m") { f.insert(.maskCommand) }
    return f
}

func scroll(_ p: CGPoint, phase: Int64, momentum: Int64 = 0, dx: Double, dy: Double, mods: CGEventFlags = []) {
    let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0)!
    e.location = p
    e.flags = mods
    e.setIntegerValueField(.scrollWheelEventIsContinuous, value: phase == 0 && momentum == 0 ? 0 : 1)
    e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
    e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
    e.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: dx)
    e.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: dy)
    e.post(tap: .cghidEventTap)
    pause(0.008)
}

func mouse(_ type: CGEventType, _ p: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap)
}

switch args.first {
case "frames":
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    // Which windows are ordinary document windows (what Hindola tiles), from
    // Accessibility: frame -> subrole, per app.
    var subroles: [pid_t: [(CGRect, String)]] = [:]
    func axFrames(_ pid: pid_t) -> [(CGRect, String)] {
        if let known = subroles[pid] { return known }
        var value: CFTypeRef?
        let app = AXUIElementCreateApplication(pid)
        AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
        let found = ((value as? [AXUIElement]) ?? []).compactMap { el -> (CGRect, String)? in
            var p: CFTypeRef?, z: CFTypeRef?, r: CFTypeRef?
            AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &p)
            AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &z)
            AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &r)
            var pt = CGPoint.zero, sz = CGSize.zero
            guard let p, let z else { return nil }
            AXValueGetValue(p as! AXValue, .cgPoint, &pt)
            AXValueGetValue(z as! AXValue, .cgSize, &sz)
            return (CGRect(origin: pt, size: sz), (r as? String) ?? "")
        }
        subroles[pid] = found
        return found
    }
    var out: [[String: Any]] = []
    for w in list where (w[kCGWindowLayer as String] as? Int) == 0 {
        let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
        guard (b["Width"] ?? 0) > 100, (b["Height"] ?? 0) > 60 else { continue }
        let pid = w[kCGWindowOwnerPID as String] as? pid_t ?? 0
        let rect = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
        let subrole = axFrames(pid).first { abs($0.0.minX - rect.minX) < 2 && abs($0.0.minY - rect.minY) < 2 && abs($0.0.width - rect.width) < 2 }?.1 ?? "?"
        out.append(["id": w[kCGWindowNumber as String] ?? 0, "owner": w[kCGWindowOwnerName as String] ?? "",
                    "pid": pid, "title": w[kCGWindowName as String] ?? "", "subrole": subrole,
                    "x": b["X"] ?? 0, "y": b["Y"] ?? 0, "w": b["Width"] ?? 0, "h": b["Height"] ?? 0])
    }
    let front = NSWorkspace.shared.frontmostApplication
    let screens = NSScreen.screens.map { s -> [String: Double] in
        let h = NSScreen.screens[0].frame.height
        return ["x": s.visibleFrame.minX, "y": h - s.visibleFrame.maxY, "w": s.visibleFrame.width, "h": s.visibleFrame.height]
    }
    let json: [String: Any] = ["windows": out, "frontPid": front?.processIdentifier ?? 0, "front": front?.localizedName ?? "", "screens": screens]
    print(String(data: try! JSONSerialization.data(withJSONObject: json), encoding: .utf8)!)
case "key":
    let code = CGKeyCode(num(1)), mods = flags(args.count > 2 ? args[2] : "")
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
        e.flags = mods
        e.post(tap: .cghidEventTap)
        pause(0.02)
    }
case "swipe":
    let p = CGPoint(x: num(1), y: num(2)), dx = num(3), flick = args.count > 4 && args[4] == "1"
    let steps = flick ? 8 : 24
    scroll(p, phase: 128, dx: 0, dy: 0)
    scroll(p, phase: 1, dx: 0, dy: 0)
    for _ in 0..<steps { scroll(p, phase: 2, dx: dx / Double(steps), dy: 0) }
    scroll(p, phase: 4, dx: 0, dy: 0)
    if flick { for m in [Int64(1), 2, 2, 2, 2, 3] { scroll(p, phase: 0, momentum: m, dx: dx / Double(steps) * 0.5, dy: 0) } }
case "wheel":
    let p = CGPoint(x: num(1), y: num(2)), mods = flags(args.count > 4 ? args[4] : "co")
    for _ in 0..<4 { scroll(p, phase: 0, dx: 0, dy: num(3), mods: mods); pause(0.04) }
case "drag", "resize-edge":
    let a = CGPoint(x: num(1), y: num(2))
    let b = args[0] == "drag" ? CGPoint(x: num(3), y: num(4)) : CGPoint(x: num(1) + num(3), y: num(2))
    mouse(.mouseMoved, a); pause(0.05)
    mouse(.leftMouseDown, a); pause(0.1)
    for i in 1...12 {
        let t = Double(i) / 12
        mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)); pause(0.03)
    }
    pause(0.1)
    mouse(.leftMouseUp, b)
case "click":
    let p = CGPoint(x: num(1), y: num(2))
    mouse(.mouseMoved, p); pause(0.05); mouse(.leftMouseDown, p); pause(0.05); mouse(.leftMouseUp, p)
case "dclick":
    // driver dclick <x> <y>: a real double-click (click count 2 on the second pair)
    let p = CGPoint(x: num(1), y: num(2))
    mouse(.mouseMoved, p); pause(0.05)
    for n in 1...2 {
        for t in [CGEventType.leftMouseDown, .leftMouseUp] {
            let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!
            e.flags = []   // a key press leaves the modifiers it carried looking held
            e.setIntegerValueField(.mouseEventClickState, value: Int64(n))
            e.post(tap: .cghidEventTap)
            pause(0.04)
        }
    }
case "shot":
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    task.arguments = ["-x", "-m", args[1]]
    try? task.run(); task.waitUntilExit()
case "modes":
    // driver modes            list display modes (points)
    // driver modes <w> <h>    switch the main display to that size
    let d = CGMainDisplayID()
    let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
    let modes = (CGDisplayCopyAllDisplayModes(d, opts) as? [CGDisplayMode]) ?? []
    if args.count >= 3, let w = Int(args[1]), let h = Int(args[2]) {
        guard let m = modes.first(where: { $0.width == w && $0.height == h }) else { print("no \(w)x\(h) mode"); exit(1) }
        var config: CGDisplayConfigRef?
        CGBeginDisplayConfiguration(&config)
        CGConfigureDisplayWithDisplayMode(config, d, m, nil)
        print(CGCompleteDisplayConfiguration(config, .permanently) == .success ? "now \(w)x\(h)" : "failed")
    } else {
        print(Set(modes.map { "\($0.width)x\($0.height)" }).sorted().joined(separator: " "))
    }
case "trusted":
    print(AXIsProcessTrusted(), CGPreflightPostEventAccess(), CGPreflightScreenCaptureAccess())
default:
    print("usage: driver frames|key|swipe|wheel|drag|click|resize-edge|shot|trusted")
}
