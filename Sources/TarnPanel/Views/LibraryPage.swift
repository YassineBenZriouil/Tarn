import SwiftUI
import TarnCore

struct LibraryPage: View {
    static let columns = 2

    @ObservedObject var model: PanelModel
    @ObservedObject var imports: ImportQueue

    var body: some View {
        if model.library.isEmpty { empty } else { filled }
    }

    private var filled: some View {
        VStack(spacing: 0) {
            CurrentWallpaper(model: model)
            if model.displays.count > 1 {
                Hairline()
                DisplayPicker(model: model)
            }
            Hairline()
            HStack(spacing: YBZ.Space.s2) {
                Text("Videos").ybzText(.label).foregroundStyle(YBZ.Palette.textMuted)
                    .accessibilityAddTraits(.isHeader)
                Text("\(model.library.count)").ybzText(.caption, numbers: true).foregroundStyle(YBZ.Palette.textMuted)
                    .accessibilityLabel("\(model.library.count) videos")
                Spacer()
                KeyButton("Add videos…") { model.chooseFiles() }.buttonStyle(.ybzGhost)
                SettingsButton(model: model)
            }
            .padding(.horizontal, PanelLayout.margin)
            .padding(.top, YBZ.Space.s3)
            .padding(.bottom, YBZ.Space.s2)
            grid
        }
    }

    private var grid: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: YBZ.Space.s4) {
                    notices
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: YBZ.Space.s4), count: Self.columns),
                              spacing: YBZ.Space.s4) {
                        ForEach(model.library) { VideoTile(model: model, video: $0).id($0.id) }
                    }
                }
                .padding(.horizontal, PanelLayout.margin)
                .padding(.top, YBZ.Space.s1)
                .padding(.bottom, PanelLayout.margin)
            }
            .scrollIndicators(.never)
            .onChange(of: model.cursorID) { _, id in
                if let id { scroll.scrollTo(id, anchor: .center) }
            }
        }
    }

    @ViewBuilder private var notices: some View {
        if !imports.jobs.isEmpty || model.lockScreenWork != .idle {
            VStack(spacing: YBZ.Space.s2) {
                LockScreenNotice(model: model)
                ForEach(imports.jobs) { job in ImportRow(job: job) { imports.remove(job.id) } }
            }
        }
    }

    // MARK: - Empty

    private var formats: String {
        FFmpeg.isInstalled ? "MP4, MOV, WebM and GIF work." : "MP4 and MOV work. WebM and GIF need ffmpeg."
    }

    private var empty: some View {
        VStack(spacing: YBZ.Space.s4) {
            HStack {
                Text("Tarn").ybzText(.heading).foregroundStyle(YBZ.Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                SettingsButton(model: model)
            }
            notices
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: "film")
                    .font(.system(size: 20))
                    .foregroundStyle(YBZ.Palette.textMuted)
                    .accessibilityHidden(true)
                Spacer(minLength: YBZ.Space.s6)
                Text("Drop a video here").ybzText(.title).foregroundStyle(YBZ.Palette.textPrimary)
                    .padding(.bottom, YBZ.Space.s1)
                Text("It plays on your desktop, on a loop and without sound, and rests whenever windows cover it. " + formats)
                    .ybzText(.body).lineSpacing(3)
                    .foregroundStyle(YBZ.Palette.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, YBZ.Space.s5)
                KeyButton("Add videos…") { model.chooseFiles() }.buttonStyle(.ybzPrimary)
            }
            .padding(YBZ.Space.s6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .overlay {
                RoundedRectangle(cornerRadius: YBZ.Radius.card, style: .continuous)
                    .strokeBorder(YBZ.Palette.borderInput, style: StrokeStyle(lineWidth: YBZ.Size.hairline, dash: [4, 4]))
            }
        }
        .padding(PanelLayout.margin)
    }
}

private struct SettingsButton: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        KeyButton { model.page = .settings } label: { Image(systemName: "gearshape") }
            .buttonStyle(.ybzIcon)
            .help("Settings")
            .accessibilityLabel("Settings")
    }
}

