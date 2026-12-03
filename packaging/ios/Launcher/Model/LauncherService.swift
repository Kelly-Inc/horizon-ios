import Foundation

/// The one build of the game Horizon plays.
struct GameVersion: Identifiable, Hashable, Sendable {
    let id: String          // "26.3"
    let downloadSize: Int64
    var installed: Bool
}

struct LaunchSettings: Codable, Equatable, Sendable {
    var resolutionScale: Double = 1.0
    var frameRate: Int = 60
    var toggleSprint = false
    var hotbarOffset: Double = 0
    var hapticsEnabled = true
}

enum InstallEvent: Sendable {
    case progress(done: Int64, total: Int64)
    /// Downloaded files are being decrypted; 0...1.
    case decrypting(Double)
    case verifying
}

/// Everything the UI needs from the real launcher: `RealLauncherService` plugs the horizon-ios
/// downloader (AssetInstaller) and engine bridge (GameLink) in here; `MockLauncherService` drives
/// the preview without a game under it.
@MainActor
protocol LauncherService: Sendable {
    func fetchGame() async throws -> GameVersion
    func install(_ version: GameVersion) -> AsyncThrowingStream<InstallEvent, Error>
    func uninstall(_ version: GameVersion) async throws
    func launch(_ version: GameVersion, settings: LaunchSettings) async throws
}

struct LauncherError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct MockLauncherService: LauncherService {
    func fetchGame() async throws -> GameVersion {
        try await Task.sleep(for: .milliseconds(400))
        return GameVersion(id: "26.3", downloadSize: 512_000_000,
                           installed: UserDefaults.standard.bool(forKey: "mockInstalled"))
    }

    func install(_ version: GameVersion) -> AsyncThrowingStream<InstallEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let total = version.downloadSize
                    var done: Int64 = 0
                    while done < total {
                        try await Task.sleep(for: .milliseconds(50))
                        done = min(total, done + total / 80)
                        continuation.yield(.progress(done: done, total: total))
                    }
                    for step in 1...40 {
                        try await Task.sleep(for: .milliseconds(40))
                        continuation.yield(.decrypting(Double(step) / 40))
                    }
                    continuation.yield(.verifying)
                    try await Task.sleep(for: .milliseconds(800))
                    UserDefaults.standard.set(true, forKey: "mockInstalled")
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func uninstall(_ version: GameVersion) async throws {
        try await Task.sleep(for: .milliseconds(300))
        UserDefaults.standard.set(false, forKey: "mockInstalled")
    }

    func launch(_ version: GameVersion, settings: LaunchSettings) async throws {
        try await Task.sleep(for: .seconds(2))
        throw LauncherError(message: "The game engine isn't connected yet. This build is the launcher UI only.")
    }
}
