import CommonCrypto
import Darwin
import Foundation

/// The 26.3 prepared tree as `https://assets.respring.lol` publishes it: one `.enc` file per prepared
/// file, every URL in `asset-urls.txt`, and the key's public salt beside them
/// (https://assets.respring.lol/DECRYPTION-INSTRUCTIONS.txt).
enum Respring {
    static let base = URL(string: "https://assets.respring.lol/26.3/")!
    static let list = URL(string: "https://assets.respring.lol/asset-urls.txt")!
    static let salt = URL(string: "https://assets.respring.lol/26.3/.horizon-enc-salt")!

    /// The one place the password lives. A client that ships it can be read by anyone who has the
    /// client, so this is a light obstacle around Mojang's files, not protection of a secret.
    static let password = "TnVaIflBco"
    /// The public salt, used when `.horizon-enc-salt` cannot be fetched. Not secret.
    static let saltHex = "6901f92b3bc6b3477f0b2d9dc8f1303b"

    /// The size of every file in the download list (26.3: 625.2 MB over 28,180 files, measured with
    /// HEAD requests in December 2026). The list carries no sizes, so this is the download's total:
    /// it only grows if more bytes than this actually arrive.
    static let estimatedBytes: Int64 = 626_000_000

    /// The prepared files the game reads before it can draw anything (`horizon-client::import`).
    static let requiredTables = ["horizon-resources.json", "facts.json", "block-tags.json",
                                 "block-behaviours.json", "gameplay-facts.json", "items.json"]
    /// The `horizon-prepare` output version this launcher installs (`horizon-prepare::OUTPUT_VERSION`).
    static let outputVersion = 5
}

/// The file format every `.enc` has: bytes 0..15 are the IV, the rest is AES-256-CBC ciphertext with
/// PKCS#7 padding under a PBKDF2-HMAC-SHA256 key. No header, no MAC, no metadata.
enum AssetDecryption {
    enum Failure: LocalizedError, Equatable {
        case salt
        case key(Int32)
        case empty
        case notBlockAligned(Int)
        case cipher(Int32)

        var errorDescription: String? {
            switch self {
            case .salt: "The download's salt is not 32 hex characters."
            case let .key(status): "Horizon couldn't derive the download's key (error \(status))."
            case .empty: "The downloaded file is empty."
            case let .notBlockAligned(count): "The downloaded file is \(count) bytes, which no encrypted file is."
            case let .cipher(status): "The downloaded file couldn't be decrypted (error \(status))."
            }
        }
    }

