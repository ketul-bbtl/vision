import SwiftUI

/// The centre of the control bar: a ring of light bars that shows what the app is doing.
///
/// While looking, the bars turn slowly as a ring. When a code comes into view the ring
/// unrolls into a barcode. A beam runs through it during the lookup, and then the same bars
/// become the voice, rising with each word that is spoken. While the wearer asks something they
/// follow the wearer's own voice instead.
struct LiveCode: View {
    let activity: AppModel.Activity
    /// The ERP had no answer, so the light turns amber.
    let isTrouble: Bool
    let lastWord: () -> Date
    let voiceLevel: () -> Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bars = LightBars()

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 0.1 : nil)) { timeline in
            Canvas { context, size in
                bars.advance(to: timeline.date, activity: activity, isTrouble: isTrouble, lastWord: lastWord(), voice: voiceLevel(), isStill: reduceMotion)
                bars.draw(in: &context, size: size)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Every value eases towards its target on each frame, so any state can turn into any other
/// halfway through a movement without a jump.
private final class LightBars {
    private static let count = 27
    /// Widths of the bars when they stand as a barcode, in modules.
    private static let code: [Double] = [1, 2, 1, 1, 3, 1, 2, 2, 1, 3, 1, 1, 2, 1, 3, 1, 1, 2, 2, 1, 1, 3, 1, 2, 1, 1, 2]

    /// Room around the bars, so their glow fades out before the edge of the drawing.
    private static let margin = CGSize(width: 19, height: 11)

    private static let cool = SIMD3(0.62, 0.90, 1.0)
    private static let marker = SIMD3(1.0, 0.882, 0.29)
    private static let amber = SIMD3(1.0, 0.60, 0.22)

    private var last: Date?
    private var time = 0.0
    private var spin = 0.0
    private var spinSpeed = 0.0
    /// 0 is the ring, 1 is the barcode.
    private var unrolled = 0.0
    private var light = 0.0
    private var beamStrength = 0.0
    private var beam = 0.0
    private var colour = cool
    private var heights = [Double](repeating: 0.1, count: count)

    func advance(to date: Date, activity: AppModel.Activity, isTrouble: Bool, lastWord: Date, voice: Double, isStill: Bool) {
        let step = min(max(date.timeIntervalSince(last ?? date), 0), 0.05)
        last = date
        if !isStill { time += step }

        func ease(_ value: inout Double, to target: Double, rate: Double) {
            value += (target - value) * (1 - exp(-rate * step))
        }

        let isRing = activity == .looking || activity == .paused
        ease(&unrolled, to: isRing ? 0 : 1, rate: isRing ? 5 : 11)
        ease(&spinSpeed, to: activity == .paused || isStill ? 0 : 0.75, rate: 3)
        ease(&light, to: activity == .paused ? 0.35 : 1, rate: 6)
        ease(&beamStrength, to: activity == .lookingUp ? 1 : 0, rate: 12)
        spin += spinSpeed * step
        beam = (time * 1.5).truncatingRemainder(dividingBy: 1)

        let target = isTrouble ? Self.amber : isRing || activity == .hearing ? Self.cool : Self.marker
        colour += (target - colour) * (1 - exp(-9 * step))

        // Jumps with each word and falls away until the next one.
        let word = exp(-max(date.timeIntervalSince(lastWord), 0) / 0.26)
        for index in heights.indices {
            let place = Double(index) / Double(Self.count - 1) * 2 - 1
            let height: Double
            switch activity {
            case .looking:
                height = 0.40 + 0.13 * sin(Double(index) * 0.7 + time * 1.9) + 0.07 * sin(Double(index) * 1.9 - time * 1.2)
            case .paused:
                height = 0.16
            case .seeing, .lookingUp:
                height = 0.72
            case .hearing:
                let ripple = 0.6 + 0.25 * sin(Double(index) * 1.3 + time * 11) + 0.15 * sin(Double(index) * 2.1 - time * 7)
                height = 0.08 + (1 - place * place * 0.75) * ripple * (0.06 + 0.9 * voice)
            case .speaking:
                let ripple = 0.5 + 0.28 * sin(Double(index) * 1.7 + time * 13) + 0.22 * sin(Double(index) * 0.9 - time * 8.3)
                height = 0.10 + (1 - place * place * 0.8) * ripple * (0.28 + 0.62 * word)
            }
            ease(&heights[index], to: height, rate: activity == .speaking || activity == .hearing ? 24 : 12)
        }
    }

    func draw(in context: inout GraphicsContext, size full: CGSize) {
        struct Bar {
            var shape: Path
            var depth: Double
            var light: Double
        }

        let size = CGSize(width: full.width - Self.margin.width * 2, height: full.height - Self.margin.height * 2)
        let middle = CGPoint(x: full.width / 2, y: full.height / 2)
        let radius = size.width * 0.5
        let modules = Self.code.reduce(0, +) + Double(Self.count - 1) * 1.6
        let module = size.width / modules
        var left = 0.0
        var all: [Bar] = []

        for index in 0..<Self.count {
            let flatWidth = Self.code[index] * module
            let flatX = left + flatWidth / 2 - size.width / 2
            left += flatWidth + module * 1.6

            // The middle bars settle first and the ends follow.
            let edge = abs(Double(index) / Double(Self.count - 1) * 2 - 1)
            let part = min(max(unrolled * 1.5 - edge * 0.5, 0), 1)
            let flat = part * part * (3 - 2 * part)

            let angle = Double(index) / Double(Self.count) * 2 * .pi + spin
            let front = (cos(angle) + 1) / 2
            let x = sin(angle) * radius * (1 - flat) + flatX * flat
            let y = cos(angle) * size.height * 0.13 * (1 - flat)
            let width = (1.1 + 1.5 * front) * (1 - flat) + flatWidth * flat
            let height = max(heights[index] * size.height * (1 - (1 - front) * 0.35 * (1 - flat)), width)

            let distance = abs(Double(index) / Double(Self.count - 1) - (beam * 1.5 - 0.25))
            let swept = 0.28 + 0.72 * exp(-distance * distance * 60)
            let flatLight = 1 + (swept - 1) * beamStrength
            let ringLight = 0.16 + 0.84 * front * front

            let box = CGRect(x: middle.x + x - width / 2, y: middle.y + y - height / 2, width: width, height: height)
            all.append(Bar(
                shape: Path(roundedRect: box, cornerRadius: min(width / 2, 1.5)),
                depth: front * (1 - flat) + flat,
                light: (ringLight * (1 - flat) + flatLight * flat) * light
            ))
        }
        all.sort { $0.depth < $1.depth }

        context.blendMode = .plusLighter
        context.drawLayer { glow in
            glow.addFilter(.blur(radius: 5))
            for bar in all { glow.fill(bar.shape, with: .color(shade(bar.depth, whiten: 0).opacity(bar.light * 0.9))) }
        }
        context.blendMode = .normal
        for bar in all { context.fill(bar.shape, with: .color(shade(bar.depth, whiten: 0.45 * bar.depth).opacity(bar.light))) }
    }

    /// Bars at the back of the ring are deeper in colour, as if seen through the light.
    private func shade(_ depth: Double, whiten: Double) -> Color {
        let deep = colour * SIMD3(0.45, 0.70, 1.0)
        let base = deep + (colour - deep) * depth
        let rgb = base + (SIMD3(1, 1, 1) - base) * whiten
        return Color(red: rgb.x, green: rgb.y, blue: rgb.z)
    }
}
