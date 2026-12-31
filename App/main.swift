import AppKit

// The same executable also runs as Hindola's crash guard and as a one-shot
// window restore after a crash (see Recovery).
let arguments = CommandLine.arguments
if let i = arguments.firstIndex(of: "--guard"), i + 1 < arguments.count, let parent = pid_t(arguments[i + 1]) {
    Recovery.runGuard(parent: parent)
}
if arguments.contains("--restore") { Recovery.restore() }

// One Hindola at a time: two would fight over the same windows.
if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
    .contains(where: { $0.processIdentifier != getpid() }) {
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
