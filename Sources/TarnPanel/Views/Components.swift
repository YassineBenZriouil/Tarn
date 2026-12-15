import SwiftUI

/// Hover lives in an object: SwiftUI's `@State` is off limits here (its macro plugin ships only
/// with Xcode).
final class Hover: ObservableObject {
    @Published var isOn = false
}

/// A button Tab reaches, and Space or Return presses, even when the Mac's own "Keyboard
/// navigation" setting is off. With it on, SwiftUI already does this.
struct KeyButton<Label: View>: View {
    let action: () -> Void
    let label: Label
    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var hasFocus: Bool

    init(action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.action = action
        self.label = label()
    }

    var body: some View {
        if NSApp.isFullKeyboardAccessEnabled {
            Button(action: action) { label }
        } else {
            Button(action: action) { label }
                .environment(\.hasKeyFocus, hasFocus)
                .focusable(isEnabled)
                .focused($hasFocus)
                .focusEffectDisabled()
                .onKeyPress(keys: [.space, .return]) { _ in
                    action()
                    return .handled
                }
        }
    }
}

/// A button's style doesn't hear about focus on the button's wrapper, so it's passed down.
private struct HasKeyFocus: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var hasKeyFocus: Bool {
        get { self[HasKeyFocus.self] }
        set { self[HasKeyFocus.self] = newValue }
    }
}

extension KeyButton where Label == Text {
    init(_ title: String, action: @escaping () -> Void) { self.init(action: action) { Text(title) } }
}

/// YBZ's buttons. One primary per context; everything else is ghost; destructive is outlined
/// in error red, never filled. Keyboard focus draws YBZ's ring instead of the system's accent.
struct YBZButtonStyle: ButtonStyle {
    enum Kind { case primary, ghost, destructive, icon }
    var kind: Kind

    func makeBody(configuration: Configuration) -> some View { ButtonBody(kind: kind, configuration: configuration) }
}

extension ButtonStyle where Self == YBZButtonStyle {
    static var ybzPrimary: YBZButtonStyle { YBZButtonStyle(kind: .primary) }
    static var ybzGhost: YBZButtonStyle { YBZButtonStyle(kind: .ghost) }
    static var ybzDestructive: YBZButtonStyle { YBZButtonStyle(kind: .destructive) }
    static var ybzIcon: YBZButtonStyle { YBZButtonStyle(kind: .icon) }
}

private struct ButtonBody: View {
    let kind: YBZButtonStyle.Kind
    let configuration: ButtonStyleConfiguration
    @StateObject private var hover = Hover()
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isLit: Bool { hover.isOn || configuration.isPressed }

    var body: some View {
        styled
            .contentShape(Rectangle())
            .onHover { hover.isOn = $0 }
            .focusRing(radius: kind == .primary ? YBZ.Radius.control : YBZ.Radius.tab)
            .animation(YBZ.Timing.reduced(YBZ.Timing.hover, reduceMotion), value: hover.isOn)
            .animation(YBZ.Timing.reduced(YBZ.Timing.hover, reduceMotion), value: configuration.isPressed)
    }

    @ViewBuilder private var styled: some View {
        switch kind {
        case .primary:
            configuration.label
                .ybzText(.button)
                .foregroundStyle(YBZ.Palette.actionText)
                .padding(.horizontal, YBZ.Space.s4)
                .frame(minHeight: 32)
                .background(isEnabled ? YBZ.Palette.actionBackground : YBZ.Palette.textDisabled,
                            in: RoundedRectangle(cornerRadius: YBZ.Radius.control, style: .continuous))
                .opacity(configuration.isPressed ? YBZ.Opacity.pressed : hover.isOn ? YBZ.Opacity.hover : 1)
        case .ghost, .destructive:
            let isDestructive = kind == .destructive
            configuration.label
                .ybzText(.buttonGhost)
                .foregroundStyle(!isEnabled ? YBZ.Palette.textDisabled
                                 : isDestructive || isLit ? YBZ.Palette.textPrimary : YBZ.Palette.textSecondary)
                .padding(.horizontal, YBZ.Space.s3)
                .frame(minHeight: 32)
                .outlined(radius: YBZ.Radius.tab, fill: configuration.isPressed ? YBZ.Palette.stateActive : .clear,
                          edge: isDestructive ? YBZ.Palette.error
                              : isLit && isEnabled ? YBZ.Palette.textPrimary : YBZ.Palette.borderInput)
        case .icon:
            configuration.label
                .font(.system(size: YBZ.Size.iconSmall, weight: .medium))
                .foregroundStyle(!isEnabled ? YBZ.Palette.textDisabled
                                 : isLit ? YBZ.Palette.iconActive : YBZ.Palette.textMuted)
                .frame(width: 32, height: 32)
                .outlined(radius: YBZ.Radius.tab, fill: configuration.isPressed ? YBZ.Palette.stateActive : .clear,
                          edge: isLit && isEnabled ? YBZ.Palette.textPrimary : YBZ.Palette.borderInput)
        }
    }
}

