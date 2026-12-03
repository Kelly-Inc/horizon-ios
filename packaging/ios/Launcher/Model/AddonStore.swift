import Foundation
import Combine

struct InstalledAddon: Codable, Identifiable, Hashable, Sendable {
    let projectID: String
    let slug: String
    let title: String
    let kind: AddonKind
    let filename: String
    let versionNumber: String
    let iconURL: String?
    var id: String { projectID }
}

enum SearchPhase: Equatable { case idle, loading, loaded, failed(String) }

@MainActor
final class AddonStore: ObservableObject {
    let client = ModrinthClient()
    private let downloader = AddonDownloader()

    @Published var kind: AddonKind = .resourcepack
    @Published var query = ""
    @Published private(set) var results: [ModrinthHit] = []
    @Published private(set) var total = 0
    @Published private(set) var phase: SearchPhase = .idle
    @Published private(set) var loadingMore = false

    /// projectID → 0...1 while downloading.
    @Published private(set) var progress: [String: Double] = [:]
    /// projectID → message after a failed install.
    @Published var errors: [String: String] = [:]
    @Published private(set) var installed: [InstalledAddon] = []

    private var tasks: [String: Task<Void, Never>] = [:]

    init() { installed = Self.loadIndex() }

    // MARK: Search

    func search() async {
        let (q, k) = (query, kind)
        phase = .loading
        do {
            let r = try await client.search(q, kind: k, offset: 0)
            guard q == query, k == kind else { return } // a newer search replaced this one
            results = r.hits
            total = r.totalHits
            phase = .loaded
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func loadMore() async {
        guard !loadingMore, phase == .loaded, results.count < total else { return }
        loadingMore = true
        defer { loadingMore = false }
        let (q, k) = (query, kind)
        if let r = try? await client.search(q, kind: k, offset: results.count), q == query, k == kind {
            let known = Set(results.map(\.id))
            results += r.hits.filter { !known.contains($0.id) }
        }
    }

    func project(_ id: String) async throws -> AddonProject { try await client.project(id) }

    // MARK: Install

    func isInstalled(_ id: String) -> Bool { installed.contains { $0.projectID == id } }

    func install(_ hit: ModrinthHit) {
        guard tasks[hit.id] == nil, !isInstalled(hit.id) else { return }
        let kind = hit.kind ?? self.kind
        errors[hit.id] = nil
        progress[hit.id] = 0
        tasks[hit.id] = Task {
            defer { tasks[hit.id] = nil; progress[hit.id] = nil }
            do {
                guard let version = try await client.latestVersion(of: hit.id, kind: kind),
                      let file = version.primaryFile else {
                    throw ModrinthError(message: "\(hit.title) has no file for Minecraft \(ModrinthClient.gameVersion).")
                }
                for try await p in downloader.download(file, into: Self.folder(for: kind)) {
                    progress[hit.id] = p
                }
                installed.append(InstalledAddon(projectID: hit.id, slug: hit.slug, title: hit.title, kind: kind,
                                                filename: file.filename, versionNumber: version.versionNumber,
                                                iconURL: hit.iconUrl))
                saveIndex()
            } catch is CancellationError {
            } catch {
                errors[hit.id] = error.localizedDescription
            }
        }
    }

    func cancel(_ id: String) {
        tasks[id]?.cancel()
    }

    func remove(_ addon: InstalledAddon) {
        try? FileManager.default.removeItem(at: Self.folder(for: addon.kind).appending(path: addon.filename))
        installed.removeAll { $0.projectID == addon.projectID }
        saveIndex()
    }

    // MARK: Storage

    /// Documents/<folder>, visible in the Files app under Horizon.
    static func folder(for kind: AddonKind) -> URL {
        URL.documentsDirectory.appending(path: kind.folder)
    }

    private static var indexURL: URL { URL.documentsDirectory.appending(path: ".addons.json") }

    private static func loadIndex() -> [InstalledAddon] {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([InstalledAddon].self, from: data) else { return [] }
        // Drop entries whose file was deleted in the Files app.
        return list.filter { FileManager.default.fileExists(atPath: folder(for: $0.kind).appending(path: $0.filename).path) }
    }

    private func saveIndex() {
        if let data = try? JSONEncoder().encode(installed) { try? data.write(to: Self.indexURL, options: .atomic) }
    }
}
