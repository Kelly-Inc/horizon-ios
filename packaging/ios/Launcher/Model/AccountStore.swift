import Foundation
import Combine
import Security

/// Public account data: kept in Application Support (not Documents, which the
/// Files app shows). Tokens live only in the Keychain.
enum AccountProvider: String, Codable, Sendable {
    case microsoft, elyby
}

struct Account: Codable, Identifiable, Hashable, Sendable {
    /// The Minecraft UUID; Ely.by accounts are prefixed `elyby:`, since Ely.by
    /// profiles can share a UUID with the Microsoft account of the same player.
    let id: String
    var name: String
    var skinURL: URL?
    /// Missing in accounts saved before Ely.by support: those are Microsoft.
    var provider: AccountProvider?

    var kind: AccountProvider { provider ?? .microsoft }
    /// The UUID the game plays as.
    var uuid: String { id.hasPrefix("elyby:") ? String(id.dropFirst(6)) : id }
    /// The session file's `user_type` (horizon-client-render `auth.rs`).
    var userType: String { kind == .elyby ? "elyby" : "msa" }
}

/// What the Keychain holds per account.
private struct AccountTokens: Codable {
    var refreshToken: String
    var minecraftToken: String
    var expires: Date
}

/// What the Keychain holds per Ely.by account.
private struct ElyTokens: Codable {
    var accessToken: String
    var clientToken: String
}

enum SignInState: Equatable {
    case idle
    case requestingCode
    case code(MicrosoftAuth.DeviceCode)
    case finishing(String)
    case failed(String)
}

enum ElySignInState: Equatable {
    case idle
    case working
    case needsTwoFactor
    case failed(String)
}

@MainActor
final class AccountStore: ObservableObject {
    private let auth = MicrosoftAuth()
    private let ely = ElyByAuth()
    @Published private(set) var elySignIn: ElySignInState = .idle
    private var elyTask: Task<Void, Never>?
    @Published private(set) var accounts: [Account] = []
    @Published private(set) var signIn: SignInState = .idle
    private var signInTask: Task<Void, Never>?

    @Published var selectedID: String? {
        didSet { UserDefaults.standard.set(selectedID, forKey: "selectedAccount") }
    }

    var selected: Account? { accounts.first { $0.id == selectedID } ?? accounts.first }

    init() {
        accounts = Self.loadAccounts()
        selectedID = UserDefaults.standard.string(forKey: "selectedAccount")
    }

    // MARK: Sign in

    func startSignIn() {
        signInTask?.cancel()
        signIn = .requestingCode
        signInTask = Task {
            do {
                let code = try await auth.startDeviceCode()
                signIn = .code(code)
                let ms = try await auth.waitForTokens(code)
                signIn = .finishing("Signing in to Xbox Live")
                let mc = try await auth.minecraftSession(from: ms.accessToken)
                signIn = .finishing("Checking you own Minecraft")
                guard try await auth.ownsMinecraft(mc.accessToken) else {
                    throw AuthError("This account doesn't own Minecraft Java Edition.")
                }
                signIn = .finishing("Loading your profile")
                let profile = try await auth.profile(mc.accessToken)

                try Keychain.save(AccountTokens(refreshToken: ms.refreshToken, minecraftToken: mc.accessToken,
                                                 expires: mc.expires), for: profile.id)
                let account = Account(id: profile.id, name: profile.name, skinURL: profile.activeSkin)
                accounts.removeAll { $0.id == account.id }
                accounts.append(account)
                selectedID = account.id
                saveAccounts()
                signIn = .idle
            } catch is CancellationError {
                signIn = .idle
            } catch {
                signIn = .failed(error.localizedDescription)
            }
        }
    }

