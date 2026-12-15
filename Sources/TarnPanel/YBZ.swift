import AppKit
import SwiftUI

/// The YBZ Design System (`DESIGN.md`) in SwiftUI: every colour, type role, radius, spacing step
/// and duration the panel draws with. Views use these roles, never a one-off hex, size or
/// duration. Flat: solid surfaces stepped by luminance and 1pt hairlines, no glass, gradients
/// or shadows. Black, white and grey only; `#ff3b30` means an error and nothing else.
enum YBZ {}

// MARK: - Colour

extension YBZ {
    /// Colour roles, each with YBZ's dark and light value. The panel follows the system.
    enum Palette {
        static let bgPage = dynamic(dark: 0x000000, light: 0xF5F5F7)
        static let bgRecessed = dynamic(dark: 0x000000, light: 0xF5F5F7)
        static let surfaceChrome = dynamic(dark: 0x0A0A0A, light: 0xFFFFFF)
        static let surfaceCard = dynamic(dark: 0x111111, light: 0xFAFAFA)
        static let borderDefault = dynamic(dark: 0x1A1A1A, light: 0xD5D5D5)
        static let borderSubtle = dynamic(dark: 0x1E1E1E, light: 0xE5E5E5)
        static let borderInput = dynamic(dark: 0x2A2A2A, light: 0xC7C7C7)
        static let stateHover = dynamic(dark: 0x141414, light: 0xF0F0F2)
        static let stateActive = dynamic(dark: 0x1A1A1A, light: 0xE8E8ED)

        /// Headlines, values, input text.
        static let textPrimary = dynamic(dark: 0xFFFFFF, light: 0x1D1D1F)
        /// Result values.
        static let textSecondary = dynamic(dark: 0xC7C7C7, light: 0x555555)
        /// Labels; readable text in dark only (light's value is not for essential text).
        static let textTertiary = dynamic(dark: 0x999999, light: 0x888888)
        /// Labels, metadata, helper text. Never on a hover or active fill.
        static let textMuted = dynamic(dark: 0x8A8A8A, light: 0x6E6E73)
        /// Inactive icons and non-essential chrome labels only: never text a person must read.
        static let textGhost = dynamic(dark: 0x6E6E6E, light: 0x8E8E93)
        static let textDisabled = dynamic(dark: 0x4A4A4A, light: 0xAEAEB2)

        /// The primary action: white on black in dark, near-black in light.
        static let actionBackground = dynamic(dark: 0xFFFFFF, light: 0x1D1D1F)
        static let actionText = dynamic(dark: 0x000000, light: 0xFFFFFF)

        /// The only hue. An error, and nothing else: never a warning, a brand or a highlight.
        static let error = Color(hex: 0xFF3B30)
        /// Error text: red in dark, near-black in light (red text fails contrast on white).
        static let errorText = dynamic(dark: 0xFF3B30, light: 0x1D1D1F)

        static let iconActive = dynamic(dark: 0xFFFFFF, light: 0x1D1D1F)
        static let iconInactive = dynamic(dark: 0x6E6E6E, light: 0x8E8E93)
        static let focusRing = dynamic(dark: 0xFFFFFF, light: 0x1D1D1F)
        static let selection = dynamic(dark: 0x4A4A4A, light: 0xC7C7C7)
        /// Behind a confirmation.
        static let scrim = dynamic(dark: 0x000000, light: 0x000000, darkAlpha: 0.6, lightAlpha: 0.25)

        private static func dynamic(dark: UInt32, light: UInt32,
                                    darkAlpha: CGFloat = 1, lightAlpha: CGFloat = 1) -> Color {
            Color(nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                return NSColor(hex: isDark ? dark : light).withAlphaComponent(isDark ? darkAlpha : lightAlpha)
            })
        }
    }
}

// MARK: - Typography

extension YBZ {
    /// YBZ's type roles in points (1rem = 16pt). SF Pro through the system font; weights 400–700
    /// only; tracking tightened on display text, loosened on uppercase micro-labels.
    enum TextRole {
        case headline, heading, display, title, value, body, tab, caption, label, appTitle, micro, tabBar
        case button, buttonGhost, input, code