    /// PBKDF2-HMAC-SHA256, 200,000 rounds, 32 bytes. Deliberately slow, so an install derives it once.
    static func key(password: String = Respring.password, saltHex: String = Respring.saltHex) throws -> Data {
        guard let salt = salt(saltHex) else { throw Failure.salt }
        var derived = Data(count: 32)
        let derivedLength = derived.count
        let status = derived.withUnsafeMutableBytes { output in
            salt.withUnsafeBytes { saltBytes in
                password.withCString { characters in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), characters, strlen(characters),
                                         saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                         CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 200_000,
                                         output.bindMemory(to: UInt8.self).baseAddress, derivedLength)
                }
            }
        }
        guard status == kCCSuccess else { throw Failure.key(status) }
        return derived
    }

    /// The 16 raw bytes of a hex salt.
    static func salt(_ hex: String) -> Data? {
        let text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count == 32 else { return nil }
        var bytes = Data(capacity: 16)
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            guard let byte = UInt8(text[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return bytes
    }

    /// The plaintext of one downloaded `.enc`. Streaming, so a large pack never doubles its size in memory.
    static func decrypt(_ blob: Data, key: Data) throws -> Data {
        let ivLength = kCCBlockSizeAES128
        guard blob.count > ivLength else { throw Failure.empty }
        let bodyLength = blob.count - ivLength
        guard bodyLength % ivLength == 0 else { throw Failure.notBlockAligned(blob.count) }

        var cryptor: CCCryptorRef?
        let created = key.withUnsafeBytes { keyBytes in
            blob.withUnsafeBytes { bytes in
                CCCryptorCreate(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES),
                                CCOptions(kCCOptionPKCS7Padding), keyBytes.baseAddress, key.count,
                                bytes.baseAddress, &cryptor)
            }
        }
        guard created == kCCSuccess, let cryptor else { throw Failure.cipher(created) }
        defer { CCCryptorRelease(cryptor) }

        var plain = Data(count: bodyLength + ivLength)
        var moved = 0
        let updated = blob.withUnsafeBytes { bytes -> Int32 in
            plain.withUnsafeMutableBytes { output in
                // Skip the IV: the tail of the blob is the ciphertext.
                CCCryptorUpdate(cryptor, bytes.baseAddress!.advanced(by: ivLength), bodyLength,
                                output.baseAddress, output.count, &moved)
            }
        }
        guard updated == kCCSuccess else { throw Failure.cipher(updated) }

        var final = 0
        let finished = plain.withUnsafeMutableBytes { output -> Int32 in
            guard let base = output.baseAddress else { return Int32(kCCParamError) }
            return CCCryptorFinal(cryptor, base.advanced(by: moved), output.count - moved, &final)
        }
        guard finished == kCCSuccess else { throw Failure.cipher(finished) }
        plain.count = moved + final
        return plain
    }
}

/// One prepared file: where it goes, and where its encrypted copy comes from.
struct AssetFile: Sendable, Equatable {
    let url: URL
    /// The path under the game's resources folder, without `.enc`.
    let path: String
}

/// Downloads 26.3's prepared tree and decrypts it into the game's resources folder, in two phases:
/// every `.enc` lands in a staging folder first, then each one is decrypted to a temporary name and
/// renamed into place. An interrupted run leaves no half-written file, and the files that did arrive
/// are skipped next time. The key is derived once for the whole run.
struct AssetInstaller: Sendable {
    /// How many files are in flight at once. The tree is ~28,000 mostly tiny files, so this is
    /// network-latency bound rather than bandwidth bound.
    let concurrency: Int
    let attempts: Int
    let destination: URL
    let staging: URL
    /// Foundation caps a shared session at six connections per host; this one opens as many as the
    /// installer runs at once, which is what makes the parallel downloads real.
    private let session: URLSession