/// The current wallpaper: a still, its name, what it's doing, and pause.
private struct CurrentWallpaper: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        VStack(spacing: 0) {
            if let video = model.currentVideo {
                Thumbnail(url: video.thumbnailURL, side: PanelLayout.size.width)
                    .frame(height: 188)
            } else {
                YBZ.Palette.surfaceCard.frame(height: 188)
                    .overlay { Image(systemName: "film").font(.system(size: 20)).foregroundStyle(YBZ.Palette.iconInactive) }
                    .accessibilityHidden(true)
            }
            Hairline()
            HStack(spacing: YBZ.Space.s3) {
                VStack(alignment: .leading, spacing: YBZ.Space.half) {
                    Text(model.currentVideo?.name ?? "No wallpaper")
                        .ybzText(.title).foregroundStyle(YBZ.Palette.textPrimary).lineLimit(1)
                    Text(model.currentVideo == nil ? "Choose a video below" : model.statusLine)
                        .ybzText(.body).foregroundStyle(YBZ.Palette.textMuted).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(model.currentVideo.map { "Current wallpaper, \($0.name), \(model.statusLine)" } ?? "No wallpaper")
                Spacer(minLength: 0)
                if model.currentVideo != nil {
                    KeyButton(model.state.isPaused ? "Resume" : "Pause") { model.togglePause() }.buttonStyle(.ybzGhost)
                }
            }
            .padding(.horizontal, PanelLayout.margin)
            .padding(.vertical, YBZ.Space.s3)
        }
    }
}

/// Which display the next choice goes to. Display names are long, so it's a menu.
private struct DisplayPicker: View {
    @ObservedObject var model: PanelModel

    private var title: String { model.displays.first { $0.uuid == model.targetDisplay }?.name ?? "All displays" }

    var body: some View {
        HStack {
            Text("Show on").ybzText(.tab).foregroundStyle(YBZ.Palette.textPrimary)
            Spacer()
            Menu {
                Picker("Show on", selection: $model.targetDisplay) {
                    Text("All displays").tag(String?.none)
                    ForEach(model.displays, id: \.uuid) { Text($0.name).tag(String?.some($0.uuid)) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                HStack(spacing: YBZ.Space.s2) {
                    Text(title).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium))
                }
            }
            .menuStyle(.button)
            .buttonStyle(.ybzGhost)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Show on")
            .accessibilityValue(title)
        }
        .padding(.horizontal, PanelLayout.margin)
        .padding(.vertical, YBZ.Space.s2)
    }
}

private struct ImportRow: View {
    let job: ImportJob
    let onClose: () -> Void

    var body: some View {
        switch job.phase {
        case .waiting:
            NoticeRow(title: job.name, detail: "Waiting", closeLabel: "Cancel", onClose: onClose)
        case .converting(let fraction):
            NoticeRow(title: job.name, detail: fraction > 0 ? "Adding \(Int(fraction * 100))%" : "Adding",
                      progress: fraction, closeLabel: "Cancel", onClose: onClose)
        case .failed(let message):
            NoticeRow(title: job.name, detail: message, isError: true, closeLabel: "Dismiss", onClose: onClose)
        }
    }
}

// MARK: - Tiles

private struct VideoTile: View {
    @ObservedObject var model: PanelModel
    let video: VideoItem
    @StateObject private var hover = Hover()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isCurrent: Bool { model.isShowing(video) }
    private var isOnLockScreen: Bool { model.state.lockScreenVideoID == video.id }

