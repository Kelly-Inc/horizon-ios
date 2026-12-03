import SwiftUI

/// Every published build with its notes, newest first. Newer builds than this
/// one are marked New, the running one is marked Installed.
struct ReleaseNotesView: View {
    @EnvironmentObject private var updates: UpdateChecker
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            ForEach(updates.releases, id: \.id) { release in
                Section {
                    ReleaseNotesBody(notes: release.notes)
                    if updates.isNewer(release) {
                        Button(action: { openURL(release.url) }) {
                            Label("Get This Build", systemImage: "arrow.down.circle")
                        }
                    }
                } header: {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(release.version) · build \(release.build)").monospacedDigit()
                        if updates.isCurrent(release) { tag("Installed", .secondary) }
                        else if updates.isNewer(release) { tag("New", .ember) }
                        Spacer()
                        if let date = release.published {
                            Text(date, format: .dateTime.month(.abbreviated).day()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .overlay {
            if updates.releases.isEmpty {
                if updates.releasesFailed {
                    ContentUnavailable("Couldn't load release notes", symbol: "wifi.exclamationmark",
                                       actionTitle: "Try Again") {
                        Task { await updates.reload() }
                    }
                } else {
                    ProgressView()
                }
            }
        }
        .navigationTitle("Release Notes")
        .refreshable { await updates.reload() }
        .task { if updates.releases.isEmpty { await updates.reload() } }
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .textCase(nil)
            .foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
    }
}

/// Renders the GitHub release body: "- " lines become bullets, the rest paragraphs,
/// with inline Markdown (bold, code, links) kept.
struct ReleaseNotesBody: View {
    let notes: String

    private var blocks: [(bullet: Bool, text: AttributedString)] {
        notes.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { line in
                let bullet = line.hasPrefix("- ") || line.hasPrefix("* ")
                let raw = bullet ? String(line.dropFirst(2)) : line.replacingOccurrences(of: "#", with: "")
                    .trimmingCharacters(in: .whitespaces)
                let text = (try? AttributedString(markdown: raw)) ?? AttributedString(raw)
                return (bullet, text)
            }
    }

    var body: some View {
        if blocks.isEmpty {
            Text("No notes for this build").foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if block.bullet { Text("•").foregroundStyle(.secondary) }
                        Text(block.text)
                            .foregroundStyle(block.bullet ? .primary : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .font(.subheadline)
            .padding(.vertical, 4)
        }
    }
}

/// The "What's new" sheet the update banner opens.
struct WhatsNewSheet: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    let release: AppRelease

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Horizon \(release.version), build \(release.build)")
                        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    ReleaseNotesBody(notes: release.notes)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    openURL(release.url)
                    dismiss()
                } label: {
                    Label("Get Update", systemImage: "arrow.down").frame(maxWidth: .infinity)
                }
                .launcherPrimaryButton()
                .controlSize(.large)
                .padding(20)
            }
            .navigationTitle("What's New")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