    /// Ely.by: username or email and password, then a 2FA code when the account asks for one.
    func signInWithEly(username: String, password: String, totp: String?) {
        elyTask?.cancel()
        elySignIn = .working
        elyTask = Task {
            do {
                let clientToken = UUID().uuidString.lowercased()
                let session = try await ely.authenticate(
                    username: username.trimmingCharacters(in: .whitespaces), password: password,
                    totp: totp.map { $0.filter(\.isNumber) }.flatMap { $0.isEmpty ? nil : $0 },
                    clientToken: clientToken)
                try Task.checkCancellation()
                let account = Account(id: "elyby:" + session.profileID, name: session.name,
                                      skinURL: ElyByAuth.skinURL(session.name), provider: .elyby)
                try Keychain.save(ElyTokens(accessToken: session.accessToken, clientToken: session.clientToken),
                                  for: account.id)
                accounts.removeAll { $0.id == account.id }
                accounts.append(account)
                selectedID = account.id
                saveAccounts()
                elySignIn = .idle
            } catch is CancellationError {
                elySignIn = .idle
            } catch is ElyByAuth.NeedsTwoFactor {
                elySignIn = .needsTwoFactor
            } catch {
                elySignIn = .failed(error.localizedDescription)
            }
        }
    }

    func cancelElySignIn() {
        elyTask?.cancel()
        elyTask = nil
        elySignIn = .idle
    }

    func cancelSignIn() {
        signInTask?.cancel()
        signInTask = nil
        signIn = .idle
    }

    func signOut(_ account: Account) {
        Keychain.delete(account.id)
        accounts.removeAll { $0.id == account.id }
        if selectedID == account.id { selectedID = accounts.first?.id }
        saveAccounts()
    }

    /// A Minecraft token with at least an hour left, refreshed if needed. For the game launch.
    func minecraftToken(for account: Account) async throws -> String {
        if account.kind == .elyby { return try await elyToken(for: account) }
        guard var secrets = Keychain.load(AccountTokens.self, for: account.id) else {
            throw AuthError("Sign in again to play online.", signInAgain: true)
        }
        if secrets.expires.timeIntervalSinceNow > 3600 { return secrets.minecraftToken }
        let ms = try await auth.refresh(secrets.refreshToken)
        let mc = try await auth.minecraftSession(from: ms.accessToken)
        secrets = AccountTokens(refreshToken: ms.refreshToken, minecraftToken: mc.accessToken, expires: mc.expires)
        try Keychain.save(secrets, for: account.id)
        return mc.accessToken
    }

    /// Ely.by tokens carry no expiry we can read reliably: ask, and renew when refused.
    private func elyToken(for account: Account) async throws -> String {
        guard let secrets = Keychain.load(ElyTokens.self, for: account.id) else {
            throw AuthError("Sign in to Ely.by again to play online.", signInAgain: true)
        }
        if try await ely.validate(secrets.accessToken) { return secrets.accessToken }
        let session = try await ely.refresh(accessToken: secrets.accessToken, clientToken: secrets.clientToken)
        guard "elyby:" + session.profileID == account.id else {
            throw AuthError("Ely.by returned a different account. Sign in again.", signInAgain: true)
        }
        try Keychain.save(ElyTokens(accessToken: session.accessToken, clientToken: session.clientToken), for: account.id)
        if let i = accounts.firstIndex(where: { $0.id == account.id }), accounts[i].name != session.name {
            accounts[i].name = session.name
            accounts[i].skinURL = ElyByAuth.skinURL(session.name)
            saveAccounts()
        }
        return session.accessToken
    }

    // MARK: Storage

    private static var fileURL: URL {
        let dir = URL.applicationSupportDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "accounts.json")
    }

    private static func loadAccounts() -> [Account] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([Account].self, from: data)) ?? []
    }

    private func saveAccounts() {
        if let data = try? JSONEncoder().encode(accounts) { try? data.write(to: Self.fileURL, options: .atomic) }
    }
}

/// One generic-password item per account, readable only on this device after first unlock.
private enum Keychain {
    static let service = "com.heyskylo.horizon.accounts"

    static func save<T: Encodable>(_ value: T, for account: String) throws {
        let data = try JSONEncoder().encode(value)
        delete(account)
        let status = SecItemAdd([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data,
        ] as CFDictionary, nil)
        guard status == errSecSuccess else { throw AuthError("Couldn't save the sign-in to the Keychain.") }
    }

    static func load<T: Decodable>(_ type: T.Type, for account: String) -> T? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ] as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func delete(_ account: String) {
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ] as CFDictionary)
    }
}
