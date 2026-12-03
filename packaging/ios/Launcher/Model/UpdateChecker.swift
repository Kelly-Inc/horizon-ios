import Foundation
import Combine

/// A published build of the iOS app, read from a GitHub release named like
/// "Horizon iOS 0.1.66 — build 113".
struct AppRelease: Equatable, Identifiable, Sendable {
    let version: String
    let build: String
    let url: URL
    var notes: String = ""
    var published: Date?

    /// 0.1.66 build 109.1 → [0, 1, 66, 109, 1]: compared element by element.
    var key: [Int] { Self.key(version, build) }
    var id: String { "\(version)+\(build)" }

    static func key(_ version: String, _ build: String) -> [Int] {
        let v = version.split(separator: ".").map { Int($0) ?? 0 }
        let padded = v + Array(repeating: 0, count: max(0, 3 - v.count))
        return padded + build.split(separator: ".").map { Int($0) ?? 0 }
    }
}

private struct GitHubRelease: Decodable {
    let name: String?
    let htmlUrl: URL
    let body: String?
    let publishedAt: Date?
    let draft: Bool
    let prerelease: Bool
}

@MainActor
final class UpdateChecker: ObservableObject {
    private static let releasesURL = URL(string: "https://api.github.com/repos/heyskylo/horizon-ios/releases?per_page=15")!
    private static let pattern = try! NSRegularExpression(pattern: #"(\d+(?:\.\d+)+)\D+build\s*(\d+(?:\.\d+)?)"#,
                                                         options: .caseInsensitive)

    /// Set when GitHub has a newer build than this one.
    @Published private(set) var available: AppRelease?
    /// Every published build, newest first. Feeds the release notes screen.
    @Published private(set) var releases: [AppRelease] = []
    @Published private(set) var releasesFailed = false
    private var lastCheck: Date?

    /// Whether this release is the build that's running.
    func isCurrent(_ r: AppRelease) -> Bool { r.key == AppRelease.key(current.version, current.build) }
    /// Whether this release is newer than the running build.
    func isNewer(_ r: AppRelease) -> Bool { AppRelease.key(current.version, current.build).lexicographicallyPrecedes(r.key) }

    /// For the release notes screen: fetch now even if checked within the hour.
    func reload() async {
        lastCheck = nil
        await check()
    }

    var current: (version: String, build: String) {
        let info = Bundle.main.infoDictionary
        return (info?["CFBundleShortVersionString"] as? String ?? "0",
                info?["CFBundleVersion"] as? String ?? "0")
    }

    /// Runs at launch and when the app comes back to the front, at most once an hour.
    func check() async {
        if let lastCheck, Date().timeIntervalSince(lastCheck) < 3600 { return }
        lastCheck = Date()

        var request = URLRequest(url: Self.releasesURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("horizon-launcher-ios", forHTTPHeaderField: "User-Agent")
        // Offline or rate-limited: say nothing, try again next time.
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { releasesFailed = releases.isEmpty; return }
        releasesFailed = false

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        guard let releases = try? decoder.decode([GitHubRelease].self, from: data) else { return }

        self.releases = releases
            .filter { !$0.draft && !$0.prerelease }
            .compactMap(Self.parse)
            .sorted { $1.key.lexicographicallyPrecedes($0.key) }
        let newest = self.releases.first

        let (version, build) = current
        guard let newest,
              AppRelease.key(version, build).lexicographicallyPrecedes(newest.key) else {
            available = nil
            return
        }
        available = newest
    }

    /// Hides the banner until the next check (next launch, or back in the app after an hour).
    func dismiss() {
        available = nil
    }

    private static func parse(_ r: GitHubRelease) -> AppRelease? {
        guard let name = r.name,
              let m = pattern.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
              let v = Range(m.range(at: 1), in: name), let b = Range(m.range(at: 2), in: name) else { return nil }
        return AppRelease(version: String(name[v]), build: String(name[b]), url: r.htmlUrl,
                          notes: r.body ?? "", published: r.publishedAt)
    }
}
