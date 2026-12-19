import AppKit

/// AppKit can stop the run loop used by `swift test`, which then skips the remaining tests and reports success.
/// Running UI tests inside the application's own run loop avoids that.
enum TestHost {
    private static let launch: Void = RunLoop.main.perform { MainActor.assumeIsolated { NSApplication.shared.run() } }

    static func start() async throws {
        launch
        while !NSApplication.shared.isRunning { try await Task.sleep(for: .milliseconds(1)) }
    }
}
