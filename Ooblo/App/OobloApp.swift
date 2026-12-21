import AppKit
import OobloCore
import OobloGitHub

@main
enum OobloApp {
    @MainActor
    static func main() {
        // Verify AppKit startup without leaving a headless process running.
        _ = NSApplication.shared
    }
}
