import SwiftUI
import UIKit

/// The face of a Minecraft skin (8×8 at 8,8) with the hat layer (40,8) on top, pixel-sharp.
struct PlayerHead: View {
    let url: URL?
    var size: CGFloat = 32
    @State private var face: UIImage?

    var body: some View {
        Group {
            if let face {
                Image(uiImage: face).resizable().interpolation(.none)
            } else {
                Image(systemName: "person.crop.square.fill").resizable().foregroundStyle(.tertiary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18))
        .task(id: url) { face = await Self.load(url) }
        .accessibilityHidden(true)
    }

    private static func load(_ url: URL?) async -> UIImage? {
        guard let url, let (data, _) = try? await URLSession.shared.data(from: url),
              let skin = UIImage(data: data)?.cgImage,
              let base = skin.cropping(to: CGRect(x: 8, y: 8, width: 8, height: 8)) else { return nil }
        let hat = skin.cropping(to: CGRect(x: 40, y: 8, width: 8, height: 8))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format).image { ctx in
            ctx.cgContext.interpolationQuality = .none
            // CGContext draws upside down relative to UIKit; flip once.
            ctx.cgContext.translateBy(x: 0, y: 8)
            ctx.cgContext.scaleBy(x: 1, y: -1)
            ctx.cgContext.draw(base, in: CGRect(x: 0, y: 0, width: 8, height: 8))
            if let hat { ctx.cgContext.draw(hat, in: CGRect(x: 0, y: 0, width: 8, height: 8)) }
        }
    }
}

struct AccountsView: View {
    @EnvironmentObject private var accounts: AccountStore
    @State private var showSignIn = false
    @State private var showElySignIn = false
    @State private var pendingSignOut: Account?

    var body: some View {
        List {
            if !accounts.accounts.isEmpty {
                Section {
                    ForEach(accounts.accounts) { account in
                        Button { accounts.selectedID = account.id } label: {
                            HStack(spacing: 12) {
                                PlayerHead(url: account.skinURL, size: 36)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(account.name).foregroundStyle(.primary)
                                    Text(account.kind == .elyby ? "Ely.by" : "Microsoft")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if accounts.selected?.id == account.id {
                                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(.tint)
                                }
                            }
                        }
                        .swipeActions {
                            Button("Sign Out", role: .destructive) { pendingSignOut = account }
                        }
                    }
                } footer: {
                    Text("The selected account is used to play online.")
                }
            }

            Section {
                Button("Add Microsoft Account", systemImage: "plus") {
                    accounts.startSignIn()
                    showSignIn = true
                }
                Button("Add Ely.by Account", systemImage: "plus") { showElySignIn = true }
            } footer: {
                if accounts.accounts.isEmpty {
                    Text("Sign in with the Microsoft account that owns Minecraft Java Edition to join online servers. Ely.by accounts join servers that use Ely.by. Single player and LAN work without an account.")
                }
            }
        }
        .navigationTitle("Accounts")
        .sheet(isPresented: $showSignIn, onDismiss: { if accounts.signIn != .idle { accounts.cancelSignIn() } }) {
            SignInSheet { showSignIn = false }
        }
        .sheet(isPresented: $showElySignIn, onDismiss: { accounts.cancelElySignIn() }) {
            ElySignInSheet { showElySignIn = false }
        }
        .confirmationDialog("Sign out of \(pendingSignOut?.name ?? "")?",
                            isPresented: Binding(get: { pendingSignOut != nil }, set: { if !$0 { pendingSignOut = nil } }),
                            titleVisibility: .visible, presenting: pendingSignOut) { account in
            Button("Sign Out", role: .destructive) { accounts.signOut(account) }
        } message: { _ in
            Text("Its sign-in is removed from this iPhone. Your worlds stay.")
        }
    }
}

/// Device-code sign-in: show the code, copy it and open microsoft.com/link, then wait.
private struct SignInSheet: View {
    @EnvironmentObject private var accounts: AccountStore
    @Environment(\.openURL) private var openURL
    let close: () -> Void
    @State private var copied = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                switch accounts.signIn {
                case .idle:
                    done
                case .requestingCode:
                    ProgressView("Asking Microsoft for a code").frame(maxHeight: .infinity)
                case .code(let code):
                    codeStep(code)
                case .finishing(let step):
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large)
                        Text(step).font(.headline)
                    }
                    .frame(maxHeight: .infinity)
                case .failed(let message):
                    ContentUnavailable("Sign-in didn't finish", symbol: "exclamationmark.triangle",
                                       message: message, actionTitle: "Try Again") {
                        accounts.startSignIn()
                    }
                }
            }
            .padding(24)
            .navigationTitle("Microsoft Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { accounts.cancelSignIn(); close() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func codeStep(_ code: MicrosoftAuth.DeviceCode) -> some View {
        VStack(spacing: 20) {
            Text("Enter this code at \(code.verificationUri.host() ?? "microsoft.com/link")")
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text(code.userCode)
                .font(.system(size: 40, weight: .bold, design: .monospaced))
                .tracking(4)
                .textSelection(.enabled)
                .accessibilityLabel("Code \(code.userCode.map(String.init).joined(separator: " "))")
            Button {
                UIPasteboard.general.string = code.userCode
                copied = true
                openURL(code.verificationUri)
            } label: {
                Label(copied ? "Code Copied, Open Again" : "Copy Code and Open Microsoft",
                      systemImage: copied ? "checkmark" : "arrow.up.right")
                    .frame(maxWidth: .infinity)
            }
            .launcherPrimaryButton()
            .controlSize(.large)
            HStack(spacing: 8) {
                ProgressView()
                Text("Waiting for you to sign in").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var done: some View {
        VStack(spacing: 16) {
            if let account = accounts.selected {
                PlayerHead(url: account.skinURL, size: 72)
                Text("Signed in as \(account.name)").font(.title3.bold())
            }
            Button("Done", action: close).launcherPrimaryButton().controlSize(.large)
        }
        .frame(maxHeight: .infinity)
    }
}

/// Ely.by sign-in: username or email and password, then a two-factor code if the account has one.
private struct ElySignInSheet: View {
    @EnvironmentObject private var accounts: AccountStore
    let close: () -> Void
    @State private var username = ""
    @State private var password = ""
    @State private var code = ""

    private var working: Bool { accounts.elySignIn == .working }
    private var needsCode: Bool { accounts.elySignIn == .needsTwoFactor || !code.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Username or email", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                    if needsCode {
                        TextField("Two-factor code", text: $code)
                            .textContentType(.oneTimeCode)
                            .keyboardType(.numberPad)
                    }
                } footer: {
                    switch accounts.elySignIn {
                    case .failed(let message):
                        Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    case .needsTwoFactor:
                        Text("This account has two-factor authentication. Enter the code from your authenticator app.")
                    default:
                        Text("For servers that check accounts with Ely.by. Your password is sent only to ely.by and is not saved.")
                    }
                }
                Section {
                    Button {
                        accounts.signInWithEly(username: username, password: password,
                                               totp: needsCode ? code : nil)
                    } label: {
                        HStack {
                            Text("Sign In")
                            if working { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(working || username.isEmpty || password.isEmpty
                              || (accounts.elySignIn == .needsTwoFactor && code.isEmpty))
                }
            }
            .disabled(working)
            .navigationTitle("Ely.by Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { accounts.cancelElySignIn(); close() }
                }
            }
            .onChange(of: accounts.accounts) { _ in
                // A finished sign-in adds the account and returns to idle.
                if accounts.elySignIn == .idle, accounts.selected?.kind == .elyby { close() }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
