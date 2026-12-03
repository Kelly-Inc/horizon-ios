import Foundation

/// The launcher's line to the real game: `GameLink` runs the engine under it, and `AssetInstaller`
/// puts 26.3's prepared files in place when they are missing.
@MainActor
final class RealLauncherService: LauncherService {
    @MainActor static let shared = RealLauncherService()

    private let game = GameLink()
    private var installer: AssetInstaller?

    private init() {
        // The launcher stands in front of the game until Play hands it back.
        game.gameFilesSetupBusy = { [weak self] in self?.installer != nil }
    }

    /// Set by `horizon_launcher_present` (Present.swift) to the closure that dismisses the launcher.
    var uncover: () -> Void {
        get { game.uncover }
        set { game.uncover = newValue }
    }

    /// Set by the launcher's root to hand the signed-in account over before a launch.
    var prepareSession: () async throws -> Void {
        get { game.prepareSession }
        set { game.prepareSession = newValue }
    }

    /// The game's own view of its startup, for a launcher view that wants to show it.
    var phase: GameLink.Phase { game.phase }
    var problem: String? {
        get { game.problem }
        set { game.problem = newValue }
    }

    func fetchGame() async throws -> GameVersion {
        await game.refresh()
        return GameVersion(id: game.version,
                           downloadSize: Self.installedBytes() ?? Respring.estimatedBytes,
                           installed: AssetInstaller.isInstalled())
    }

    func install(_ version: GameVersion) -> AsyncThrowingStream<InstallEvent, Error> {
        let installer = AssetInstaller()
        self.installer = installer
        let events = installer.install()
        return AsyncThrowingStream { continuation in
            let relay = Task { @MainActor in
                do {
                    for try await event in events { continuation.yield(event) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
                self.installer = nil
                await game.refresh()
            }
            continuation.onTermination = { _ in relay.cancel() }
        }
    }

    func uninstall(_ version: GameVersion) async throws {
        try AssetInstaller().remove()
        await game.refresh()
    }

    func launch(_ version: GameVersion, settings: LaunchSettings) async throws {
        // The engine keeps its own options file; the launcher only speaks for the ones it shows.
        _ = await Bridge.send("options-set maxFps \(settings.frameRate)")
        await game.play()
        if let problem = game.problem {
            game.problem = nil
            throw LauncherError(message: problem)
        }
    }

    /// What the installed tree takes on disk, if it is installed at all.
    private static func installedBytes() -> Int64? {
        guard AssetInstaller.isInstalled() else { return nil }
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let files = FileManager.default.enumerator(at: GameFolder.resources,
                                                         includingPropertiesForKeys: keys)
        else { return nil }
        var total: Int64 = 0
        for case let url as URL in files {
            let values = try? url.resourceValues(forKeys: Set(keys))
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        }
        return total > 0 ? total : nil
    }
}
