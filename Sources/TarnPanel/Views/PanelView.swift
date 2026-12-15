import SwiftUI
import TarnCore
import UniformTypeIdentifiers

enum PanelLayout {
    static let size = CGSize(width: 400, height: 620)
    static let margin = YBZ.Space.s4
    static let contentWidth = size.width - margin * 2
}

struct PanelView: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: YBZ.Radius.card, style: .continuous)
        ZStack {
            Group {
                switch model.page {
                case .library: LibraryPage(model: model, imports: model.imports)
                case .settings: SettingsPage(model: model)
                }
            }
            // Tab and VoiceOver stay inside a confirmation.
            .disabled(model.confirmation != nil)
            .accessibilityHidden(model.confirmation != nil)
            if model.isDropTargeted { DropHint() }
            if let confirmation = model.confirmation { ConfirmationSheet(model: model, confirmation: confirmation) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(YBZ.Palette.bgPage)
        .clipShape(shape)
        .overlay(shape.strokeBorder(YBZ.Palette.borderInput, lineWidth: YBZ.Size.hairline).allowsHitTesting(false))
        .onDrop(of: [.fileURL], isTargeted: $model.isDropTargeted, perform: drop)
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        for file in files {
            _ = file.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                Task { @MainActor in
                    model.page = .library
                    model.imports.add([url])
                }
            }
        }
        return !files.isEmpty
    }
}

private struct DropHint: View {
    var body: some View {
        VStack(spacing: YBZ.Space.s2) {
            Image(systemName: "arrow.down.to.line").font(.system(size: 20)).foregroundStyle(YBZ.Palette.iconActive)
            Text("Drop to add").ybzText(.title).foregroundStyle(YBZ.Palette.textPrimary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .outlined(radius: YBZ.Radius.control, fill: YBZ.Palette.stateActive, edge: YBZ.Palette.textPrimary)
        .padding(YBZ.Space.s2)
        .background(YBZ.Palette.bgPage)
        .allowsHitTesting(false)
    }
}

/// Asks before the two things that can't simply be clicked again: deleting a file, and
/// replacing what's on the lock screen.
private struct ConfirmationSheet: View {
    @ObservedObject var model: PanelModel
    let confirmation: PanelModel.Confirmation

    var body: some View {
        ZStack {
            YBZ.Palette.scrim
                .contentShape(Rectangle())
                .onTapGesture { model.confirmation = nil }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).ybzText(.heading).foregroundStyle(YBZ.Palette.textPrimary)
                    .padding(.bottom, YBZ.Space.s3)
                Text(message).ybzText(.body).lineSpacing(3).foregroundStyle(YBZ.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: YBZ.Space.s2) {
                    Spacer()
                    buttons
                }
                .padding(.top, YBZ.Space.s6)
            }
            .padding(YBZ.Space.s6)
            .outlined(radius: YBZ.Radius.card, fill: YBZ.Palette.surfaceCard, edge: YBZ.Palette.borderSubtle)
            .padding(.horizontal, YBZ.Space.s6)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
    }

    private var title: String {
        switch confirmation {
        case .delete: return "Delete video"
        case .lockScreen: return "Use on lock screen"
        }
    }

    private var message: String {
        switch confirmation {
        case .delete(let video):
            let consequence = model.isShowing(video) && model.library.count > 1
                ? " It's your wallpaper now, so another video takes its place." : ""
            return "Delete “\(video.name)” from Tarn?\(consequence) The file you added it from isn't touched."
        case .lockScreen(let video):
            return "“\(video.name)” replaces what your lock screen and screen saver show now. Turn it off in Settings and your current lock screen is put back."
        }
    }

    /// Return presses Cancel before a delete, so it can't destroy anything by accident.
    @ViewBuilder private var buttons: some View {
        switch confirmation {
        case .delete(let video):
            KeyButton("Cancel") { model.confirmation = nil }.buttonStyle(.ybzGhost).keyboardShortcut(.defaultAction)
            KeyButton("Delete") { model.delete(video) }.buttonStyle(.ybzDestructive)
        case .lockScreen(let video):
            KeyButton("Cancel") { model.confirmation = nil }.buttonStyle(.ybzGhost)
            KeyButton("Use video") { model.installOnLockScreen(video) }.buttonStyle(.ybzPrimary).keyboardShortcut(.defaultAction)
        }
    }
}

/// A piece of work or a problem, in a row: an import, a lock screen change.
struct NoticeRow: View {
    let title: String
    let detail: String
    var isError = false
    var progress: Double?
    /// "Cancel" or "Dismiss"; nil hides the button.
    var closeLabel: String?
    var onClose: () -> Void = {}

    var body: some View {
        HStack(alignment: isError ? .top : .center, spacing: YBZ.Space.s3) {
            VStack(alignment: .leading, spacing: YBZ.Space.s1) {
                HStack(spacing: YBZ.Space.s2) {
                    Text(title).ybzText(.tab).foregroundStyle(YBZ.Palette.textPrimary).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if !isError {
                        Text(detail).ybzText(.caption, numbers: true).foregroundStyle(YBZ.Palette.textMuted)
                            .lineLimit(1).fixedSize()
                    }
                }
                if isError {
                    Text(detail).ybzText(.caption).foregroundStyle(YBZ.Palette.errorText)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                } else if let progress {
                    ProgressLine(value: progress).padding(.top, YBZ.Space.half)
                }
            }
            .accessibilityElement(children: .combine)
            if let closeLabel {
                KeyButton(action: onClose) { Image(systemName: "xmark") }
                    .buttonStyle(.ybzIcon)
                    .help(closeLabel)
                    .accessibilityLabel("\(closeLabel) \(title)")
            }
        }
        .padding(.leading, YBZ.Space.s3)
        .padding(.trailing, closeLabel == nil ? YBZ.Space.s3 : YBZ.Space.s2)
        .padding(.vertical, YBZ.Space.s2)
        .frame(minHeight: 48)
        .outlined(radius: YBZ.Radius.cardCompact, fill: YBZ.Palette.surfaceCard,
                  edge: isError ? YBZ.Palette.error : YBZ.Palette.borderSubtle)
    }
}

/// The lock screen's progress or problem above the videos. Errors stay until dismissed.
struct LockScreenNotice: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        switch model.lockScreenWork {
        case .idle: EmptyView()
        case .working(let what):
            NoticeRow(title: what, detail: "A few seconds")
        case .failed(let message):
            NoticeRow(title: "Lock screen", detail: message, isError: true, closeLabel: "Dismiss") {
                model.lockScreenWork = .idle
            }
        }
    }
}
