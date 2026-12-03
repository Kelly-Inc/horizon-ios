import SwiftUI
import UIKit

extension Color {
    /// Sunset ember: app tint. Dark enough for white labels on glassProminent.
    /// `init(hex:)` itself lives in Theme.swift, shared with the in-game screens.
    static let ember = Color(hex: 0xD9482B)
    /// The sky behind a missing hero: horizon at dusk, drawn rather than bundled.
    static let duskTop = Color(hex: 0x2A3A5A)
    static let duskBottom = Color(hex: 0xE2794A)
}

extension Int64 {
    var byteString: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}

extension Int {
    /// 1.2M, 48K
    var compact: String { formatted(.number.notation(.compactName)) }
}

/// The hero screenshot: Horizon's own render of a 26.3 world at sunset
/// (horizon-ios/docs/media/sunset.jpg). Fills whatever frame it is given, and an
/// original dusk sky until the import has put one there.
struct HeroImage: View {
    @MainActor private static let image: UIImage? = Kit.bundle
        .url(forResource: "hero", withExtension: "jpg")
        .flatMap { UIImage(contentsOfFile: $0.path) }

    var body: some View {
        Color.black.overlay {
            if let image = Self.image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [.duskTop, .duskBottom], startPoint: .top, endPoint: .bottom)
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

/// The screenshot with a soft blur that fades in towards the bottom, so the
/// title and buttons sit on a calm surface instead of busy terrain.
struct BlurredHero: View {
    var blurStart: Double = 0.42

    var body: some View {
        ZStack {
            HeroImage()
            if Self.supportsOpaqueBlur {
                HeroImage()
                    .blur(radius: 28, opaque: true)
                    .mask {
                        LinearGradient(stops: [.init(color: .clear, location: blurStart),
                                               .init(color: .black, location: blurStart + 0.25)],
                                       startPoint: .top, endPoint: .bottom)
                    }
            }
            LinearGradient(stops: [.init(color: .clear, location: 0.35),
                                   .init(color: .black.opacity(0.45), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    /// `blur(opaque:)` is iOS 18; older releases keep the plain picture under the gradient.
    private static let supportsOpaqueBlur: Bool = {
        if #available(iOS 18.0, *) { return true }
        return false
    }()
}

/// A placeholder for a screen with nothing to show, in the system's own shape
/// (`ContentUnavailableView` is iOS 17; this launcher supports 16).
struct ContentUnavailable: View {
    let title: String
    var symbol: String = "exclamationmark.triangle"
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    init(_ title: String, symbol: String = "exclamationmark.triangle", message: String? = nil,
         actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.title = title
        self.symbol = symbol
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(.tertiary)
            Text(title).font(.headline).multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            if let actionTitle, let action {
                Button(action: action) { Text(actionTitle).font(.headline).frame(minHeight: 44) }
                    .launcherPrimaryButton()
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(28)
    }
}

/// Small determinate ring for row-level downloads.
struct ProgressRing: View {
    let value: Double
    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 3)
            Circle().trim(from: 0, to: max(0.02, value))
                .stroke(Color.ember, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 24, height: 24)
        .animation(.linear(duration: 0.2), value: value)
        .accessibilityLabel("Downloading")
        .accessibilityValue(Text(value, format: .percent.precision(.fractionLength(0))))
    }
}

/// Game download in the tab bar's bottom accessory.
struct DownloadAccessory: View {
    @EnvironmentObject private var store: LauncherStore

    var body: some View {
        if let state = store.install, state.isActive {
            HStack(spacing: 12) {
                Image(systemName: { switch state {
                    case .decrypting: "lock.open"
                    case .verifying: "checkmark.shield"
                    default: "arrow.down.circle"
                } }())
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.stepTitle)
                        .font(.subheadline.weight(.semibold))
                    ProgressView(value: state.fraction).tint(.ember)
                }
                Text(state.fraction, format: .percent.precision(.fractionLength(0)))
                    .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                Button(action: { store.cancelInstall() }) {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!state.canCancel)
                .accessibilityLabel("Cancel download")
            }
            .padding(.horizontal, 16)
        }
    }
}

/// Discord / X logo from Resources (Simple Icons, CC0), drawn in the current foreground colour.
struct BrandIcon: View {
    let name: String

    var body: some View {
        if let url = Kit.bundle.url(forResource: name, withExtension: "png"),
           let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image).renderingMode(.template).resizable().scaledToFit()
                .accessibilityHidden(true)
        }
    }
}
