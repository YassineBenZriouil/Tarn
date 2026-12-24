import SwiftUI
import TarnCore

struct SettingsPage: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: YBZ.Space.s3) {
                KeyButton { model.page = .library } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.ybzIcon)
                    .help("Back to videos")
                    .accessibilityLabel("Back to videos")
                Text("Settings").ybzText(.heading).foregroundStyle(YBZ.Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Saved automatically").ybzText(.caption).foregroundStyle(YBZ.Palette.textMuted)
            }
            .padding(PanelLayout.margin)
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: YBZ.Space.s6) {
                    playback
                    quality
                    lockScreen
                    general
                    KeyButton { NSWorkspace.shared.open(URL(string: "https://yassine.benzriouil.com")!) } label: {
                        Text("Made by YBZ").ybzText(.caption)
                    }
                    .buttonStyle(CreditStyle())
                    .accessibilityHint("Opens yassine.benzriouil.com")
                    .accessibilityAddTraits(.isLink)
                }
                .padding(PanelLayout.margin)
            }
            .scrollIndicators(.never)
        }
        .onAppear {
            model.isLockScreenAvailable = model.lockScreen.isAvailable()
            model.measureStorage()
        }
    }

    private var playback: some View {
        SettingsSection("Playback") {
            SettingsRow("Pause on battery") { OnOff("Pause on battery", isOn: model.setting(\.pauseOnBattery)) }
            Hairline()
            SettingsRow("Pause in Low Power Mode") {
                OnOff("Pause in Low Power Mode", isOn: model.setting(\.pauseInLowPower))
            }
        }
    }

    private var quality: some View {
        SettingsSection("New videos") {
            SettingsRow("Quality", detail: "Sharp: up to 4K at 60 fps.\nLight: up to 1440p at 30 fps, about half the memory.") {
                Segmented("Quality", selection: model.setting(\.importQuality), options: [(.sharp, "Sharp"), (.light, "Light")])
            }
        }
    }

    private var lockScreen: some View {
        SettingsSection("Lock screen") {
            SettingsRow("Use on lock screen", detail: lockScreenDetail, error: lockScreenError) {
                OnOff("Use on lock screen", isOn: Binding(get: { model.isLockScreenOn }, set: { model.setLockScreen($0) }))
                    .disabled(!model.isLockScreenOn && !model.canTurnLockScreenOn)
                    .opacity(!model.isLockScreenOn && !model.canTurnLockScreenOn ? YBZ.Opacity.disabled : 1)
            }
            if !model.isLockScreenAvailable && !model.isLockScreenOn {
                KeyButton("Open Wallpaper settings") { model.openWallpaperSettings() }
                    .buttonStyle(.ybzGhost)
                    .padding(.bottom, YBZ.Space.s3)
            }
            if lockScreenError != nil {
                KeyButton("Dismiss") { model.lockScreenWork = .idle }
                    .buttonStyle(.ybzGhost)
                    .padding(.bottom, YBZ.Space.s3)
                    .accessibilityLabel("Dismiss lock screen problem")
            }
            Hairline()
            Group {
                SettingsRow("Follow the wallpaper") {
                    OnOff("Follow the wallpaper", isOn: Binding(get: { model.state.lockScreenFollowsWallpaper },
                                                                set: { model.setLockScreenFollows($0) }))
                }
                Hairline()
                SettingsRow("Animate", detail: "Off: only the screen saver moves.") {
                    OnOff("Animate the lock screen", isOn: Binding(get: { model.state.lockScreenAnimates },
                                                                   set: { model.setLockScreenAnimates($0) }))
                }
            }
            .disabled(!model.isLockScreenOn)
            .opacity(model.isLockScreenOn ? 1 : YBZ.Opacity.disabled)
        }
    }

    private var lockScreenError: String? {
        if case .failed(let message) = model.lockScreenWork { return message }
        return nil
    }

    private var lockScreenDetail: String {
        if case .working(let what) = model.lockScreenWork { return "\(what)… This takes a few seconds." }
        if model.isLockScreenOn {
            let name = model.library.first { $0.id == model.state.lockScreenVideoID }?.name
            return name.map { "Showing “\($0)”." } ?? "Your old lock screen comes back when this is off."
        }
        if !model.isLockScreenAvailable { return "Open Wallpaper in System Settings once, then come back here." }
        if model.library.isEmpty { return "Add a video first." }
        return "Also plays as the screen saver."
    }

    private var general: some View {
        SettingsSection("General") {
            SettingsRow("Open at login", error: model.status?.loginItemError) {
                OnOff("Open at login", isOn: model.setting(\.openAtLogin))
            }
            Hairline()
            SettingsRow("Storage used") {
                Text(model.storageUsed ?? "").ybzText(.tab, numbers: true).foregroundStyle(YBZ.Palette.textSecondary)
            }
            Hairline()
            SettingsRow("Quit Tarn", detail: "Your own desktop picture shows again.") {
                KeyButton("Quit") { model.quitTarn() }.buttonStyle(.ybzGhost)
            }
        }
    }
}

private struct SettingsSection<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: YBZ.Space.s2) {
            Text(title).ybzText(.label).foregroundStyle(YBZ.Palette.textMuted).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, YBZ.Space.s4)
                .padding(.vertical, YBZ.Space.s1)
                .outlined(radius: YBZ.Radius.card, fill: YBZ.Palette.surfaceCard, edge: YBZ.Palette.borderSubtle)
        }
    }
}

private struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String?
    var error: String?
    let control: Control

    init(_ title: String, detail: String? = nil, error: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.error = error
        self.control = control()
    }

    var body: some View {
        HStack(spacing: YBZ.Space.s4) {
            VStack(alignment: .leading, spacing: YBZ.Space.half) {
                Text(title).ybzText(.tab).foregroundStyle(YBZ.Palette.textPrimary)
                if let note = error ?? detail {
                    HStack(alignment: .firstTextBaseline, spacing: YBZ.Space.s1) {
                        if error != nil {
                            Image(systemName: "exclamationmark.circle").font(.system(size: 11, weight: .medium))
                                .foregroundStyle(YBZ.Palette.error)
                                .accessibilityLabel("Problem")
                        }
                        Text(note).ybzText(.caption)
                            .foregroundStyle(error == nil ? YBZ.Palette.textMuted : YBZ.Palette.errorText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 0)
            control
        }
        .padding(.vertical, YBZ.Space.s2)
        .frame(minHeight: 52)
    }
}

private struct CreditStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.isPressed ? YBZ.Palette.textPrimary : YBZ.Palette.textMuted)
            .focusRing(radius: YBZ.Radius.chip)
    }
}
