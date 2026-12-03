import SwiftUI

struct PlayView: View {
    @EnvironmentObject private var store: LauncherStore
    @EnvironmentObject private var accounts: AccountStore
    @State private var showAccounts = false

    var body: some View {
        NavigationStack {
            Group {
                switch store.loadState {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let message):
                    ContentUnavailable("Couldn't reach Horizon", symbol: "wifi.exclamationmark",
                                       message: message, actionTitle: "Try Again") {
                        Task { await store.load() }
                    }
                case .loaded:
                    if let game = store.game { PlayContent(game: game) }
                }
            }
            .fullScreenCover(isPresented: .constant(store.isLaunching)) { LaunchingView() }
            // In the navigation bar, so it always sits below the status bar and Dynamic Island.
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { accountButton }
            }
            .sheet(isPresented: $showAccounts) {
                NavigationStack {
                    AccountsView().toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showAccounts = false } }
                    }
                }
            }
        }
    }

    /// Signed-in player (head + name), or Sign In. Opens Accounts.
    private var accountButton: some View {
        Button { showAccounts = true } label: {
            HStack(spacing: 8) {
                if let account = accounts.selected {
                    PlayerHead(url: account.skinURL, size: 22)
                    Text(account.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                } else {
                    Image(systemName: "person.crop.circle")
                    Text("Sign In").font(.subheadline.weight(.semibold))
                }
            }
            .padding(.horizontal, 4)
        }
        .accessibilityLabel(accounts.selected.map { "Account \($0.name)" } ?? "Sign in")
    }
}

private struct PlayContent: View {
    @EnvironmentObject private var store: LauncherStore
    @EnvironmentObject private var addons: AddonStore
    let game: GameVersion

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Hero(game: game)
                    .frame(height: 520)
                details.padding(.horizontal, 20)
            }
            .padding(.bottom, 32)
        }
        .ignoresSafeArea(edges: .top)
        .background(Color(.systemGroupedBackground))
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("This iPhone").font(.title3.bold())
            VStack(spacing: 0) {
                InfoRow("Minecraft", game.id)
                Divider().padding(.leading, 16)
                InfoRow("Game files", game.installed ? game.downloadSize.byteString : "Not downloaded")
                Divider().padding(.leading, 16)
                InfoRow("Add-ons", addons.installed.isEmpty ? "None" : "\(addons.installed.count) installed")
            }
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Theme.border))
        }
    }
}

private struct InfoRow: View {
    let label: String, value: String
    init(_ label: String, _ value: String) { self.label = label; self.value = value }
    var body: some View {
        LabeledContent(label, value: value)
            .monospacedDigit()
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
    }
}

// MARK: - Hero

private struct Hero: View {
    @EnvironmentObject private var store: LauncherStore
    @State private var confirmRemove = false
    let game: GameVersion

    private var status: String {
        switch store.install {
        case let .downloading(done, total): "\(done.byteString) of \(total.byteString)"
        case .decrypting: "Decrypting files…"
        case .verifying: "Checking files…"
        case .failed(let message): message
        case nil: game.installed ? "Ready to play" : "\(game.downloadSize.byteString) download"
        }
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            BlurredHero()
            // Dissolve the last stretch of the picture into the page so there's no seam.
            LinearGradient(stops: [.init(color: .clear, location: 0.72),
                                   .init(color: Color(.systemGroupedBackground), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 12) {
                Text("Minecraft \(game.id)")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .launcherGlassInteractive()
                Text("Horizon")
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .tracking(-1.2)
                Text(status)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.white.opacity(0.88))
                    .monospacedDigit()
                actions
                    .padding(.top, 8)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
            .padding(20)
            .padding(.bottom, 8)
        }
        .clipped()
        .animation(.easeInOut(duration: 0.35), value: store.install)
        .animation(.easeInOut(duration: 0.35), value: game.installed)
        .confirmationDialog("Remove the game files?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove \(game.downloadSize.byteString)", role: .destructive) { Task { await store.removeGame() } }
        } message: {
            Text("Your worlds and add-ons are kept. You can download the game again later.")
        }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            switch store.install {
            case .downloading, .decrypting, .verifying:
                HStack(spacing: 12) {
                    ProgressView(value: store.install?.fraction ?? 0).tint(.white)
                    Text(store.install?.fraction ?? 0, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                }
                .font(.headline)
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(Color.ember.opacity(0.62), in: Capsule())
                .accessibilityElement(children: .combine)

                Button(action: { store.cancelInstall() }) {
                    Image(systemName: "xmark").font(.headline)
                        .frame(width: 56, height: 56)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .launcherGlassInteractive()
                .frame(width: 56, height: 56)
                .disabled(store.install?.canCancel == false)
                .accessibilityLabel("Cancel download")

            case .failed:
                primary("Try Again", symbol: "arrow.clockwise") { store.installGame() }

            case nil:
                if game.installed {
                    primary("Play", symbol: "play.fill") {
                        Haptics.launch()
                        Task { await store.launch() }
                    }
                    Menu {
                        Button(role: .destructive) { confirmRemove = true } label: {
                            Label("Remove Game Files", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis").font(.headline)
                            .frame(width: 56, height: 56)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .launcherGlassInteractive()
                    .frame(width: 56, height: 56)
                    .accessibilityLabel("More")
                } else {
                    primary("Download", symbol: "arrow.down") { store.installGame() }
                }
            }
        }
    }

    private func primary(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.title3.bold())
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 56, maxHeight: 56)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // Same 56 pt height and glass as the round button beside it.
        .launcherGlassTint(.ember)
    }
}

// MARK: - Launching

private struct LaunchingView: View {
    var body: some View {
        ZStack {
            BlurredHero(blurStart: 0).ignoresSafeArea()
            VStack(spacing: 16) {
                ProgressView().controlSize(.large)
                Text("Starting Horizon").font(.title3.bold())
            }
            .padding(32)
            .launcherGlass(cornerRadius: 32)
        }
    }
}
