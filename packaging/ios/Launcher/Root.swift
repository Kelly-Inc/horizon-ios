import SwiftUI

/// The launcher's own window: Play, Add-ons, Search and Settings over the game.
/// `horizon_launcher_present` (Present.swift) puts this in a hosting controller once the engine's
/// window is up; Play and a failed start are the two ways back to the game under it.
struct LauncherRoot: View {
    @StateObject private var store = LauncherStore()
    @StateObject private var addons = AddonStore()
    @StateObject private var updates = UpdateChecker()
    @StateObject private var accounts = AccountStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        RootView()
            .environmentObject(store)
            .environmentObject(addons)
            .environmentObject(updates)
            .environmentObject(accounts)
            .tint(.ember)
            .task { await store.load() }
            .task { handOverAccounts() }
            .onChange(of: scenePhase) { phase in
                if phase == .active { Task { await updates.check() } }
            }
    }

    /// Every Play waits for an account, and the game takes the choice from here (GameLink's
    /// `prepareSession`): a signed-in account, or explicitly offline.
    private func handOverAccounts() {
        RealLauncherService.shared.prepareSession = {
            guard let account = accounts.selected else {
                let answer = await Bridge.send("launcher-session off")
                guard answer.acknowledged, answer.error == nil else {
                    throw LauncherError(message: answer.error ?? "The game could not accept offline play. Try Play again.")
                }
                return
            }
            let token = try await accounts.minecraftToken(for: account)
            let data = try JSONSerialization.data(withJSONObject: [
                "name": account.name, "uuid": account.uuid, "access_token": token, "user_type": account.userType,
            ])
            let answer = await Bridge.send("launcher-session " + String(decoding: data, as: UTF8.self))
            guard answer.acknowledged, answer.error == nil else {
                throw LauncherError(message: answer.error ?? "The game could not accept your account. Try Play again.")
            }
        }
    }
}

enum AppTab: Hashable { case play, addons, settings, search }

struct RootView: View {
    @EnvironmentObject private var store: LauncherStore
    @State private var tab: AppTab = .play

    var body: some View {
        // The banner is a sibling layer above the TabView, not an overlay on it,
        // so its buttons and swipe get touches before the tab bar's own views.
        ZStack(alignment: .top) {
            tabs
            UpdateBannerLayer()
                .zIndex(1)
        }
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            PlayView()
                .tabItem { Label("Play", systemImage: "play.fill") }
                .tag(AppTab.play)
            AddonsView()
                .tabItem { Label("Add-ons", systemImage: "puzzlepiece.extension.fill") }
                .tag(AppTab.addons)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(AppTab.settings)
            SearchView(openSettings: { tab = .settings })
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
                .tag(AppTab.search)
        }
        // The download's own bar sits above the tab bar while it runs; iOS 26's
        // `tabViewBottomAccessory` is the same idea, and this works on every release.
        .safeAreaInset(edge: .bottom) {
            if store.install?.isActive == true {
                DownloadAccessory()
                    .padding(.bottom, 8)
                    .background(.bar)
            }
        }
        .alert("Couldn't start the game",
               isPresented: Binding(get: { store.launchError != nil }, set: { if !$0 { store.launchError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.launchError ?? "")
        }
    }
}

/// The update banner, shown on every tab while a newer build exists.
private struct UpdateBannerLayer: View {
    @EnvironmentObject private var updates: UpdateChecker
    @EnvironmentObject private var store: LauncherStore
    @State private var whatsNew: AppRelease?

    var body: some View {
        VStack {
            if let release = updates.available {
                UpdateBanner(release: release,
                             showNotes: { whatsNew = release },
                             dismiss: { withAnimation(.easeInOut(duration: 0.35)) { updates.dismiss() } })
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .sheet(item: $whatsNew) { WhatsNewSheet(release: $0) }
        .animation(.easeInOut(duration: 0.4), value: updates.available)
    }
}
