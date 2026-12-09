import Foundation

/// Ely.by sign-in through its Yggdrasil-compatible auth server
/// (https://docs.ely.by/en/minecraft-auth.html). The game joins servers through
/// Ely.by's session server for these accounts (horizon-client-render `auth.rs`).
/// Passwords and tokens are never logged or put in error messages.
struct ElyByAuth: Sendable {
    private static let base = URL(string: "https://authserver.ely.by/auth/")!

    struct Session: Sendable {
        let accessToken: String
        let clientToken: String
        let profileID: String
        let name: String
    }

    /// Thrown when the account has two-factor authentication on and no code was sent.
    struct NeedsTwoFactor: Error {}

    /// `password` is the account password; Ely.by takes a 2FA code as `password:code`.
    func authenticate(username: String, password: String, totp: String?, clientToken: String) async throws -> Session {
        let secret = totp.map { "\(password):\($0)" } ?? password
        let (data, status) = try await post("authenticate", [
            "username": username, "password": secret, "clientToken": clientToken, "requestUser": true,
        ])
        if status == 200 { return try session(data, clientToken: clientToken) }
        let message = Self.errorMessage(data)
        if message?.localizedCaseInsensitiveContains("two factor") == true {
            if totp == nil { throw NeedsTwoFactor() }
            throw AuthError("That two-factor code didn't work. Try a new one.")
        }
        if status == 401 || status == 403 { throw AuthError("Wrong Ely.by username or password.") }
        if status == 429 { throw AuthError("Too many sign-in attempts. Wait a minute and try again.") }
        throw AuthError("Ely.by sign-in is unavailable (\(status)). Try again.")
    }

    /// Whether the token still works for joining servers.
    func validate(_ accessToken: String) async throws -> Bool {
        let (_, status) = try await post("validate", ["accessToken": accessToken])
        if status == 200 || status == 204 { return true }
        if (400..<500).contains(status) { return false }
        throw AuthError("Ely.by is unavailable (\(status)). Try again.")
    }

    /// A new access token for the same profile; the old one stops working.
    func refresh(accessToken: String, clientToken: String) async throws -> Session {
        let (data, status) = try await post("refresh", [
            "accessToken": accessToken, "clientToken": clientToken, "requestUser": true,
        ])
        if status == 200 { return try session(data, clientToken: clientToken) }
        if (400..<500).contains(status) && status != 429 {
            throw AuthError("Your Ely.by sign-in expired. Sign in again.", signInAgain: true)
        }
        throw AuthError("Couldn't renew your Ely.by sign-in (\(status)). Try again.")
    }

    static func skinURL(_ name: String) -> URL? {
        URL(string: "https://skinsystem.ely.by/skins/")?.appending(path: name + ".png")
    }

    // MARK: Wire

    private struct Response: Decodable {
        let accessToken: String
        let selectedProfile: Profile?
        struct Profile: Decodable { let id: String; let name: String }
    }

    private func session(_ data: Data, clientToken: String) throws -> Session {
        guard let r = try? JSONDecoder().decode(Response.self, from: data), !r.accessToken.isEmpty else {
            throw AuthError("Ely.by returned an incomplete answer. Try again.")
        }
        guard let profile = r.selectedProfile else {
            throw AuthError("This Ely.by account has no Minecraft profile.")
        }
        let id = profile.id.replacingOccurrences(of: "-", with: "").lowercased()
        guard id.count == 32, id.allSatisfy(\.isHexDigit), PlayerName.isValid(profile.name) else {
            throw AuthError("Ely.by returned an invalid profile.")
        }
        return Session(accessToken: r.accessToken, clientToken: clientToken, profileID: id, name: profile.name)
    }

    private static func errorMessage(_ data: Data) -> String? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["errorMessage"] as? String
    }

    private func post(_ path: String, _ body: [String: Any]) async throws -> (Data, Int) {
        var request = URLRequest(url: Self.base.appending(path: path))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw AuthError("No answer from Ely.by.") }
            return (data, http.statusCode)
        } catch let error as URLError where error.code != .cancelled {
            throw AuthError("You're offline, or Ely.by can't be reached.")
        }
    }
}
