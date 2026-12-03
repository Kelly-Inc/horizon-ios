import CryptoKit
import Foundation

/// What Horizon can take from Modrinth, and where each kind goes.
/// Folder names match the desktop launcher (docs/mod-browser.md in horizon-ios).
enum AddonKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case resourcepack, shader, datapack, mod

    var id: String { rawValue }

    var title: String {
        switch self {
        case .resourcepack: "Resource Packs"
        case .shader: "Shaders"
        case .datapack: "Data Packs"
        case .mod: "Mods"
        }
    }

    var shortTitle: String {
        switch self {
        case .resourcepack: "Packs"
        case .shader: "Shaders"
        case .datapack: "Data"
        case .mod: "Mods"
        }
    }

    var folder: String {
        switch self {
        case .resourcepack: "resourcepacks"
        case .shader: "shaderpacks"
        case .datapack: "datapacks"
        case .mod: "mods"
        }
    }

    /// Modrinth loader filter used when picking the file to download.
    var loaders: [String]? {
        switch self {
        case .resourcepack: ["minecraft"]
        case .shader: ["iris"]
        case .datapack: ["datapack"]
        case .mod: nil
        }
    }

    /// Modrinth's URL segment for the project page.
    var pagePath: String { self == .resourcepack ? "resourcepack" : rawValue }
}

struct ModrinthHit: Decodable, Identifiable, Hashable, Sendable {
    let projectId: String
    let slug: String
    let title: String
    let description: String
    let author: String
    let downloads: Int
    let iconUrl: String?
    let projectType: String?
    var id: String { projectId }
    var kind: AddonKind? { projectType.flatMap(AddonKind.init(rawValue:)) }
    var icon: URL? { iconUrl.flatMap(URL.init(string:)) }
}

struct ModrinthSearch: Decodable, Sendable {
    let hits: [ModrinthHit]
    let totalHits: Int
}

struct AddonProject: Decodable, Sendable {
    let body: String
    let followers: Int
    let updated: Date
    let license: License?
    struct License: Decodable, Sendable { let id: String }
}

struct ModrinthVersion: Decodable, Sendable {
    let id: String
    let versionNumber: String
    let files: [File]

    struct File: Decodable, Sendable {
        let url: URL
        let filename: String
        let size: Int64
        let primary: Bool
        let hashes: [String: String]
    }

    var primaryFile: File? { files.first(where: \.primary) ?? files.first }
}

struct ModrinthError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct ModrinthClient: Sendable {
    static let gameVersion = "26.3"
    private static let base = URL(string: "https://api.modrinth.com/v2")!
    // Modrinth asks API clients for a descriptive User-Agent.
    private static let userAgent = "horizon-launcher-ios/0.1 (github.com/heyskylo/horizon-ios)"

    func search(_ query: String, kind: AddonKind, offset: Int, limit: Int = 20) async throws -> ModrinthSearch {
        try await get("search", [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "facets", value: #"[["project_type:\#(kind.rawValue)"],["versions:\#(Self.gameVersion)"]]"#),
            URLQueryItem(name: "index", value: query.isEmpty ? "downloads" : "relevance"),
            URLQueryItem(name: "offset", value: String(offset)),
            URLQueryItem(name: "limit", value: String(limit)),
        ])
    }

