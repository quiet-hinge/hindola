import AppKit
import SwiftUI

/// A brief, quiet confirmation near the bottom of the screen ("Loop: off"),
/// for options changed by shortcut. Never takes focus or clicks.
final class Hud {
    static let shared = Hud()

    private var window: NSWindow?
    private var hideTask: DispatchWorkItem?

    func show(_ text: String) {
        guard let screen = NSScreen.main else { return }
        let w = window ?? makeWindow()
        window = w
        let host = NSHostingView(rootView: HudView(text: text))
        let size = host.fittingSize
        w.contentView = host
        let area = screen.visibleFrame
        w.setFrame(CGRect(x: area.midX - size.width / 2, y: area.minY + 56, width: size.width, height: size.height), display: true)
        NSAnimationContext.runAnimationGroup { $0.duration = 0; w.animator().alphaValue = 1 }
        w.orderFrontRegardless()
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        hideTask?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.hide() }
        hideTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: task)
    }

    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.hasShadow = false
        w.level = .floating
        w.isReleasedWhenClosed = false
        // Transient, like the strip indicator: hidden during Mission Control.
        w.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        return w
    }

    private func hide() {
        hideTask = nil
        guard let w = window, w.isVisible else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            w.orderOut(nil)
        } else {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; w.animator().alphaValue = 0 },
                                                 completionHandler: { [weak w] in if w?.alphaValue == 0 { w?.orderOut(nil) } })
        }
    }
}

struct HudView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 15, weight: .medium))
            .padding(.horizontal, 18).padding(.vertical, 9)
            .background(Capsule().fill(.regularMaterial))
            .overlay(Capsule().strokeBorder(.primary.opacity(0.08)))
            .padding(6)
    }
}
