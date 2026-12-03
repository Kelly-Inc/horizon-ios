import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: LauncherStore
    @EnvironmentObject private var addons: AddonStore
    @EnvironmentObject private var accounts: AccountStore

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { AccountsView() } label: {
                        HStack(spacing: 12) {
                            PlayerHead(url: accounts.selected?.skinURL, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(accounts.selected?.name ?? "Sign In").font(.headline)
                                Text(accounts.selected == nil ? "Microsoft account, to play online"
                                     : accounts.accounts.count > 1 ? "\(accounts.accounts.count) accounts" : "Microsoft account")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    LabeledContent("Resolution") {
                        Text(store.settings.resolutionScale, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                    }
                    Slider(value: $store.settings.resolutionScale, in: 0.5...1, step: 0.05) {
                        Text("Resolution")
                    } minimumValueLabel: {
                        Image(systemName: "tortoise")
                    } maximumValueLabel: {
                        Image(systemName: "sparkles")
                    }
                    Picker("Frame Rate", selection: $store.settings.frameRate) {
                        Text("30 fps").tag(30)
                        Text("60 fps").tag(60)
                        Text("120 fps").tag(120)
                    }
                } header: {
                    Text("Graphics")
                } footer: {
                    Text("Lower resolution saves battery and keeps older devices cool.")
                }

                Section("Controls") {
                    Toggle("Toggle Sprint", isOn: $store.settings.toggleSprint)
                    LabeledContent("Hotbar Height") {
                        Text("+\(Int(store.settings.hotbarOffset)) pt").monospacedDigit()
                    }
                    Slider(value: $store.settings.hotbarOffset, in: 0...60, step: 4) {
                        Text("Hotbar Height")
                    }
                    Toggle("Haptics", isOn: $store.settings.hapticsEnabled)
                    NavigationLink { TouchControlsSettings() } label: {
                        Label("Touch Controls", systemImage: "hand.draw")
                    }
                }

                Section {
                    LabeledContent("Game Files", value: store.game?.installed == true
                                   ? (store.game?.downloadSize ?? 0).byteString : "Not downloaded")
                    LabeledContent("Add-ons", value: "\(addons.installed.count)")
                } header: {
                    Text("Storage")
                } footer: {
                    Text("Add-ons are in the Files app under On My iPhone › Horizon.")
                }

                Section {
                    SocialLink(title: "Join the Discord", detail: "discord.gg/kellyinc",
                               icon: "discord", tint: Color(hex: 0x5865F2),
                               url: URL(string: "https://discord.gg/kellyinc")!)
                    SocialLink(title: "Follow on X", detail: "@heyskylo",
                               icon: "x", tint: .black,
                               url: URL(string: "https://x.com/heyskylo")!)
                } header: {
                    Text("Community")
                } footer: {
                    Text("Get help, share builds and hear about updates first.")
                }

                Section("About") {
                    LabeledContent("Launcher", value: Bundle.main.shortVersion)
                    NavigationLink { ReleaseNotesView() } label: {
                        Label("Release Notes", systemImage: "doc.text")
                    }
                    NavigationLink { LogsSettings() } label: {
                        Label("Logs", systemImage: "doc.zipper")
                    }
                    Link(destination: URL(string: "https://github.com/heyskylo/horizon-ios/issues/new")!) {
                        Label("Report a Problem", systemImage: "ladybug")
                    }
                }
            }
            .navigationTitle("Settings")
        }
    }
}

/// A Settings row with the platform's own logo in a rounded tile, like iOS Settings.
private struct SocialLink: View {
    let title: String
    let detail: String
    let icon: String
    let tint: Color
    let url: URL

    var body: some View {
        Link(destination: url) {
            HStack(spacing: 12) {
                BrandIcon(name: icon)
                    .frame(width: 17, height: 17)
                    .foregroundStyle(.white)
                    .frame(width: 29, height: 29)
                    .background(tint, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.12)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).foregroundStyle(.primary)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .accessibilityHint("Opens \(detail)")
    }
}

extension Bundle {
    var shortVersion: String {
        let v = infoDictionary?["CFBundleShortVersionString"] as? String ?? "–"
        let b = infoDictionary?["CFBundleVersion"] as? String ?? "–"
        return "\(v) (\(b))"
    }
}
