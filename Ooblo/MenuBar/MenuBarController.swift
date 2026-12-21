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

    private let makeContent: (() -> NSViewController)?
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var popover: NSPopover?
    private var icon = StatusIcon()
    private var unreadCount = 0
    private var isOnline = true
    private var animation: Animation?
    private var animationTask: Task<Void, Never>?
    private var animatedFrame: StatusIcon.Frame?

    init(makeContent: (() -> NSViewController)?) {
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
            if popover == nil { togglePopover() }
            return popover?.isShown == true
        }
    #endif

    func closePopover() {
        popover?.close()
    }

    func stop() {
        resetAnimation()
        closePopover()
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    @objc private func togglePopover() {
        if let popover {
            popover.performClose(nil)
            return
        }
        guard let makeContent, let button = statusItem.button, button.window != nil else { return }
        let panel = NSPopover()
        panel.behavior = .transient
        panel.contentViewController = makeContent()
        panel.delegate = self
        panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if panel.isShown {
            popover = panel
        }
    }

    func popoverDidClose(_ notification: Notification) {
        popover?.contentViewController = nil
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