    /// One request across every kind Horizon takes.
    func searchAll(_ query: String, limit: Int = 20) async throws -> ModrinthSearch {
        let types = AddonKind.allCases.map { "\"project_type:\($0.rawValue)\"" }.joined(separator: ",")
        return try await get("search", [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "facets", value: "[[\(types)],[\"versions:\(Self.gameVersion)\"]]"),
            URLQueryItem(name: "limit", value: String(limit)),
        ])
    }

    func project(_ id: String) async throws -> AddonProject {
        try await get("project/\(id)", [])
    }

    /// The newest version made for 26.3, or nil when the project has none.
    func latestVersion(of id: String, kind: AddonKind) async throws -> ModrinthVersion? {
        var items = [URLQueryItem(name: "game_versions", value: #"["\#(Self.gameVersion)"]"#)]
        if let loaders = kind.loaders {
            items.append(URLQueryItem(name: "loaders", value: "[" + loaders.map { "\"\($0)\"" }.joined(separator: ",") + "]"))
        }
        let versions: [ModrinthVersion] = try await get("project/\(id)/version", items)
        return versions.first
    }

    private func get<T: Decodable>(_ path: String, _ items: [URLQueryItem]) async throws -> T {
        var components = URLComponents(url: Self.base.appending(path: path), resolvingAgainstBaseURL: false)!
        if !items.isEmpty { components.queryItems = items }
        var request = URLRequest(url: components.url!)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw ModrinthError(message: code == 429 ? "Modrinth is busy. Try again in a minute."
                                                     : "Modrinth answered with error \(code).")
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { d in
            let s = try d.singleValueContainer().decode(String.self)
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = f.date(from: s) { return date }
            f.formatOptions = [.withInternetDateTime]
            return f.date(from: s) ?? .distantPast
        }
        return try decoder.decode(T.self, from: data)
    }
}

/// Downloads one file with the same checks as the desktop launcher:
/// HTTPS from cdn.modrinth.com only, a plain file name, written to a hidden
/// `.part` file and moved into place only when size and SHA-512 match.
struct AddonDownloader: Sendable {
    func download(_ file: ModrinthVersion.File, into folder: URL) -> AsyncThrowingStream<Double, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try Self.check(file)
                    guard let expected = file.hashes["sha512"]?.lowercased() else {
                        throw ModrinthError(message: "Modrinth lists no checksum for this file, so it wasn't installed.")
                    }
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let part = folder.appending(path: ".\(file.filename).part")
                    let final = folder.appending(path: file.filename)
                    FileManager.default.createFile(atPath: part.path, contents: nil)
                    let handle = try FileHandle(forWritingTo: part)
                    defer { try? handle.close() }

                    let (bytes, response) = try await URLSession.shared.bytes(from: file.url)
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                        throw ModrinthError(message: "The download failed. Try again.")
                    }

                    var hasher = SHA512()
                    var buffer = Data(capacity: 1 << 16)
                    var written: Int64 = 0
                    var lastReport = 0.0
                    for try await byte in bytes {
                        buffer.append(byte)
                        if buffer.count == 1 << 16 {
                            hasher.update(data: buffer); try handle.write(contentsOf: buffer)
                            written += Int64(buffer.count); buffer.removeAll(keepingCapacity: true)
                            let p = Double(written) / Double(max(file.size, 1))
                            if p - lastReport > 0.01 { continuation.yield(p); lastReport = p }
                        }
                    }
                    hasher.update(data: buffer); try handle.write(contentsOf: buffer)
                    written += Int64(buffer.count)
                    try handle.close()

                    let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
                    guard written == file.size, digest == expected else {
                        try? FileManager.default.removeItem(at: part)
                        throw ModrinthError(message: "The file didn't match Modrinth's checksum, so it wasn't installed.")
                    }
                    try? FileManager.default.removeItem(at: final)
                    try FileManager.default.moveItem(at: part, to: final)
                    continuation.yield(1)
                    continuation.finish()
                } catch {
                    try? FileManager.default.removeItem(at: folder.appending(path: ".\(file.filename).part"))
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func check(_ file: ModrinthVersion.File) throws {
        guard file.url.scheme == "https", file.url.host() == "cdn.modrinth.com" else {
            throw ModrinthError(message: "This file isn't hosted by Modrinth, so it wasn't downloaded.")
        }
        let name = file.filename
        let bad = name.isEmpty || name.hasPrefix(".") || name.contains("/") || name.contains("\\")
            || name.contains("..") || name.contains(where: { "<>:\"|?*".contains($0) || $0.isNewline })
        if bad { throw ModrinthError(message: "The file has an unsafe name, so it wasn't downloaded.") }
    }
}
