import SwiftUI

struct AddonDetailView: View {
    @EnvironmentObject private var store: AddonStore
    @Environment(\.openURL) private var openURL
    let hit: ModrinthHit
    let kind: AddonKind

    @State private var project: AddonProject?
    @State private var loadError: String?

    private var pageURL: URL { URL(string: "https://modrinth.com/\(kind.pagePath)/\(hit.slug)")! }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 16) {
                    AddonIcon(url: hit.icon, size: 72)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(hit.title).font(.title2.bold())
                        Text("by \(hit.author)").font(.subheadline).foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 24) {
                    stat(hit.downloads.compact, "Downloads")
                    if let project {
                        stat(project.followers.compact, "Followers")
                        stat(project.updated.formatted(.relative(presentation: .named)), "Updated")
                    }
                }

                action

                if let error = store.errors[hit.id] {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.red)
                }

                Text(hit.description).font(.body)

                if let project {
                    Text(Self.markdown(project.body))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } else if let loadError {
                    Text(loadError).font(.footnote).foregroundStyle(.secondary)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding(20)
        }
        .navigationTitle(hit.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: pageURL)
            }
        }
        .task {
            do { project = try await store.project(hit.id) }
            catch { loadError = error.localizedDescription }
        }
    }

    @ViewBuilder
    private var action: some View {
        if store.isInstalled(hit.id) {
            Label("Installed", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 50)
                .launcherGlassInteractive()
        } else if let p = store.progress[hit.id] {
            HStack(spacing: 12) {
                ProgressView(value: p).tint(.ember)
                Button("Cancel") { store.cancel(hit.id) }
                    .launcherSecondaryButton()
            }
            .frame(minHeight: 50)
        } else {
            Button(action: { store.install(hit) }) {
                Label("Get \(kind == .mod ? "Mod" : String(kind.title.dropLast(1)))", systemImage: "arrow.down")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .launcherPrimaryButton()
            .controlSize(.large)
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.headline).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Modrinth bodies are Markdown with some HTML; show the Markdown, drop
    /// HTML tags and image lines, and cap the length.
    private static func markdown(_ body: String) -> AttributedString {
        let cleaned = body
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("![") }
            .joined(separator: "\n")
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let capped = String(cleaned.prefix(4000))
        return (try? AttributedString(markdown: capped,
                                      options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(capped)
    }
}

struct InstalledAddonsView: View {
    @EnvironmentObject private var store: AddonStore

    var body: some View {
        List {
            ForEach(AddonKind.allCases) { kind in
                let items = store.installed.filter { $0.kind == kind }
                if !items.isEmpty {
                    Section(kind.title) {
                        ForEach(items) { addon in
                            HStack(spacing: 12) {
                                AddonIcon(url: addon.iconURL.flatMap(URL.init(string:)), size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(addon.title).font(.headline)
                                    Text(addon.versionNumber).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                            .swipeActions {
                                Button(role: .destructive) { store.remove(addon) } label: {
                                    Label("Remove", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if store.installed.isEmpty {
                ContentUnavailable("No add-ons yet", symbol: "tray",
                                   message: "Resource packs, shaders, data packs and mods you get show up here")
            }
        }
        .navigationTitle("Installed")
    }
}