    var body: some View {
        VStack(alignment: .leading, spacing: YBZ.Space.s2) {
            KeyButton { model.use(video) } label: { still }
                .buttonStyle(TileButtonStyle())
                .accessibilityLabel("\(video.name), \(video.detail)")
                .accessibilityValue([isCurrent ? "Current wallpaper" : nil, isOnLockScreen ? "On the lock screen" : nil]
                    .compactMap { $0 }.joined(separator: ", "))
                .accessibilityHint("Sets it as the wallpaper")
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            VStack(alignment: .leading, spacing: YBZ.Space.half) {
                if model.renamingID == video.id {
                    RenameField(name: video.name) { model.rename(video, to: $0) } onCancel: { model.renamingID = nil }
                        .frame(height: 16)
                        .background {
                            Color.clear.outlined(radius: YBZ.Radius.chip, fill: YBZ.Palette.bgRecessed, edge: YBZ.Palette.textPrimary)
                                .padding(.horizontal, -YBZ.Space.s1)
                                .padding(.vertical, -YBZ.Space.half)
                        }
                } else {
                    Text(video.name).ybzText(.tab).foregroundStyle(YBZ.Palette.textPrimary)
                        .lineLimit(1).truncationMode(.tail)
                        .frame(height: 16)
                }
                Text(video.detail).ybzText(.caption, numbers: true).foregroundStyle(YBZ.Palette.textMuted).lineLimit(1)
            }
            .accessibilityHidden(model.renamingID != video.id)
        }
        .contentShape(Rectangle())
        .contextMenu { menu }
        .help(video.name)
    }

    private var still: some View {
        let shape = RoundedRectangle(cornerRadius: YBZ.Radius.control, style: .continuous)
        return Thumbnail(url: video.thumbnailURL, side: 176)
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(shape)
            .overlay(shape.strokeBorder(isCurrent || hover.isOn ? YBZ.Palette.textPrimary : YBZ.Palette.borderSubtle,
                                        lineWidth: isCurrent ? 2 : YBZ.Size.hairline))
            .overlay(alignment: .topTrailing) {
                HStack(spacing: YBZ.Space.s1) {
                    if isOnLockScreen { Mark(symbol: "lock") }
                    if isCurrent { Mark(symbol: "checkmark") }
                }
                .padding(YBZ.Space.s2)
            }
            .overlay { Ring(radius: YBZ.Radius.control, isVisible: model.cursorID == video.id) }
            .contentShape(shape)
            .onHover { hover.isOn = $0 }
            .animation(YBZ.Timing.reduced(YBZ.Timing.hover, reduceMotion), value: hover.isOn)
    }

    @ViewBuilder private var menu: some View {
        Button("Set as wallpaper") { model.use(video) }
        Button("Use on lock screen") { model.useOnLockScreen(video) }.keyboardShortcut("l")
        Divider()
        Button("Rename") { model.renamingID = video.id }.keyboardShortcut("r")
        Button("Show in Finder") { model.showInFinder(video) }.keyboardShortcut("r", modifiers: [.command, .shift])
        Divider()
        Button("Delete…") { model.confirmation = .delete(video) }.keyboardShortcut(.delete)
    }
}

private struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? YBZ.Opacity.hover : 1)
            .focusRing(radius: YBZ.Radius.control)
    }
}

/// A sign on a still: solid, so it reads over any picture.
private struct Mark: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(YBZ.Palette.actionText)
            .frame(width: 20, height: 20)
            .background(YBZ.Palette.actionBackground, in: RoundedRectangle(cornerRadius: YBZ.Radius.chip, style: .continuous))
    }
}

extension VideoItem {
    /// "4K · 30 fps · 12 s"
    var detail: String {
        let long = max(pixelWidth, pixelHeight), short = min(pixelWidth, pixelHeight)
        let size: String
        switch short {
        case 2160 where long >= 3840: size = "4K"
        case 1440, 1080, 720: size = "\(short)p"
        default: size = "\(pixelWidth) × \(pixelHeight)"
        }
        let seconds = max(1, Int(duration.rounded()))
        let length = seconds < 60 ? "\(seconds) s"
            : seconds % 60 == 0 ? "\(seconds / 60) min" : "\(seconds / 60) min \(seconds % 60) s"
        return "\(size) · \(Int(frameRate.rounded())) fps · \(length)"
    }
}
