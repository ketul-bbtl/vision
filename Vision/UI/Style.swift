import SwiftUI
import UIKit

extension Color {
    static let paper = adaptive(light: 0xFFFFFF, dark: 0x0A1018)
    /// Whatever lies on the paper: fields, buttons, cards and rows.
    static let sheet = adaptive(light: 0xF3F6FA, dark: 0x17212D)
    static let ink = adaptive(light: 0x0C1A2B, dark: 0xF2F6FB)
    static let quiet = adaptive(light: 0x566476, dark: 0x9FB0C3)
    static let rule = adaptive(light: 0xE3E9F0, dark: 0x283442)
    /// The blue of the orb, for what is switched on and for small things to tap.
    static let sky = adaptive(light: 0x0A5BE0, dark: 0x6BB0FF)
    static let paleSky = adaptive(light: 0xDFF0FF, dark: 0x143052)

    /// The highlighter. It only ever marks text the glasses have read.
    static let marker = Color(hex: 0xFFE14A)
    static let onMarker = Color(hex: 0x0C1A2B)

    // Meaning only, never decoration.
    static let good = adaptive(light: 0x1B7347, dark: 0x62C893)
    static let soon = adaptive(light: 0x8F5200, dark: 0xF0AE55)
    static let bad = adaptive(light: 0xB02A20, dark: 0xFF8B7F)

    nonisolated init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }

    /// SwiftUI also asks for the colour away from the main thread, so this must not be tied to it. The app
    /// would stop there.
    private nonisolated static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { @Sendable traits in traits.userInterfaceStyle == .dark ? UIColor(Color(hex: dark)) : UIColor(Color(hex: light)) })
    }
}

extension Animation {
    /// Things that move from one place to another.
    static let travel = Animation.spring(response: 0.44, dampingFraction: 0.86)
    /// The orb on its way between the middle of the screen and the bar. It arrives with a little swing.
    static let orb = Animation.spring(response: 0.6, dampingFraction: 0.74)
    /// Things that appear or change where they are.
    static let settle = Animation.spring(response: 0.28, dampingFraction: 0.92)
}

/// The code the glasses read, marked the same way wherever it appears.
struct MarkedCode: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(Color.onMarker)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.marker, in: .rect(cornerRadius: 4))
    }
}

// MARK: - Buttons

extension View {
    /// The one main action on a screen.
    func mainAction() -> some View { buttonStyle(Pill(isMain: true)) }

    func sideAction() -> some View { buttonStyle(Pill(isMain: false)) }
}

private struct Pill: ButtonStyle {
    let isMain: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(isMain ? .headline : .body.weight(.semibold))
            .foregroundStyle(isMain ? (isEnabled ? Color.paper : .quiet) : .sky)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: isMain ? 56 : 44)
            .background(isMain ? (isEnabled ? Color.ink : .sheet) : .clear, in: .capsule)
            .contentShape(.capsule)
            .pressed(configuration.isPressed)
    }
}

/// A round button with only an icon.
struct RoundButton: View {
    enum Tone { case plain, sky, ink }

    let name: String
    let icon: String
    var tone = Tone.plain
    var size: CGFloat = 56
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title3.weight(.medium))
                // The bar keeps its shape with the largest text sizes.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(tone == .plain ? Color.ink : .paper)
                .frame(width: size, height: size)
                .background(background, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(Pressable())
        .accessibilityLabel(name)
    }

    private var background: Color {
        switch tone {
        case .plain: .sheet
        case .sky: .sky
        case .ink: .ink
        }
    }
}

/// Looks like its label, and gives a little when it is pressed.
struct Pressable: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.pressed(configuration.isPressed)
    }
}

private extension View {
    func pressed(_ isPressed: Bool) -> some View {
        scaleEffect(isPressed ? 0.96 : 1).opacity(isPressed ? 0.8 : 1).animation(.settle, value: isPressed)
    }
}

extension Date {
    var shortDay: String {
        let isThisYear = Calendar.current.isDate(self, equalTo: .now, toGranularity: .year)
        return formatted(isThisYear ? .dateTime.day().month(.abbreviated) : .dateTime.day().month(.abbreviated).year())
    }
}

extension String {
    nonisolated var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