        var size: CGFloat {
            switch self {
            case .headline: 32
            case .heading: 24
            case .display: 25.6
            case .title: 16
            case .value: 14.4
            case .body, .tab, .buttonGhost: 12.8
            case .caption, .code: 12
            case .label, .appTitle: 11.2
            case .micro: 10.4
            case .tabBar: 9.6
            case .button: 14
            case .input: 16
            }
        }

        var weight: Font.Weight {
            switch self {
            case .headline, .heading, .display: .bold
            case .title, .appTitle, .micro, .button: .semibold
            case .tab, .label, .tabBar, .buttonGhost: .medium
            case .value, .body, .caption, .input, .code: .regular
            }
        }

        /// Tracking in em, as YBZ gives it.
        var trackingEm: CGFloat {
            switch self {
            case .headline, .heading: -0.04
            case .display: -0.03
            case .title, .tab, .button: -0.01
            case .label, .appTitle, .micro: 0.12
            default: 0
            }
        }

        /// Micro-labels are the only uppercase text (the source strings stay in sentence case).
        var isUppercase: Bool { self == .label || self == .appTitle || self == .micro }

        var font: Font {
            self == .code
                ? .system(size: size, weight: weight, design: .monospaced)
                : .system(size: size, weight: weight)
        }
    }
}

extension View {
    /// Sets a YBZ type role: size, weight, tracking and case. `numbers` turns on tabular figures,
    /// for values that update in place (timers, percentages, times).
    func ybzText(_ role: YBZ.TextRole, numbers: Bool = false) -> some View {
        font(numbers ? role.font.monospacedDigit() : role.font)
            .tracking(role.size * role.trackingEm)
            .textCase(role.isUppercase ? .uppercase : nil)
    }
}

// MARK: - Shape, space, motion

extension YBZ {
    /// Radii by role. Nothing rounder than `card`, except `pill` for progress.
    enum Radius {
        static let chip: CGFloat = 6
        static let tab: CGFloat = 8
        static let control: CGFloat = 10
        static let card: CGFloat = 16
        static let cardCompact: CGFloat = 12
    }

    /// Every padding, margin and gap is a multiple of 4; 8 is the unit.
    enum Space {
        static let half: CGFloat = 2
        static let s1: CGFloat = 4
        static let s2: CGFloat = 8
        static let s3: CGFloat = 12
        static let s4: CGFloat = 16
        static let s5: CGFloat = 20
        static let s6: CGFloat = 24
        static let s8: CGFloat = 32
        static let s10: CGFloat = 40
        static let s12: CGFloat = 48
    }

    enum Size {
        static let iconSmall: CGFloat = 14
        static let iconButton: CGFloat = 16
        static let iconMedium: CGFloat = 18
        /// A disclosure or select chevron: YBZ draws it 12 to 16; 12 beside caption text.
        static let chevron: CGFloat = 12
        static let control: CGFloat = 40
        static let progress: CGFloat = 6
        static let hairline: CGFloat = 1
        /// The segmented track's inset around its pill (`component.tab.track-padding`).
        static let trackPadding: CGFloat = 3
    }

    /// YBZ's state opacities: a primary button's hover and press, and anything disabled or
    /// set aside. Never a way to fake a grey: text and icons use the palette's greys.
    enum Opacity {
        static let hover = 0.85
        static let pressed = 0.65
        static let disabled = 0.4
    }

    /// YBZ's durations. UI state changes take 300 ms at most and never bounce. Under Reduce Motion every one of these becomes instant.
    enum Timing {
        static let hover = Animation.easeInOut(duration: 0.15)
        static let focus = Animation.easeInOut(duration: 0.2)
        static let tab = Animation.easeOut(duration: 0.2)
        static let dialog = Animation.easeOut(duration: 0.25)
        static let layout = Animation.easeOut(duration: 0.3)

        static func reduced(_ animation: Animation, _ reduceMotion: Bool) -> Animation? {
            reduceMotion ? nil : animation
        }
    }
}

// MARK: - Hex

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
