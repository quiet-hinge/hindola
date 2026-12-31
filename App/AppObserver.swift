import AppKit
import ApplicationServices

/// Watches one app's windows through Accessibility notifications and passes
/// them to the engine.
final class AppObserver {
    enum Event {
        case created(AXUIElement)
        case destroyed(AXUIElement)
        case focused(AXUIElement)
        case moved(AXUIElement)
        case resized(AXUIElement)
        case minimized(AXUIElement)
        case restored(AXUIElement)
        case appHidden, appShown
    }

    let pid: pid_t
    let app: AXUIElement
    private var observer: AXObserver?
    private let handler: (AppObserver, Event) -> Void

    private static let appNotifications = [
        kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification,
        kAXApplicationHiddenNotification, kAXApplicationShownNotification,
    ]
    private static let windowNotifications = [
        kAXUIElementDestroyedNotification, kAXWindowMovedNotification, kAXWindowResizedNotification,
        kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
    ]

    init?(pid: pid_t, handler: @escaping (AppObserver, Event) -> Void) {
        self.pid = pid
        self.app = AXUIElementCreateApplication(pid)
        self.handler = handler
        // Moving windows of a slow app must not stall the whole engine.
        AXUIElementSetMessagingTimeout(app, 1.0)

        let callback: AXObserverCallback = { _, element, notification, refcon in
            guard let refcon else { return }
            let me = Unmanaged<AppObserver>.fromOpaque(refcon).takeUnretainedValue()
            me.dispatch(element, notification as String)
        }
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer else { return nil }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var subscribed = false
        for n in Self.appNotifications {
            subscribed = (AXObserverAddNotification(observer, app, n as CFString, refcon) == .success) || subscribed
        }
        // An app still starting up rejects observers; the engine retries.
        guard subscribed else { return nil }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    deinit {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
    }

    var windows: [AXUIElement] { app.elements(kAXWindowsAttribute) }
    var focusedWindow: AXUIElement? { app.element(kAXFocusedWindowAttribute) }

    func watch(window: AXUIElement) {
        guard let observer, !Unresponsive.isSkipped(pid) else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for n in Self.windowNotifications {
            AXObserverAddNotification(observer, window, n as CFString, refcon)
        }
    }

    func unwatch(window: AXUIElement) {
        guard let observer else { return }
        for n in Self.windowNotifications {
            AXObserverRemoveNotification(observer, window, n as CFString)
        }
    }

    private func dispatch(_ element: AXUIElement, _ notification: String) {
        let event: Event
        switch notification {
        case kAXWindowCreatedNotification: event = .created(element)
        case kAXUIElementDestroyedNotification: event = .destroyed(element)
        case kAXFocusedWindowChangedNotification: event = .focused(element)
        case kAXWindowMovedNotification: event = .moved(element)
        case kAXWindowResizedNotification: event = .resized(element)
        case kAXWindowMiniaturizedNotification: event = .minimized(element)
        case kAXWindowDeminiaturizedNotification: event = .restored(element)
        case kAXApplicationHiddenNotification: event = .appHidden
        case kAXApplicationShownNotification: event = .appShown
        default: return
        }
        handler(self, event)
    }
}