extension View {
    /// A flat fill with a 1pt edge: every YBZ surface.
    func outlined(radius: CGFloat, fill: Color, edge: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(fill, in: shape).overlay(shape.strokeBorder(edge, lineWidth: YBZ.Size.hairline))
    }

    /// YBZ's focus ring, 2pt with a 2pt gap (inside the edge with a negative one), around whatever has keyboard focus.
    func focusRing(radius: CGFloat, gap: CGFloat = 2) -> some View { modifier(FocusRing(radius: radius, gap: gap)) }
}

private struct FocusRing: ViewModifier {
    let radius: CGFloat
    let gap: CGFloat
    @Environment(\.isFocused) private var isFocused
    @Environment(\.hasKeyFocus) private var hasKeyFocus

    func body(content: Content) -> some View {
        content.overlay { Ring(radius: radius, gap: gap, isVisible: isFocused || hasKeyFocus) }.focusEffectDisabled()
    }
}

struct Ring: View {
    let radius: CGFloat
    var gap: CGFloat = 2
    let isVisible: Bool

    var body: some View {
        if isVisible {
            RoundedRectangle(cornerRadius: radius + gap + 1, style: .continuous)
                .stroke(YBZ.Palette.focusRing, lineWidth: 2)
                .padding(-gap - 1)
                .allowsHitTesting(false)
        }
    }
}

/// YBZ's segmented control for 2 to 5 short options. VoiceOver meets a plain picker.
struct Segmented<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, label: String)]

    init(_ title: String, selection: Binding<Value>, options: [(value: Value, label: String)]) {
        self.title = title
        _selection = selection
        self.options = options
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { index in
                Segment(title: options[index].label, isSelected: options[index].value == selection) {
                    selection = options[index].value
                }
            }
        }
        .padding(YBZ.Size.trackPadding)
        .outlined(radius: YBZ.Radius.control, fill: YBZ.Palette.surfaceChrome, edge: YBZ.Palette.borderSubtle)
        .fixedSize()
        .accessibilityRepresentation {
            Picker(title, selection: $selection) {
                ForEach(options.indices, id: \.self) { Text(options[$0].label).tag(options[$0].value) }
            }
        }
    }
}

private struct Segment: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @StateObject private var hover = Hover()
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        KeyButton(action: action) {
            Text(title)
                .ybzText(.tab)
                .foregroundStyle(isSelected ? YBZ.Palette.textPrimary
                                 : hover.isOn && isEnabled ? YBZ.Palette.textSecondary : YBZ.Palette.textMuted)
                .padding(.horizontal, YBZ.Space.s3)
                .frame(minHeight: 26)
                .background(isSelected ? YBZ.Palette.stateActive : .clear,
                            in: RoundedRectangle(cornerRadius: YBZ.Radius.tab, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(SegmentStyle())
        .onHover { hover.isOn = $0 }
        .animation(YBZ.Timing.reduced(YBZ.Timing.tab, reduceMotion), value: isSelected)
    }

    private struct SegmentStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.focusRing(radius: YBZ.Radius.tab, gap: -2)
        }
    }
}

/// YBZ has no switch: on and off are two words on a segmented track.
struct OnOff: View {
    let title: String
    @Binding var isOn: Bool

    init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }

    var body: some View {
        Segmented(title, selection: $isOn, options: [(true, "On"), (false, "Off")])
            .accessibilityRepresentation { Toggle(title, isOn: $isOn) }
    }
}

/// YBZ's progress bar: a 6pt pill on a recessed track. Without a value the bar is empty and the
/// words beside it carry the state, so nothing animates while the Mac is busy converting.
struct ProgressLine: View {
    let value: Double

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(YBZ.Palette.textPrimary)
                .frame(width: max(YBZ.Size.progress, proxy.size.width * min(max(value, 0), 1)))
                .opacity(value > 0 ? 1 : 0)
        }
        .frame(height: YBZ.Size.progress)
        .background(YBZ.Palette.surfaceChrome, in: Capsule())
        .overlay(Capsule().strokeBorder(YBZ.Palette.borderSubtle, lineWidth: YBZ.Size.hairline))
        .accessibilityHidden(true)
    }
}

struct Hairline: View {
    var body: some View { YBZ.Palette.borderSubtle.frame(height: YBZ.Size.hairline) }
}
