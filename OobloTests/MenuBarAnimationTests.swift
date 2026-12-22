import Foundation

@main
enum MenuBarAnimationTests {
    @MainActor
    static func main() {
        let mention = MenuBarController.Animation.mention
        precondition(mention.frame(at: .milliseconds(239))?.image == .unread)
        precondition(mention.frame(at: .milliseconds(240))?.image == .mention)
        precondition(mention.frame(at: .milliseconds(559))?.nextUpdate == .milliseconds(560))
        precondition(mention.frame(at: .milliseconds(560)) == nil)

        let sync = MenuBarController.Animation.sync
        precondition(sync.frame(at: .zero)?.image == .sync(0))
        precondition(sync.frame(at: .milliseconds(480))?.image == .sync(6))
        precondition(sync.frame(at: .milliseconds(960))?.image == .sync(0))
        precondition(sync.frame(at: .milliseconds(1440))?.image == .sync(-6))

        // A late wake resumes at the current phase or finishes the animation.
        let delayed = sync.frame(at: .milliseconds(1490))
        precondition(delayed?.image == .sync(-6))
        precondition(delayed?.nextUpdate == .milliseconds(1520))
        precondition(sync.frame(at: .milliseconds(1920)) == nil)
        precondition(sync.frame(at: .seconds(30)) == nil)
        precondition(mention.frame(at: .seconds(30)) == nil)
        checkPopoverLimits()
        print("Menu bar animation timing and popover limits passed")
    }

    @MainActor
    private static func checkPopoverLimits() {
        let primary = NSRect(x: 0, y: 80, width: 1920, height: 970)
        let statusItem = NSRect(x: 885, y: 1049, width: 30, height: 32)
        precondition(MenuBarController.popoverLimit(below: statusItem, in: primary) == NSSize(width: 414, height: 548))

        let compactDisplay = NSRect(x: -440, y: -640, width: 440, height: 440)
        let secondaryItem = NSRect(x: -160, y: -224, width: 30, height: 24)
        precondition(
            MenuBarController.popoverLimit(below: secondaryItem, in: compactDisplay) == NSSize(width: 408, height: 384))
    }
}
