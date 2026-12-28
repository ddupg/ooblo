import AppKit

/// Observes only the current presentation. The status button owns toggling the inbox.
@MainActor
final class PopoverDismissal {
    private let monitors: [Any]
    private let activationObserver: any NSObjectProtocol

    init(panel: NSPopover, button: NSStatusBarButton) {
        let mouseDown: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let local = NSEvent.addLocalMonitorForEvents(
            matching: mouseDown.union(.keyDown)
        ) { [weak panel, weak button] event in
            guard let panel, let inbox = panel.contentViewController?.view.window else { return event }
            switch Self.action(for: event, in: inbox, statusWindow: button?.window) {
            case .passThrough: return event
            case .dismiss:
                panel.performClose(nil)
                return event
            case .dismissAndConsume:
                panel.performClose(nil)
                return nil
            }
        }
        // The system menu bar can report a global mouse-down before forwarding the button action.
        let global = NSEvent.addGlobalMonitorForEvents(matching: mouseDown) { [weak panel, weak button] event in
            if let frame = button?.window?.frame, Self.isGlobalStatusItemClick(event, in: frame) { return }
            Task { @MainActor in panel?.performClose(nil) }
        }
        monitors = [local, global].compactMap { $0 }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak panel] notification in
            guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                application.processIdentifier != ProcessInfo.processInfo.processIdentifier
            else { return }
            Task { @MainActor in panel?.performClose(nil) }
        }
    }

    isolated deinit {
        monitors.forEach(NSEvent.removeMonitor)
        NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
    }

    enum Action {
        case passThrough, dismiss, dismissAndConsume
    }

    static func action(for event: NSEvent, in inbox: NSWindow, statusWindow: NSWindow?) -> Action {
        guard let window = event.window else { return .passThrough }
        if event.type == .keyDown {
            // Escape belongs to the innermost presentation.
            return window === inbox && inbox.attachedSheet == nil && event.charactersIgnoringModifiers == "\u{1B}"
                ? .dismissAndConsume : .passThrough
        }
        if window === statusWindow {
            return event.type == .leftMouseDown ? .passThrough : .dismiss
        }

        // A single interaction can span several windows. Only a different, independent window
        // is evidence of an outside click. Leave unowned utility panels and menus to AppKit.
        var owner = window
        while owner !== inbox, let parent = owner.sheetParent ?? owner.parent {
            owner = parent
        }
        return owner !== inbox && owner.canBecomeMain ? .dismiss : .passThrough
    }

    static func isGlobalStatusItemClick(_ event: NSEvent, in frame: NSRect) -> Bool {
        // Global events have screen coordinates. Include the screen edge above the button's visible bounds.
        event.type == .leftMouseDown && NSMouseInRect(event.locationInWindow, frame, false)
    }
}
