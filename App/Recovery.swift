import AppKit
import ApplicationServices
import HindolaEngine

/// Crash safety. Hindola parks windows out of sight; if it dies without
/// putting them back (a crash, Force Quit), they would stay there until it
/// next starts. A guard process (this same executable, run with `--guard`)
/// waits for Hindola to exit. If the crash record is still there, which a
/// clean quit or pause removes, it relaunches Hindola with `--restore` just
/// long enough to put every window back where it was.
enum Recovery {
    /// In Hindola: start the guard for this run.
    static func startGuard() {
        guard let exe = Bundle.main.executableURL else { return }
        let process = Process()
        process.executableURL = exe
        process.arguments = ["--guard", String(getpid())]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    /// In the guard: waits for Hindola to exit, then restores if needed.
    static func runGuard(parent: pid_t) -> Never {
        // `killall Hindola` reaches the guard too (same name): it stays to
        // put windows back, and leaves by itself once Hindola has gone.
        for s in [SIGTERM, SIGHUP, SIGINT] { signal(s, SIG_IGN) }
        let source = DispatchSource.makeProcessSource(identifier: parent, eventMask: .exit, queue: .main)
        source.setEventHandler { parentExited() }
        source.resume()
        if kill(parent, 0) != 0 { parentExited() }
        dispatchMain()
    }

    private static func parentExited() {
        // Give a clean quit a moment to finish removing the record.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
                .contains { $0.processIdentifier != getpid() }
            // A Hindola started again in the meantime recovers by itself.
            if FileManager.default.fileExists(atPath: Store.originalsURL.path), !running {
                let open = Process()
                open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                open.arguments = ["-a", Bundle.main.bundlePath, "--args", "--restore"]
                try? open.run()
                open.waitUntilExit()
            }
            exit(0)
        }
    }

    /// Run as `--restore`: puts windows back from the crash record and quits.
    /// Records for windows not found (another Space) are kept for the next
    /// launch; records for apps that have quit are dropped.
    static func restore() -> Never {
        // Only a record Hindola signed (see LocalKey): another program can't
        // use this to move windows.
        var records = Store.loadOriginals()
        guard AXIsProcessTrusted(), !records.isEmpty else { exit(0) }
        let screens = NSScreen.screens.map { Coordinates.toAX($0.visibleFrame) }
        let managedPIDs = Set(records.map(\.pid))
        for pid in Set(records.map(\.pid)) {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 1.0)
            for element in app.elements(kAXWindowsAttribute) {
                let window = AXWindow(element: element, pid: pid)
                // Ordinary document windows only, as Hindola tiles: never a
                // dialog, sheet or panel.
                guard window.role == kAXWindowRole, window.subrole == kAXStandardWindowSubrole, let frame = window.frame,
                      let i = OriginalFrame.match(records, pid: pid, title: LocalKey.fingerprint(window.title), frame: frame) else { continue }
                var target = records.remove(at: i).frame
                guard target.width >= 50, target.height >= 50 else { continue }
                // Its old spot is on a display that's gone: bring it onto the main one.
                if let v = screens.first, !screens.contains(where: { $0.intersection(target).width > 100 }) {
                    let w = min(target.width, v.width), h = min(target.height, v.height)
                    target = CGRect(x: v.minX + (v.width - w) / 2, y: v.minY + (v.height - h) / 2, width: w, height: h)
                }
                window.setFrame(target, known: nil)
            }
        }
        // A record goes stale when Hindola dies mid-glide. Whatever didn't
        // match, no window of an app Hindola was managing stays stranded
        // off screen: it comes back, at its own record's size when one is left.
        for pid in managedPIDs {
            let app = AXUIElementCreateApplication(pid)
            for element in app.elements(kAXWindowsAttribute) {
                let window = AXWindow(element: element, pid: pid)
                guard window.role == kAXWindowRole, window.subrole == kAXStandardWindowSubrole, !window.isMinimized,
                      let frame = window.frame, let v = screens.first,
                      !screens.contains(where: { $0.intersection(frame).width > 100 && $0.intersection(frame).height > 100 })
                else { continue }
                var size = frame.size
                if let i = records.firstIndex(where: { $0.pid == pid }) { size = records.remove(at: i).frame.size }
                let w = min(max(size.width, 200), v.width), h = min(max(size.height, 150), v.height)
                window.setFrame(CGRect(x: v.minX + (v.width - w) / 2, y: v.minY + (v.height - h) / 2, width: w, height: h), known: nil)
            }
        }
        let left = records.filter { NSRunningApplication(processIdentifier: $0.pid) != nil }
        if left.isEmpty {
            try? FileManager.default.removeItem(at: Store.originalsURL)
        } else if let data = LocalKey.seal(left) {
            try? data.write(to: Store.originalsURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Store.originalsURL.path)
        }
        exit(0)
    }
}
