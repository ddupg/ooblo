import AppKit

@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    enum Animation {
        case mention, sync

        func frame(at elapsed: Duration) -> (image: StatusIcon.Frame, nextUpdate: Duration)? {
            switch self {
            case .mention:
                let blink = Duration.milliseconds(240)
                let end = Duration.milliseconds(560)
                if elapsed < blink {
                    return (.unread, blink)
                }
                return elapsed < end ? (.mention, end) : nil
            case .sync:
                // One 1.92-second sweep, quantized to 13 reusable pupil positions.
                let interval = Duration.milliseconds(80)
                guard elapsed < interval * 24 else { return nil }
                let step = Int(elapsed / interval)
                let offset = Int((6 * sin(Double(step) * .pi / 12)).rounded())
                return (.sync(offset), interval * (step + 1))
            }
        }
    }

    private final class DisplayObserver: NSView {
        var didChange: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            didChange?()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            didChange?()
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            didChange?()
        }
    }

    private let makeContent: ((NSSize) -> NSViewController)?
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var popover: NSPopover?
    private var dismissalMonitors: [Any] = []
    private var activationObserver: (any NSObjectProtocol)?
    private var icon = StatusIcon()
    private var unreadCount = 0
    private var isOnline = true
    private var animation: Animation?
    private var animationTask: Task<Void, Never>?
    private var animatedFrame: StatusIcon.Frame?

    init(makeContent: ((NSSize) -> NSViewController)?) {
        self.makeContent = makeContent
        super.init()
        guard let button = statusItem.button else { return }
        if makeContent != nil {
            button.target = self
            button.action = #selector(togglePopover)
        }
        button.imagePosition = .imageLeading
        button.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        button.setAccessibilityLabel("Ooblo")

        let observer = DisplayObserver(frame: .zero)
        observer.didChange = { [weak self] in self?.renderIcon() }
        button.addSubview(observer)
        renderSummary()
        renderIcon()
    }

    func update(unreadCount: Int, isOnline: Bool = true) {
        let count = max(0, unreadCount)
        guard self.unreadCount != count || self.isOnline != isOnline else { return }
        let clearedUnread = self.unreadCount > 0 && count == 0
        self.unreadCount = count
        self.isOnline = isOnline
        if !isOnline || clearedUnread {
            resetAnimation()
        }
        renderSummary()
        renderIcon()
    }

    // Call for a newly received mention, after updating the unread summary.
    func indicateMention() {
        guard isOnline, unreadCount > 0, animation != .mention, motionAllowed else { return }
        startAnimation(.mention)
    }

    // Call for a user-initiated refresh. Background polling only updates the summary.
    func indicateSync() {
        guard isOnline, animation == nil, motionAllowed else { return }
        startAnimation(.sync)
    }

    private func startAnimation(_ animation: Animation) {
        let clock = ContinuousClock()
        let start = clock.now
        resetAnimation()
        self.animation = animation
        if let initial = animation.frame(at: .zero) {
            show(initial.image)
        }
        animationTask = Task { [weak self] in
            while !Task.isCancelled {
                // Sample the current phase so a delayed wake never replays missed frames.
                guard let current = animation.frame(at: start.duration(to: clock.now)) else {
                    self?.finishAnimation()
                    return
                }
                self?.show(current.image)
                try? await clock.sleep(until: start + current.nextUpdate)
            }
        }
    }

    #if OOBLO_BENCHMARK
        func openBenchmarkPopover() -> Bool {
            showPopover()
            return popover?.isShown == true
        }
    #endif

    func closePopover() {
        popover?.close()
    }

    func stop() {
        resetAnimation()
        closePopover()
        removeDismissalObservers()
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    @objc private func togglePopover() {
        if let popover {
            popover.performClose(nil)
            return
        }
        showPopover()
    }

    func showPopover() {
        guard popover == nil, let makeContent, let button = statusItem.button, let window = button.window else {
            return
        }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let center = NSPoint(x: anchor.midX, y: anchor.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? window.screen else {
            return
        }
        let limit = Self.popoverLimit(below: anchor, in: screen.visibleFrame)
        guard limit.width > 0, limit.height > 0 else { return }
        let content = makeContent(limit)
        let fittingSize = content.view.fittingSize
        let panel = NSPopover()
        // Let the status button toggle the panel without AppKit dismissing it on mouse-down first.
        panel.behavior = .applicationDefined
        panel.animates = false
        panel.contentViewController = content
        // Anchor the window with the final content size before SwiftUI lays out the hosting view.
        panel.contentSize = NSSize(
            width: fittingSize.width > 0 ? min(fittingSize.width, limit.width) : limit.width,
            height: fittingSize.height > 0 ? min(fittingSize.height, limit.height) : limit.height)
        panel.delegate = self
        panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        guard panel.isShown else { return }
        popover = panel
        // A status item can present a visible but inactive popover over another app.
        NSApp.activate()
        content.view.window?.makeKey()
        observeDismissal(of: panel)
    }

    static func popoverLimit(below anchor: NSRect, in visibleFrame: NSRect) -> NSSize {
        let chromeAllowance: CGFloat = 32
        let availableHeight = min(anchor.minY, visibleFrame.maxY) - visibleFrame.minY
        return NSSize(
            width: max(0, min(414, visibleFrame.width - chromeAllowance)),
            height: max(0, min(548, availableHeight - chromeAllowance)))
    }

    static func isGlobalStatusItemClick(_ event: NSEvent, in frame: NSRect) -> Bool {
        // Global events have screen coordinates. Include the screen edge above the button's visible bounds.
        event.type == .leftMouseDown && NSMouseInRect(event.locationInWindow, frame, false)
    }

    private func observeDismissal(of panel: NSPopover) {
        let mouseDown: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: mouseDown.union(.keyDown)
        ) { [weak self, weak panel] event in
            guard let panel, let panelWindow = panel.contentViewController?.view.window else { return event }
            if event.type == .keyDown {
                if event.window === panelWindow, event.charactersIgnoringModifiers == "\u{1B}" {
                    panel.performClose(nil)
                    return nil
                }
            } else if let clickedWindow = event.window, clickedWindow !== panelWindow {
                let isToggleClick = event.type == .leftMouseDown && clickedWindow === self?.statusItem.button?.window
                if !isToggleClick { panel.performClose(nil) }
            }
            return event
        }
        // The system menu bar can report a global mouse-down before forwarding the button action.
        let globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseDown) { [weak self, weak panel] event in
            if let frame = self?.statusItem.button?.window?.frame, Self.isGlobalStatusItemClick(event, in: frame) {
                return
            }
            Task { @MainActor in panel?.performClose(nil) }
        }
        dismissalMonitors = [localMonitor, globalMonitor].compactMap { $0 }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak panel] notification in
            guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                application.processIdentifier != ProcessInfo.processInfo.processIdentifier
            else { return }
            Task { @MainActor in panel?.performClose(nil) }
        }
    }

    private func removeDismissalObservers() {
        dismissalMonitors.forEach(NSEvent.removeMonitor)
        dismissalMonitors.removeAll()
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
    }

    func popoverDidClose(_ notification: Notification) {
        guard let panel = notification.object as? NSPopover, panel === popover else { return }
        removeDismissalObservers()
        panel.contentViewController = nil
        popover = nil
    }

    private var motionAllowed: Bool {
        !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func show(_ frame: StatusIcon.Frame) {
        guard animatedFrame != frame else { return }
        animatedFrame = frame
        renderIcon()
    }

    private func resetAnimation() {
        animationTask?.cancel()
        animationTask = nil
        animation = nil
        animatedFrame = nil
    }

    private func finishAnimation() {
        resetAnimation()
        renderIcon()
    }

    private func renderSummary() {
        guard let button = statusItem.button else { return }
        let count = unreadCount.formatted()
        let title = unreadCount == 0 ? "" : count
        if button.title != title {
            button.title = title
        }
        let summary = isOnline ? "\(count) unread" : "\(count) unread, offline"
        button.setAccessibilityValue(summary)
        button.toolTip = "Ooblo · \(summary)"
    }

    private func renderIcon() {
        guard let button = statusItem.button else { return }
        let restingFrame: StatusIcon.Frame = unreadCount > 0 ? .unread : .idle
        let frame: StatusIcon.Frame = isOnline ? animatedFrame ?? restingFrame : .offline
        let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let scale = button.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
        let image = icon.image(for: frame, dark: dark, scale: scale)
        if button.image !== image {
            button.image = image
        }
    }
}
