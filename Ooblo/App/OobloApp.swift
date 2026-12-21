import AppKit
import OobloCore
import OobloGitHub

@main
enum OobloApp {
    @MainActor
    static func main() {
        #if OOBLO_BENCHMARK
            let arguments = CommandLine.arguments.dropFirst()
            if arguments.first == "--benchmark" {
                BenchmarkApp.run(fixturePath: arguments.dropFirst().first)
                return
            }
        #endif

        // Verify AppKit startup without leaving a headless process running.
        _ = NSApplication.shared
    }
}
