import AVFoundation
import CoreImage
import SwiftUI
import Synchronization

/// Draws glasses video straight from its buffers, so new frames never redraw the interface.
nonisolated final class VideoOutput: Sendable {
    @MainActor fileprivate let layer = AVSampleBufferDisplayLayer()

    private struct Sample: @unchecked Sendable { let buffer: CMSampleBuffer }

    private let latest = Mutex<Sample?>(nil)

    @MainActor init() {
        layer.videoGravity = .resizeAspectFill
    }

    func show(_ buffer: CMSampleBuffer) {
        let sample = Sample(buffer: buffer)
        latest.withLock { $0 = sample }
        DispatchQueue.main.async { [self] in
            let renderer = layer.sampleBufferRenderer
            if renderer.status == .failed { renderer.flush() }
            guard renderer.isReadyForMoreMediaData else { return }
            Self.showAtOnce(sample.buffer)
            renderer.enqueue(sample.buffer)
        }
    }

    /// The newest frame as a JPEG, for a question about what is in view. Takes a few hundredths
    /// of a second, so it stays off the main thread.
    @concurrent func picture() async -> Data? {
        guard let pixels = latest.withLock({ $0 }).flatMap({ CMSampleBufferGetImageBuffer($0.buffer) }) else { return nil }
        return Self.jpeg(of: CIImage(cvPixelBuffer: pixels))
    }

    static func jpeg(of image: CIImage) -> Data? {
        // Larger than this only costs time and money.
        let scale = min(1, 1280 / max(image.extent.width, image.extent.height))
        return CIContext().jpegRepresentation(
            of: image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)),
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.7]
        )
    }

    /// Forgets the last frame once the camera is off, so no old picture is ever sent.
    func clear() {
        latest.withLock { $0 = nil }
    }

    @MainActor private static func showAtOnce(_ buffer: CMSampleBuffer) {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: true) as? [NSMutableDictionary] else { return }
        attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
    }
}

struct GlassesVideo: UIViewRepresentable {
    let output: VideoOutput

    func makeUIView(context: Context) -> VideoView { VideoView(video: output.layer) }
    func updateUIView(_ view: VideoView, context: Context) {}

    final class VideoView: UIView {
        private let video: CALayer

        init(video: CALayer) {
            self.video = video
            super.init(frame: .zero)
            clipsToBounds = true
            layer.addSublayer(video)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            // Follow the interface's own animation instead of adding a second one.
            let animation = layer.animation(forKey: "bounds.size")
            CATransaction.begin()
            if let animation {
                CATransaction.setAnimationDuration(animation.duration)
                CATransaction.setAnimationTimingFunction(animation.timingFunction)
            } else {
                CATransaction.setDisableActions(true)
            }
            video.frame = bounds
            CATransaction.commit()
        }
    }
}
