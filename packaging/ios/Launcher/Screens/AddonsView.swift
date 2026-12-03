import SwiftUI

struct AddonsView: View {
    @EnvironmentObject private var store: AddonStore

    var body: some View {
        NavigationStack {
            List {
                Picker("Type", selection: $store.kind) {
                    ForEach(AddonKind.allCases) { Text($0.shortTitle).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

                if store.kind == .mod {
                    Label("Horizon carries over a mod's blocks, items, recipes and textures. Java code doesn't run, so mods like Sodium won't do anything.",
                          systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section {
                    ForEach(store.results) { hit in
                        NavigationLink(value: hit) { AddonRow(hit: hit) }
                            .task { if hit.id == store.results.last?.id { await store.loadMore() } }
                    }
                    if store.loadingMore {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                } header: {
                    if store.phase == .loaded && !store.results.isEmpty {
                        Text("\(store.total.formatted()) for Minecraft \(ModrinthClient.gameVersion)")
                    }
                }
            }
            .overlay { overlay }
            .navigationTitle("Add-ons")
            .navigationDestination(for: ModrinthHit.self) { AddonDetailView(hit: $0, kind: store.kind) }
            .searchable(text: $store.query, prompt: "Search Modrinth")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { InstalledAddonsView() } label: {
                        Label("Installed", systemImage: "tray.full")
                    }
                }
            }
            .task(id: "\(store.kind.rawValue)|\(store.query)") {
                if !store.query.isEmpty { try? await Task.sleep(nanoseconds: 350_000_000) }
                guard !Task.isCancelled else { return }
                await store.search()
            }
            .refreshable { await store.search() }
        }
    }

    @ViewBuilder
    private var overlay: some View {
        switch store.phase {
        case .idle, .loading:
            if store.results.isEmpty { ProgressView() }
        case .failed(let message):
            ContentUnavailable("Couldn't reach Modrinth", symbol: "wifi.exclamationmark",
                               message: message, actionTitle: "Try Again") {
                Task { await store.search() }
            }
        case .loaded:
            if store.results.isEmpty {
                if store.query.isEmpty {
                    ContentUnavailable("Nothing for \(ModrinthClient.gameVersion) yet", symbol: "shippingbox")
                } else {
                    ContentUnavailable("No add-ons match “\(store.query)”", symbol: "magnifyingglass")
                }
            }
        }
    }
}

struct AddonIcon: View {
    let url: URL?
    var size: CGFloat = 48

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().interpolation(.none).scaledToFill()
        } placeholder: {
            Image(systemName: "shippingbox").foregroundStyle(.tertiary)
        }
        .frame(width: size, height: size)
        .background(Color(.tertiarySystemFill))
        .clipShape(RoundedRectangle(cornerRadius: size * 0.24))
    }
}

struct AddonRow: View {
    let hit: ModrinthHit

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AddonIcon(url: hit.icon)
            VStack(alignment: .leading, spacing: 3) {
                Text(hit.title).font(.headline).lineLimit(1)
                Text(hit.description).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                Label(hit.downloads.compact, systemImage: "arrow.down.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            AddonGetButton(hit: hit)
        }
        .padding(.vertical, 4)
    }
}

/// Get → ring while downloading → checkmark. Retry after an error.
struct AddonGetButton: View {
    @EnvironmentObject private var store: AddonStore
    let hit: ModrinthHit

    var body: some View {
        Group {
            if store.isInstalled(hit.id) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.ember)
                    .accessibilityLabel("Installed")
            } else if let p = store.progress[hit.id] {
                Button { store.cancel(hit.id) } label: { ProgressRing(value: p) }
                    .buttonStyle(.plain)
                    .accessibilityHint("Cancels the download")
            } else if store.errors[hit.id] != nil {
                Button(action: { store.install(hit) }) {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .launcherSecondaryButton()
                .foregroundStyle(.red)
                .accessibilityLabel("Retry \(hit.title)")
            } else {
                Button("Get") { store.install(hit) }
                    .launcherSecondaryButton()
                    .accessibilityLabel("Get \(hit.title)")
            }
        }
        .frame(minWidth: 44, minHeight: 44)
    }
}
