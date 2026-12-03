import SwiftUI

/// Glass banner that drops in from the top when a newer build is on GitHub.
/// It leaves on its own after a few seconds; ✕ or a swipe up sends it away sooner.
/// Holding a finger on it keeps it until you let go.
struct UpdateBanner: View {
    @Environment(\.openURL) private var openURL
    let release: AppRelease
    let showNotes: () -> Void
    let dismiss: () -> Void

    private static let visibleFor: UInt64 = 6_000_000_000

    @State private var drag: CGFloat = 0
    @State private var touching = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.app.fill")
                .font(.title2)
                .foregroundStyle(Color.ember)
            Button {
                showNotes()
                dismiss()
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Update available").font(.subheadline.weight(.semibold))
                    Text("Horizon \(release.version) · See what's new")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the release notes")
            Button {
                openURL(release.url)
                dismiss()
            } label: {
                Text("Get").font(.headline)
            }
            .launcherPrimaryButton()

            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .padding(.vertical, 6)
        .launcherGlass(cornerRadius: 26)
        .padding(.horizontal, 12)
        .offset(y: min(0, drag))
        .simultaneousGesture(
            DragGesture(minimumDistance: 8)
                .onChanged { v in
                    touching = true
                    drag = v.translation.height
                }
                .onEnded { v in
                    touching = false
                    if v.translation.height < -24 || v.predictedEndTranslation.height < -60 {
                        dismiss()
                    } else {
                        withAnimation(.easeInOut) { drag = 0 }
                    }
                }
        )
        // Auto-hide. Restarts when a drag ends without dismissing.
        .task(id: touching) {
            guard !touching else { return }
            try? await Task.sleep(nanoseconds: Self.visibleFor)
            if !Task.isCancelled { dismiss() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Update available: Horizon \(release.version), build \(release.build)")
        .accessibilityAction(named: "Close", dismiss)
    }
}
