import Foundation

/// Microsoft → Xbox Live → Minecraft sign-in, the same requests as the game's
/// `horizon-client/src/msa.rs` (horizon-ios docs/microsoft-account.md).
/// Tokens are never logged or put in error messages.
struct MicrosoftAuth: Sendable {
    /// Horizon iOS's own Azure app (the one msa.rs uses). Never another launcher's.
    static let clientID = "c36a9fb6-4f2a-41ff-90bd-ae7cc92031eb"
    private static let scope = "XboxLive.signin offline_access"
    private static let deviceCodeURL = URL(string: "https://login.microsoftonline.com/consumers/oauth2/v2.0/devicecode")!
    private static let tokenURL = URL(string: "https://login.microsoftonline.com/consumers/oauth2/v2.0/token")!

    struct DeviceCode: Decodable, Equatable, Sendable {
        let userCode: String
        let deviceCode: String
        let verificationUri: URL
        let expiresIn: Int
        let interval: Int
    }

    struct MicrosoftTokens: Sendable {
        let refreshToken: String
        let accessToken: String
    }

    struct MinecraftSession: Sendable {
        let accessToken: String
        let expires: Date
    }

    struct Profile: Decodable, Sendable {
        let id: String
        let name: String
        let skins: [Skin]?
        struct Skin: Decodable, Sendable { let url: URL; let state: String; let variant: String? }
        var activeSkin: URL? { skins?.first { $0.state == "ACTIVE" }?.url }
    }

    // MARK: Microsoft (OAuth device code)

    func startDeviceCode() async throws -> DeviceCode {
        try await postForm(Self.deviceCodeURL, ["client_id": Self.clientID, "scope": Self.scope])
    }

    /// Polls until the player finishes on microsoft.com/link, or the code expires.
    func waitForTokens(_ code: DeviceCode) async throws -> MicrosoftTokens {
        var interval = max(code.interval, 1)
        let deadline = Date().addingTimeInterval(TimeInterval(code.expiresIn))
        while Date() < deadline {
            try await Task.sleep(for: .seconds(interval))
            let (data, _) = try await sendForm(Self.tokenURL, [
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
                "client_id": Self.clientID,
                "device_code": code.deviceCode,
            ])
            if let tokens = try? decode(TokenResponse.self, data) {
                return MicrosoftTokens(refreshToken: tokens.refreshToken, accessToken: tokens.accessToken)
            }
            switch (try? decode(OAuthError.self, data))?.error {
            case "authorization_pending": continue
            case "slow_down": interval += 5
            case "authorization_declined": throw AuthError("You declined the sign-in.")
            case "expired_token": throw AuthError("The code expired. Start again.")
            case "bad_verification_code": throw AuthError("Microsoft didn't accept the code. Start again.")
            default: throw AuthError("Microsoft sign-in failed. Try again.")
            }
        }
        throw AuthError("The code expired. Start again.")
    }

    func refresh(_ refreshToken: String) async throws -> MicrosoftTokens {
        let (data, _) = try await sendForm(Self.tokenURL, [
            "grant_type": "refresh_token",
            "client_id": Self.clientID,
            "refresh_token": refreshToken,
            "scope": Self.scope,
        ])
        if let t = try? decode(TokenResponse.self, data) {
            return MicrosoftTokens(refreshToken: t.refreshToken, accessToken: t.accessToken)
        }
        if (try? decode(OAuthError.self, data))?.error == "invalid_grant" {
            throw AuthError("Your Microsoft sign-in expired. Sign in again.", signInAgain: true)
        }
        throw AuthError("Couldn't refresh your Microsoft sign-in. Try again.")
    }

    // MARK: Xbox Live → Minecraft

