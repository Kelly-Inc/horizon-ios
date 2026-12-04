import Foundation

enum InstallState: Equatable {
    case downloading(done: Int64, total: Int64)
    case decrypting(Double)
    case verifying
    case failed(String)

    var fraction: Double {
        switch self {
        case let .downloading(done, total): total > 0 ? Double(done) / Double(total) : 0
        case .decrypting(let p): p
        case .verifying: 1
        case .failed: 0
        }
    }

    var isActive: Bool {
        switch self { case .downloading, .decrypting, .verifying: true; case .failed: false }
    }

    /// Shown under the title and in the download bar.
    var stepTitle: String {
        switch self {
        case .downloading: "Downloading game files"
        case .decrypting: "Decrypting files"
        case .verifying: "Checking files"
        case .failed: "Download failed"
        }
    }

    /// Cancelling is allowed until the last check starts.
    var canCancel: Bool { self != .verifying }
}

enum LoadState: Equatable { case loading, loaded, failed(String) }

@MainActor
final class LauncherStore: ObservableObject {
    private let service: any LauncherService

    @Published private(set) var game: GameVersion?
    @Published private(set) var loadState: LoadState = .loading
    @Published private(set) var install: InstallState?
    @Published private(set) var isLaunching = false
    @Published var launchError: String?

    @Published var settings: LaunchSettings {
        didSet {
            if let data = try? JSONEncoder().encode(settings) {
                UserDefaults.standard.set(data, forKey: "launchSettings")
            }
        }
    }

    private var installTask: Task<Void, Never>?

    init(service: (any LauncherService)? = nil) {
        self.service = service ?? RealLauncherService.shared
        if let data = UserDefaults.standard.data(forKey: "launchSettings"),
           let saved = try? JSONDecoder().decode(LaunchSettings.self, from: data) {
            self.settings = saved
        } else {
            self.settings = LaunchSettings()
        }
    }

    func load() async {
        loadState = .loading
        do {
            game = try await service.fetchGame()
            loadState = .loaded
        } catch {
            loadState = .failed(error.localizedDescription)
        }
    }

    func installGame() {
        guard let game, installTask == nil else { return }
        install = .downloading(done: 0, total: game.downloadSize)
        installTask = Task {
            do {
                for try await event in service.install(game) {
                    switch event {
                    case let .progress(done, total): install = .downloading(done: done, total: total)
                    case .decrypting(let p): install = .decrypting(p)
                    case .verifying: install = .verifying
                    }
                }
                install = nil
                self.game?.installed = true
            } catch is CancellationError {
                install = nil
            } catch {
                install = .failed(error.localizedDescription)
            }
            installTask = nil
        }
    }

    func cancelInstall() {
        installTask?.cancel()
        installTask = nil
        install = nil
    }

    func removeGame() async {
        guard let game else { return }
        try? await service.uninstall(game)
        self.game?.installed = false
    }

    func launch() async {
        guard let game, game.installed else { return }
        isLaunching = true
        defer { isLaunching = false }
        do {
            try await service.launch(game, settings: settings)
        } catch {
            launchError = error.localizedDescription
        }
    }
}