    init(concurrency: Int = 24, attempts: Int = 4,
         destination: URL = GameFolder.resources, staging: URL? = nil) {
        self.concurrency = concurrency
        self.attempts = attempts
        self.destination = destination
        self.staging = staging ?? Self.defaultStaging
        let configuration = URLSessionConfiguration.default
        configuration.httpMaximumConnectionsPerHost = concurrency
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: configuration)
    }

    /// Encrypted files wait outside Documents, where the Files app would show them.
    static var defaultStaging: URL {
        URL.applicationSupportDirectory
            .appending(path: "HorizonAssetStaging", directoryHint: .isDirectory)
    }

    /// True when the game's prepared files are complete and stamped with the output version it expects.
    static func isInstalled(at resources: URL = GameFolder.resources) -> Bool {
        guard Respring.requiredTables.allSatisfy({ FileManager.default.fileExists(atPath: resources.appending(path: $0).path) }),
              let stamp = try? Data(contentsOf: resources.appending(path: "horizon-prepare.json")),
              let json = try? JSONSerialization.jsonObject(with: stamp) as? [String: Any],
              (json["output_version"] as? NSNumber)?.intValue == Respring.outputVersion
        else { return false }
        return true
    }

    /// What is installed but should not be: a folder with a manifest whose required tables or stamp
    /// are missing or older (the engine's own `horizon-prepare --check` refusal, in the launcher).
    static func installedProblem(at resources: URL = GameFolder.resources) -> String? {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: resources.appending(path: "horizon-resources.json").path) else {
            return nil
        }
        let missing = Respring.requiredTables.filter { !fileManager.fileExists(atPath: resources.appending(path: $0).path) }
        if let first = missing.first { return "The game files are incomplete: \(first) is missing." }
        guard let stamp = try? Data(contentsOf: resources.appending(path: "horizon-prepare.json")),
              let json = try? JSONSerialization.jsonObject(with: stamp) as? [String: Any],
              let version = (json["output_version"] as? NSNumber)?.intValue
        else { return "The game files are from an older Horizon: download them again." }
        guard version == Respring.outputVersion else {
            return "The game files were made by output version \(version), and Horizon needs \(Respring.outputVersion)."
        }
        return nil
    }

    /// Every file to install, from the published list: `.enc` URLs under the 26.3 base, nothing else.
    /// The relative path in each URL is the path in the game's folder, URL-decoded.
    static func files(from text: String, base: URL = Respring.base) throws -> [AssetFile] {
        let prefix = base.absoluteString
        var seen = Set<String>()
        var files: [AssetFile] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix(prefix), line.hasSuffix(".enc") else { continue }
            let encoded = String(line.dropFirst(prefix.count).dropLast(4))
            let path = encoded.removingPercentEncoding ?? encoded
            guard !path.isEmpty, !path.hasPrefix("/"), !path.contains(".."), !path.contains("\u{0}"),
                  seen.insert(path).inserted, let url = URL(string: line) else { continue }
            files.append(AssetFile(url: url, path: path))
        }
        return files
    }

    func install() -> AsyncThrowingStream<InstallEvent, Error> {
        AsyncThrowingStream { continuation in
            let work = Task.detached(priority: .utility) {
                do {
                    try await run(continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in work.cancel() }
        }
    }

    /// Remove the staged ciphertext. The decrypted tree stays: this is not an uninstall.
    private func discardStaging() {
        try? FileManager.default.removeItem(at: staging)
    }

    func remove() throws {
        discardStaging()
        try? FileManager.default.removeItem(at: destination)
    }

    private func run(_ continuation: AsyncThrowingStream<InstallEvent, Error>.Continuation) async throws {
        try Task.checkCancellation()
        // One derivation for the whole run: PBKDF2 at 200,000 rounds is deliberately slow.
        let saltHex = try await saltHex()
        let key = try AssetDecryption.key(password: Respring.password, saltHex: saltHex)
        let listing = try await download(Respring.list, label: "the file list")
        guard let text = String(data: listing, encoding: .utf8) else {
            throw LauncherError(message: "The download list wasn't text. Try again later.")
        }
        let files = try Self.files(from: text)
        guard !files.isEmpty else {
            throw LauncherError(message: "The download list named no files. Try again later.")
        }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)

        // Download: skip a file whose finished copy is already in place, so a stopped run resumes.
        let wanted = files.filter { !fileManager.fileExists(atPath: destination.appending(path: $0.path).path) }
        var staged: [AssetFile] = []
        // Files a stopped run already finished count as downloaded, so a resume starts where it stopped.
        let missing = Set(wanted.lazy.map(\.path))
        var done: Int64 = files.lazy.filter { !missing.contains($0.path) }.reduce(0) { sum, file in
            let size = (try? destination.appending(path: file.path).resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            return sum + Int64(size ?? 0)
        }
        // A fixed total: recomputing it from the running average made both numbers jump around.
        var total = max(Respring.estimatedBytes, done)
        continuation.yield(.progress(done: done, total: total))
        for batch in stride(from: 0, to: wanted.count, by: concurrency).map({ Array(wanted[$0..<min($0 + concurrency, wanted.count)]) }) {
            try Task.checkCancellation()
            try await withThrowingTaskGroup(of: (AssetFile, Int64).self) { group in
                for file in batch { group.addTask { (file, try await self.stage(file)) } }
                for try await (file, bytes) in group {
                    try Task.checkCancellation()
                    staged.append(file)
                    done += bytes
                    total = max(total, done)
                    continuation.yield(.progress(done: done, total: total))
                }
            }
        }
        // Every file is here: the figure that arrived is the true total.
        continuation.yield(.progress(done: done, total: done))

        // Decrypt: each file is written under a temporary name in its own folder and renamed into
        // place only once it is whole, then its ciphertext is dropped.
        for (index, file) in staged.enumerated() {
            try Task.checkCancellation()
            try Self.place(file, key: key, destination: destination, staging: staging)
            continuation.yield(.decrypting(Double(index + 1) / Double(staged.count)))
        }
        discardStaging()

        continuation.yield(.verifying)
        if let problem = Self.installedProblem(at: destination) {
            throw LauncherError(message: problem)
        }
        guard Self.isInstalled(at: destination) else {
            throw LauncherError(message: "The game files didn't all arrive. Try again: the download resumes where it stopped.")
        }
    }

    /// Fetch the salt from the server, trusting the published constant if it is out of reach.
    private func saltHex() async throws -> String {
        guard let data = try? await download(Respring.salt, label: "the salt"),
              let text = String(data: data, encoding: .utf8),
              AssetDecryption.salt(text) != nil
        else { return Respring.saltHex }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Download one `.enc` into the staging folder, unless it is already there. Returns the file and
    /// its size.
    private func stage(_ file: AssetFile) async throws -> Int64 {
        // A flat name in the staging folder keeps every path's directory out of the way; the file's
        // path itself is carried in AssetFile.
        let staged = staging.appending(path: Self.stagedName(file.path))
        if let values = try? staged.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize, size > 0 {
            return Int64(size)
        }
        let data = try await download(file.url, label: file.path)
        do {
            try data.write(to: staged, options: .atomic)
        } catch {
            throw LauncherError(message: "Couldn't save \(file.path): \(error.localizedDescription)")
        }
        return Int64(data.count)
    }

    /// The staging folder holds one flat file per prepared file; the path is hashed so a deep tree
    /// never needs deep folders, and two paths cannot collide by accident of a separator choice.
    static func stagedName(_ path: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in path.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return String(format: "%016llx.enc", hash)
    }

    private static func place(_ file: AssetFile, key: Data, destination: URL, staging: URL) throws {
        let fileManager = FileManager.default
        let final = destination.appending(path: file.path)
        if fileManager.fileExists(atPath: final.path) { return }
        let staged = staging.appending(path: stagedName(file.path))
        do {
            let blob = try Data(contentsOf: staged)
            let plain = try AssetDecryption.decrypt(blob, key: key)
            let folder = final.deletingLastPathComponent()
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let temporary = folder.appending(path: ".\(final.lastPathComponent).\(UUID().uuidString).part")
            defer { try? fileManager.removeItem(at: temporary) }
            try plain.write(to: temporary, options: .atomic)
            try? fileManager.removeItem(at: final)
            try fileManager.moveItem(at: temporary, to: final)
            try? fileManager.removeItem(at: staged)
        } catch {
            throw LauncherError(message: "Couldn't install \(file.path): \(error.localizedDescription)")
        }
    }

    /// GET with a few retries and a widening pause. Fails with the URL and the reason, never silently.
    private func download(_ url: URL, label: String) async throws -> Data {
        var last = "no answer"
        for attempt in 0 ..< attempts {
            try Task.checkCancellation()
            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 60
                request.setValue("horizon-launcher-ios", forHTTPHeaderField: "User-Agent")
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    last = "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"
                    throw LauncherError(message: last)
                }
                guard !data.isEmpty else { throw LauncherError(message: "the file was empty") }
                return data
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()
            } catch {
                last = (error as NSError).localizedDescription
            }
            if attempt + 1 < attempts {
                try? await Task.sleep(nanoseconds: UInt64(500_000_000) << UInt64(attempt))
            }
        }
        throw LauncherError(message: "Couldn't download \(label): \(last).")
    }
}
