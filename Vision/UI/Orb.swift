import MetalKit
import SwiftUI

/// The talking orb: soft blue clouds in a ball that swell with the voice. It takes `box` points, glow
/// included. Make it larger or smaller with `scaleEffect`, so that it is not drawn anew at every size.
struct Orb: View {
    /// The ball itself is this much of the box. The rest is room for its glow.
    static let ball: CGFloat = 0.72
    static let box: CGFloat = 340

    var mood: OrbMotion.Mood = .idle
    /// Read once per drawn frame, so that neither redraws the interface.
    var voiceLevel: () -> Double = { 0 }
    var lastWord: () -> Date = { .distantPast }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let painter = OrbPainter.shared {
                OrbCanvas(painter: painter, mood: mood, isStill: reduceMotion, isDark: colorScheme == .dark, voiceLevel: voiceLevel, lastWord: lastWord)
            } else {
                Circle()
                    .fill(LinearGradient(colors: [Color(hex: 0x0B5CF2), Color(hex: 0xBFE6FF)], startPoint: .top, endPoint: .bottom))
                    .padding(Self.box * (1 - Self.ball) / 2)
            }
        }
        .frame(width: Self.box, height: Self.box)
        .accessibilityHidden(true)
    }
}

private struct OrbCanvas: UIViewRepresentable {
    let painter: OrbPainter
    let mood: OrbMotion.Mood
    let isStill: Bool
    let isDark: Bool
    let voiceLevel: () -> Double
    let lastWord: () -> Date

    func makeUIView(context: Context) -> OrbSurface { OrbSurface(painter: painter) }

    func updateUIView(_ view: OrbSurface, context: Context) {
        view.mood = mood
        view.isStill = isStill
        view.isDark = isDark
        view.voiceLevel = voiceLevel
        view.lastWord = lastWord
    }
}

private final class OrbSurface: MTKView {
    var mood = OrbMotion.Mood.idle {
        // Clouds that only drift look the same at half the frames, and use half the battery.
        didSet { preferredFramesPerSecond = mood == .idle || mood == .off || mood == .trouble ? 30 : 60 }
    }
    var isStill = false
    var isDark = false
    var voiceLevel: () -> Double = { 0 }
    var lastWord: () -> Date = { .distantPast }

    private let painter: OrbPainter
    private var motion = OrbMotion()
    private var last: CFTimeInterval?

    init(painter: OrbPainter) {
        self.painter = painter
        super.init(frame: .zero, device: painter.device)
        colorPixelFormat = OrbPainter.pixels
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        preferredFramesPerSecond = 30
        // Nothing in it is sharp enough to need a third pixel.
        contentScaleFactor = 2
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        let now = CACurrentMediaTime()
        motion.advance(by: now - (last ?? now), mood: mood, voice: voiceLevel(), sinceWord: Date.now.timeIntervalSince(lastWord()), isStill: isStill)
        last = now
        guard let drawable = currentDrawable, let pass = currentRenderPassDescriptor else { return }
        painter.paint(motion, isDark: isDark, size: drawableSize.width, pass: pass, drawable: drawable)
    }
}

/// Draws every orb in the app. The shaders are compiled when the first orb appears, so building the app
/// does not need Xcode's separate Metal toolchain.
private final class OrbPainter {
    static let pixels = MTLPixelFormat.bgra8Unorm
    /// `nil` where there is no graphics chip to draw with.
    static let shared: OrbPainter? = {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        do {
            return try OrbPainter(device: device)
        } catch {
            assertionFailure("The orb cannot be drawn: \(error)")
            return nil
        }
    }()

    private static let dotCount = 560

    let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let ball: any MTLRenderPipelineState
    private let dots: any MTLRenderPipelineState

    private struct NoQueue: Error {}

