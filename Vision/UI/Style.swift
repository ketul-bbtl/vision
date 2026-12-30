import SwiftUI
import UIKit

extension Color {
    static let paper = adaptive(light: 0xEEF1F2, dark: 0x0E1113)
    static let sheet = adaptive(light: 0xFFFFFF, dark: 0x191D20)
    static let ink = adaptive(light: 0x14181B, dark: 0xF1F3F4)
    static let quiet = adaptive(light: 0x5A636A, dark: 0x9BA5AC)
    static let rule = adaptive(light: 0xDCE1E4, dark: 0x2B3136)

    /// The highlighter. It only ever marks text the glasses have read.
    static let marker = Color(hex: 0xFFE14A)
    static let onMarker = Color(hex: 0x14181B)

    // Meaning only, never decoration.
    static let good = adaptive(light: 0x1B7347, dark: 0x62C893)
    static let soon = adaptive(light: 0x8F5200, dark: 0xF0AE55)
    static let bad = adaptive(light: 0xB02A20, dark: 0xFF8B7F)

    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(Color(hex: dark)) : UIColor(Color(hex: light)) })
    }
}

extension Animation {
    /// Things that move from one place to another.
    static let travel = Animation.spring(response: 0.44, dampingFraction: 0.86)
    /// Things that appear or change where they are.
    static let settle = Animation.spring(response: 0.28, dampingFraction: 0.92)
}

/// The code the glasses read, marked the same way wherever it appears.
struct MarkedCode: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.medium).monospacedDigit())
            .foregroundStyle(Color.onMarker)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.marker, in: .rect(cornerRadius: 3))
    }
}

// MARK: - Liquid Glass

/// Glass is for controls that float above content. Records stay on solid surfaces, so
/// figures are never read through a blur. Before iOS 26 these fall back to a material.
extension View {
    @ViewBuilder func glass(in shape: some Shape = .capsule, interactive: Bool = false) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }

    /// The one main action on a screen.
    @ViewBuilder func mainAction() -> some View {
        let sized = font(.headline).controlSize(.extraLarge).buttonBorderShape(.capsule).tint(Color.ink)
        if #available(iOS 26, *) {
            sized.buttonStyle(.glassProminent)
        } else {
            sized.buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder func sideAction() -> some View {
        let sized = font(.body.weight(.medium)).controlSize(.extraLarge).buttonBorderShape(.capsule).tint(Color.ink)
        if #available(iOS 26, *) {
            sized.buttonStyle(.glass)
        } else {
            sized.buttonStyle(.bordered).background(.regularMaterial, in: .capsule)
        }
    }

    /// Dark in both appearances, so light drawn on it glows.
    @ViewBuilder func darkGlass() -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.tint(Color(hex: 0x05080A).opacity(0.94)).interactive(), in: .capsule)
        } else {
            background(Color(hex: 0x05080A).opacity(0.94), in: .capsule)
        }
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
