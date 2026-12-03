import SwiftUI

/// The tab bar's own search tab: settings, installed add-ons and Modrinth in one place.
struct SearchView: View {
    @EnvironmentObject private var addons: AddonStore
    let openSettings: () -> Void

    @State private var query = ""
    @State private var hits: [ModrinthHit] = []
    @State private var phase: SearchPhase = .idle

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }

    private var settingMatches: [SettingEntry] {
        SettingEntry.all.filter { $0.matches(trimmed) }
    }

    private var installedMatches: [InstalledAddon] {
        addons.installed.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        NavigationStack {
            List {
                if trimmed.isEmpty {
                    Section("Settings") {
                        ForEach(SettingEntry.all) { row($0) }
                    }
                } else {
                    if !settingMatches.isEmpty {
                        Section("Settings") { ForEach(settingMatches) { row($0) } }
                    }
                    if !installedMatches.isEmpty {
                        Section("Installed") {
                            ForEach(installedMatches) { a in
                                HStack(spacing: 12) {
                                    AddonIcon(url: a.iconURL.flatMap(URL.init(string:)), size: 40)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(a.title).font(.headline)
                                        Text(a.kind.title).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    Section("Modrinth") {
                        switch phase {
                        case .loading where hits.isEmpty:
                            ProgressView().frame(maxWidth: .infinity)
                        case .failed(let message):
                            Label(message, systemImage: "wifi.exclamationmark")
                                .font(.subheadline).foregroundStyle(.secondary)
                        default:
                            if hits.isEmpty && phase == .loaded {
                                Text("No add-ons for Minecraft \(ModrinthClient.gameVersion) match")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            ForEach(hits) { hit in
                                NavigationLink(value: hit) { AddonRow(hit: hit) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Search")
            .navigationDestination(for: ModrinthHit.self) { AddonDetailView(hit: $0, kind: $0.kind ?? .mod) }
        }
        .searchable(text: $query, prompt: "Settings, mods, texture packs")
        .task(id: trimmed) {
            guard !trimmed.isEmpty else { hits = []; phase = .idle; return }
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            phase = .loading
            do {
                let r = try await addons.client.searchAll(trimmed)
                guard !Task.isCancelled else { return }
                hits = r.hits
                phase = .loaded
            } catch is CancellationError {
            } catch let e as URLError where e.code == .cancelled {
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func row(_ entry: SettingEntry) -> some View {
        Button(action: openSettings) {
            HStack(spacing: 12) {
                Image(systemName: entry.symbol)
                    .frame(width: 28)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title).foregroundStyle(.primary)
                    Text(entry.section).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .accessibilityHint("Opens Settings")
    }
}

/// Searchable index of what's on the Settings tab. Keep in sync with SettingsView.
struct SettingEntry: Identifiable {
    let title: String
    let section: String
    let symbol: String
    let keywords: [String]
    var id: String { title }

    func matches(_ q: String) -> Bool {
        q.isEmpty || ([title, section] + keywords).contains { $0.localizedCaseInsensitiveContains(q) }
    }

    static let all: [SettingEntry] = [
        .init(title: "Accounts", section: "Account", symbol: "person.crop.circle", keywords: ["microsoft", "sign in", "login", "xbox", "skin", "profile"]),
        .init(title: "Release Notes", section: "About", symbol: "doc.text", keywords: ["update", "changelog", "what's new", "version"]),
        .init(title: "Resolution", section: "Graphics", symbol: "aspectratio", keywords: ["render", "scale", "quality", "battery"]),
        .init(title: "Frame Rate", section: "Graphics", symbol: "speedometer", keywords: ["fps", "120", "60", "30", "smooth"]),
        .init(title: "Toggle Sprint", section: "Controls", symbol: "figure.run", keywords: ["run", "sprint"]),
        .init(title: "Hotbar Height", section: "Controls", symbol: "rectangle.split.3x1", keywords: ["hotbar", "inventory", "hud"]),
        .init(title: "Haptics", section: "Controls", symbol: "iphone.radiowaves.left.and.right", keywords: ["vibration", "feedback"]),
        .init(title: "Game Files", section: "Storage", symbol: "internaldrive", keywords: ["space", "size", "download"]),
        .init(title: "Add-ons", section: "Storage", symbol: "puzzlepiece.extension", keywords: ["files", "mods", "packs"]),
        .init(title: "Join the Discord", section: "Community", symbol: "person.2", keywords: ["discord", "chat", "help", "server", "community"]),
        .init(title: "Follow on X", section: "Community", symbol: "at", keywords: ["twitter", "x", "skylo", "news"]),
        .init(title: "Report a Problem", section: "About", symbol: "ladybug", keywords: ["bug", "issue", "github", "help"]),
    ]
}