    private init(device: any MTLDevice) throws {
        guard let queue = device.makeCommandQueue() else { throw NoQueue() }
        let options = MTLCompileOptions()
        // Fast maths gives the same corner of a cloud another value from each side, and then hard lines
        // cut through the ball.
        options.mathMode = .safe
        let library = try device.makeLibrary(source: Self.shaders, options: options)
        func pipeline(_ vertex: String, _ fragment: String) throws -> any MTLRenderPipelineState {
            let plan = MTLRenderPipelineDescriptor()
            plan.vertexFunction = library.makeFunction(name: vertex)
            plan.fragmentFunction = library.makeFunction(name: fragment)
            // Both give colours that are already multiplied by how solid they are.
            if let target = plan.colorAttachments[0] {
                target.pixelFormat = Self.pixels
                target.isBlendingEnabled = true
                target.sourceRGBBlendFactor = .one
                target.sourceAlphaBlendFactor = .one
                target.destinationRGBBlendFactor = .oneMinusSourceAlpha
                target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try device.makeRenderPipelineState(descriptor: plan)
        }
        self.device = device
        self.queue = queue
        ball = try pipeline("ballVertex", "ballFragment")
        dots = try pipeline("dotVertex", "dotFragment")
    }

    func paint(_ motion: OrbMotion, isDark: Bool, size: CGFloat, pass: MTLRenderPassDescriptor, drawable: any CAMetalDrawable) {
        guard size > 0, let commands = queue.makeCommandBuffer(), let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        // In the order of `Look` in the shaders.
        let look: [Float] = [
            Float(motion.time), Float(motion.level), Float(motion.scatter), Float(motion.mark),
            Float(motion.dim), Float(motion.trouble), Float(size), isDark ? 1 : 0,
        ]
        let length = look.count * MemoryLayout<Float>.stride
        encoder.setVertexBytes(look, length: length, index: 0)
        encoder.setFragmentBytes(look, length: length, index: 0)
        if motion.scatter < 0.99 {
            encoder.setRenderPipelineState(ball)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        if motion.scatter > 0.01 {
            encoder.setRenderPipelineState(dots)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: Self.dotCount)
        }
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }

    private static let shaders = """
    #include <metal_stdlib>
    using namespace metal;

    struct Look { float time, level, scatter, mark, dim, trouble, size, dark; };

    // How far apart the orb is, slow at both ends.
    static float loosened(constant Look &look) { return smoothstep(0.0, 1.0, look.scatter); }

    // MARK: The ball

    struct Corner { float4 place [[position]]; float2 point; };

    vertex Corner ballVertex(uint i [[vertex_id]]) {
        float2 p = float2(i == 1 ? 3.0 : -1.0, i == 2 ? 3.0 : -1.0);
        Corner out;
        out.place = float4(p, 0.0, 1.0);
        out.point = p;
        return out;
    }

    static float random(float2 p) {
        p = fract(p * float2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
    }

    static float noise(float2 p) {
        float2 i = floor(p), f = fract(p);
        f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
        return mix(mix(random(i), random(i + float2(1, 0)), f.x), mix(random(i + float2(0, 1)), random(i + float2(1, 1)), f.x), f.y);
    }

    static float clouds(float2 p) {
        const float2x2 turn = float2x2(float2(1.5, 1.1), float2(-1.1, 1.5));
        float sum = 0.0, weight = 0.5;
        for (int i = 0; i < 3; i++) { sum += weight * noise(p); p = turn * p; weight *= 0.36; }
        return sum / 0.745;
    }

    fragment float4 ballFragment(Corner in [[stage_in]], constant Look &look [[buffer(0)]]) {
        float loose = loosened(look), t = look.time;
        // It shrinks a little while it comes apart.
        float2 p = in.point * 1.25 / (1.0 - 0.16 * loose);
        float r = length(p), edge = 0.90 + 0.055 * look.level, u = r / edge;
        float2 q = p / edge * (1.0 - 0.28 * (1.0 - min(u * u, 1.0)));
        float2 w = float2(noise(q * 1.1 + float2(0.0, t * 0.34)), noise(q * 1.1 + float2(5.2, -t * 0.29)));
        float f = clouds(q * 0.85 + w * 1.5 + float2(t * 0.10, -t * 0.16));
        float b = (f - 0.5) * 1.15 + 0.50 + q.y * 0.52 - look.level * 0.20 * (0.5 + w.x);

        float3 white = float3(0.985, 0.995, 1.0);
        float3 pale = mix(float3(0.74, 0.91, 1.0), float3(1.0, 0.85, 0.76), look.trouble);
        float3 middle = mix(float3(0.22, 0.64, 1.0), float3(1.0, 0.50, 0.36), look.trouble);
        float3 deep = mix(float3(0.0, 0.33, 0.96), float3(0.80, 0.20, 0.16), look.trouble);
        float3 c = mix(white, pale, smoothstep(0.0, 0.42, b));
        c = mix(c, middle, smoothstep(0.24, 0.72, b));
        c = mix(c, deep, smoothstep(0.56, 1.10, b));
        c = mix(c, float3(1.0, 0.87, 0.22), look.mark * smoothstep(0.16, 0.38, b) * (1.0 - smoothstep(0.55, 0.85, b)));
        c = mix(c, pale, 0.35 * smoothstep(0.80, 1.0, u));
        float3 grey = mix(mix(float3(0.80, 0.84, 0.88), float3(0.95, 0.96, 0.97), f), mix(float3(0.17, 0.22, 0.28), float3(0.27, 0.33, 0.40), f), look.dark);
        c = mix(c, grey, look.dim * 0.94);

        float soft = 3.2 / look.size;
        float solid = 1.0 - smoothstep(edge - soft, edge + soft, r);
        float glow = (1.0 - solid) * exp(-max(r - edge, 0.0) * 15.0) * 0.20 * (1.0 - look.dim) * (0.35 + look.level) * (1.0 - smoothstep(1.05, 1.24, r));
        float3 light = mix(mix(float3(0.45, 0.75, 1.0), float3(1.0, 0.56, 0.45), look.trouble), float3(1.0, 0.87, 0.30), look.mark);
        return float4(c * solid + light * glow, solid + glow) * pow(1.0 - loose, 1.5);
    }

    // MARK: The ring of dots

    struct Dot { float4 place [[position]]; float2 spot; float solid; };

    vertex Dot dotVertex(uint corner [[vertex_id]], uint i [[instance_id]], constant Look &look [[buffer(0)]]) {
        float flat = look.scatter, t = look.time;
        // Evenly spread over a ball, which then flattens and widens into a ring.
        float height = 1.0 - 2.0 * (float(i) + 0.5) / 560.0, across = sqrt(1.0 - height * height);
        float angle = float(i) * 2.399963, turned = angle + t * (0.9 + flat * 0.6);
        float wave = sin(height * 6.0 + t * 7.0) * 0.6 + sin(angle * 3.0 + t * 5.0) * 0.4;
        float swell = 1.0 + look.level * 0.05 + wave * look.level * 0.19 * (1.0 - flat);
        float spread = across * (1.0 - flat) + (0.78 + 0.34 * abs(height)) * flat;
        float x = sin(turned) * spread * swell, z = cos(turned) * spread;
        float y = (height * (1.0 - 0.72 * flat) * cos(0.32) - z * sin(0.32)) * swell;
        float near = (z + 1.0) / 2.0;
        float radius = 2.0 * (0.0032 + 0.0075 * max(near, 0.0) * (0.8 + 0.5 * look.level));

        float2 spot = float2(corner & 1 ? 1.0 : -1.0, corner & 2 ? 1.0 : -1.0);
        Dot out;
        out.place = float4(0.67 * float2(x, -y) + spot * radius * 1.3, 0.0, 1.0);
        out.spot = spot * 1.3;
        out.solid = min(0.16 + 0.84 * near * near, 1.0) * loosened(look);
        return out;
    }

    fragment float4 dotFragment(Dot in [[stage_in]], constant Look &look [[buffer(0)]]) {
        float3 blue = mix(float3(0.04, 0.36, 0.88), float3(0.42, 0.71, 1.0), look.dark);
        float solid = in.solid * (1.0 - smoothstep(0.75, 1.25, length(in.spot)));
        return float4(blue * solid, solid);
    }
    """
}

#Preview("Orb") {
    @Previewable @State var mood = OrbMotion.Mood.checking
    VStack {
        Orb(mood: mood)
        Picker("Mood", selection: $mood) {
            Text("Listen").tag(OrbMotion.Mood.listening)
            Text("Check").tag(OrbMotion.Mood.checking)
            Text("Code").tag(OrbMotion.Mood.seeing)
            Text("Off").tag(OrbMotion.Mood.off)
        }
        .pickerStyle(.segmented)
        .padding()
    }
}
