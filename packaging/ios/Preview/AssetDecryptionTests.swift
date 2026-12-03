import XCTest
@testable import LauncherPreview

/// The 26.3 download's format, against the one file whose plaintext is known: decrypting
/// `horizon-prepare.json.enc` gives the preparer's stamp (https://assets.respring.lol/DECRYPTION-INSTRUCTIONS.txt).
final class AssetDecryptionTests: XCTestCase {
    /// https://assets.respring.lol/26.3/horizon-prepare.json.enc, 48 bytes: a 16-byte IV and one
    /// AES-256-CBC block. Kept as bytes so this test needs no network.
    private static let stamp = Data(base64Encoded: "y4oQuceCIY+MFypMxdY+KGzFqzP+8QXl7XCdvZorMWcy3IGaCkuLf2DeoAsKtCRl")!

    func testSaltIsTheSixteenBytesOfTheHex() throws {
        let salt = try XCTUnwrap(AssetDecryption.salt(Respring.saltHex))
        XCTAssertEqual(salt.count, 16)
        XCTAssertEqual(salt.first, 0x69)
        XCTAssertEqual(salt.last, 0x3B)
        XCTAssertNil(AssetDecryption.salt("not hex"))
        XCTAssertNil(AssetDecryption.salt(String(Respring.saltHex.dropLast())))
    }

    /// Deriving once is slow on purpose; every other test reuses this key.
    func testKeyIsThirtyTwoBytesAndStable() throws {
        let key = try AssetDecryption.key()
        XCTAssertEqual(key.count, 32)
        XCTAssertEqual(key, try AssetDecryption.key())
    }

    func testKnownVectorDecryptsToThePreparerStamp() throws {
        let plain = try AssetDecryption.decrypt(Self.stamp, key: AssetDecryption.key())
        XCTAssertEqual(String(decoding: plain, as: UTF8.self), "{\n  \"output_version\": 5\n}\n")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: plain) as? [String: Any])
        XCTAssertEqual((json["output_version"] as? NSNumber)?.intValue, Respring.outputVersion)
    }

    /// A cut file and an empty one are errors, not partial writes. A wrong key is too, unless its
    /// last block happens to parse as padding, in which case what came out is not the stamp.
    func testDamagedFilesAreRefused() throws {
        let key = try AssetDecryption.key()
        let plain = try AssetDecryption.decrypt(Self.stamp, key: key)
        XCTAssertThrowsError(try AssetDecryption.decrypt(Data(), key: key))
        XCTAssertThrowsError(try AssetDecryption.decrypt(Self.stamp.prefix(16), key: key))
        XCTAssertThrowsError(try AssetDecryption.decrypt(Self.stamp.dropLast(), key: key))
        if let wrong = try? AssetDecryption.decrypt(Self.stamp, key: Data(repeating: 0, count: 32)) {
            XCTAssertNotEqual(wrong, plain)
        }
    }

    func testFileListKeepsOnlyEncryptedFilesUnderTheVersion() throws {
        let text = """
        https://assets.respring.lol/26.3/.horizon-enc-salt
        https://assets.respring.lol/26.3/horizon-prepare.json.enc
        https://assets.respring.lol/26.3/assets/minecraft/lang/en_us.json.enc
        https://assets.respring.lol/26.3/assets/minecraft/sounds/with%20space.ogg.enc
        https://assets.respring.lol/26.3/../escape.json.enc
        https://assets.respring.lol/26.2/old.json.enc
        https://assets.respring.lol/26.3/plain.json

        """
        let files = try AssetInstaller.files(from: text)
        XCTAssertEqual(files.map(\.path), [
            "horizon-prepare.json",
            "assets/minecraft/lang/en_us.json",
            "assets/minecraft/sounds/with space.ogg",
        ])
        XCTAssertEqual(files.map(\.url.lastPathComponent), [
            "horizon-prepare.json.enc",
            "en_us.json.enc",
            "with%20space.ogg.enc",
        ])
    }

    /// The staging name is flat and stable, and two paths never share one.
    func testStagedNamesAreFlatAndDistinct() {
        let first = AssetInstaller.stagedName("assets/minecraft/lang/en_us.json")
        let second = AssetInstaller.stagedName("assets/minecraft/lang/de_de.json")
        XCTAssertFalse(first.contains("/"))
        XCTAssertEqual(first, AssetInstaller.stagedName("assets/minecraft/lang/en_us.json"))
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(first.hasSuffix(".enc"))
    }

    /// A folder with the manifest but without the tables the loader reads is incomplete, not installed.
    func testIncompleteResourcesAreNotInstalled() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "asset-installer-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        XCTAssertFalse(AssetInstaller.isInstalled(at: folder))
        XCTAssertNil(AssetInstaller.installedProblem(at: folder))

        try Data("{}".utf8).write(to: folder.appending(path: "horizon-resources.json"))
        XCTAssertFalse(AssetInstaller.isInstalled(at: folder))
        XCTAssertEqual(AssetInstaller.installedProblem(at: folder), "The game files are incomplete: facts.json is missing.")

        for table in Respring.requiredTables {
            try Data("{}".utf8).write(to: folder.appending(path: table))
        }
        XCTAssertEqual(AssetInstaller.installedProblem(at: folder),
                       "The game files are from an older Horizon: download them again.")

        try Data("{\"output_version\":0}".utf8).write(to: folder.appending(path: "horizon-prepare.json"))
        XCTAssertEqual(AssetInstaller.installedProblem(at: folder),
                       "The game files were made by output version 0, and Horizon needs 5.")

        try Data("{\"output_version\":5}".utf8).write(to: folder.appending(path: "horizon-prepare.json"))
        XCTAssertTrue(AssetInstaller.isInstalled(at: folder))
        XCTAssertNil(AssetInstaller.installedProblem(at: folder))
    }
}