    /// Steps 3–5 of the doc: XBL, XSTS, then the Minecraft token.
    func minecraftSession(from msAccessToken: String) async throws -> MinecraftSession {
        let xbl: XboxResponse = try await postJSON(URL(string: "https://user.auth.xboxlive.com/user/authenticate")!, [
            "Properties": ["AuthMethod": "RPS", "SiteName": "user.auth.xboxlive.com", "RpsTicket": "d=\(msAccessToken)"],
            "RelyingParty": "http://auth.xboxlive.com",
            "TokenType": "JWT",
        ])
        guard let uhs = xbl.displayClaims.xui.first?.uhs else { throw AuthError("Xbox Live sign-in failed.") }

        let (xstsData, xstsResponse) = try await sendJSON(URL(string: "https://xsts.auth.xboxlive.com/xsts/authorize")!, [
            "Properties": ["SandboxId": "RETAIL", "UserTokens": [xbl.token]],
            "RelyingParty": "rp://api.minecraftservices.com/",
            "TokenType": "JWT",
        ])
        guard xstsResponse.statusCode == 200, let xsts = try? decode(XboxResponse.self, xstsData) else {
            let code = (try? decode(XboxError.self, xstsData))?.XErr
            throw AuthError(Self.xboxMessage(code))
        }

        let (mcData, mcResponse) = try await sendJSON(
            URL(string: "https://api.minecraftservices.com/authentication/login_with_xbox")!,
            ["identityToken": "XBL3.0 x=\(uhs);\(xsts.token)"])
        if mcResponse.statusCode == 403 { throw AuthError("This app is not approved by Mojang yet.") }
        guard mcResponse.statusCode == 200, let mc = try? decode(MinecraftLogin.self, mcData) else {
            throw AuthError("Minecraft sign-in failed (\(mcResponse.statusCode)). Try again.")
        }
        return MinecraftSession(accessToken: mc.accessToken, expires: Date().addingTimeInterval(TimeInterval(mc.expiresIn)))
    }

    func ownsMinecraft(_ token: String) async throws -> Bool {
        let (data, response) = try await get(URL(string: "https://api.minecraftservices.com/entitlements/mcstore")!, token)
        guard response.statusCode == 200 else { throw AuthError("Couldn't check game ownership (\(response.statusCode)).") }
        let names = (try decode(Entitlements.self, data)).items.map(\.name)
        return names.contains("game_minecraft") || names.contains("product_minecraft")
    }

    func profile(_ token: String) async throws -> Profile {
        let (data, response) = try await get(URL(string: "https://api.minecraftservices.com/minecraft/profile")!, token)
        if response.statusCode == 404 { throw AuthError("Create your Minecraft profile on minecraft.net first.") }
        guard response.statusCode == 200 else { throw AuthError("Couldn't load your Minecraft profile (\(response.statusCode)).") }
        return try decode(Profile.self, data)
    }

    private static func xboxMessage(_ code: Int?) -> String {
        switch code {
        case 2148916233: "This Microsoft account has no Xbox profile yet. Sign in once at xbox.com, then try again."
        case 2148916235: "Xbox Live isn't available in your country."
        case 2148916236, 2148916237: "This account needs adult verification on xbox.com."
        case 2148916238: "Child accounts must be added to a Microsoft family first."
        default: "Xbox Live sign-in failed."
        }
    }

    // MARK: Wire types

    private struct TokenResponse: Decodable { let accessToken: String; let refreshToken: String }
    private struct OAuthError: Decodable { let error: String }
    private struct XboxResponse: Decodable {
        let token: String
        let displayClaims: Claims
        struct Claims: Decodable { let xui: [XUI] }
        struct XUI: Decodable { let uhs: String }
        enum CodingKeys: String, CodingKey { case token = "Token", displayClaims = "DisplayClaims" }
    }
    private struct XboxError: Decodable { let XErr: Int? }
    private struct MinecraftLogin: Decodable { let accessToken: String; let expiresIn: Int }
    private struct Entitlements: Decodable { let items: [Item]; struct Item: Decodable { let name: String } }

    // MARK: HTTP

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return try d.decode(T.self, from: data)
    }

    private func postForm<T: Decodable>(_ url: URL, _ fields: [String: String]) async throws -> T {
        let (data, response) = try await sendForm(url, fields)
        guard response.statusCode == 200 else { throw AuthError("Microsoft sign-in is unavailable (\(response.statusCode)).") }
        return try decode(T.self, data)
    }

    private func sendForm(_ url: URL, _ fields: [String: String]) async throws -> (Data, HTTPURLResponse) {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+:/ ")
        let body = fields.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)
        return try await send(request)
    }

    private func postJSON<T: Decodable>(_ url: URL, _ body: [String: Any]) async throws -> T {
        let (data, response) = try await sendJSON(url, body)
        guard response.statusCode == 200 else { throw AuthError("Xbox Live sign-in failed (\(response.statusCode)).") }
        return try decode(T.self, data)
    }

    private func sendJSON(_ url: URL, _ body: [String: Any]) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(request)
    }

    private func get(_ url: URL, _ token: String) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await send(request)
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw AuthError("No answer from the server.") }
            return (data, http)
        } catch let error as URLError where error.code != .cancelled {
            throw AuthError("You're offline, or the server can't be reached.")
        }
    }
}

struct AuthError: LocalizedError {
    let message: String
    var signInAgain = false
    init(_ message: String, signInAgain: Bool = false) { self.message = message; self.signInAgain = signInAgain }
    var errorDescription: String? { message }
}
