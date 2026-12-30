import AVFoundation
import CoreImage
import SwiftUI
import Synchronization

/// Draws glasses video straight from its buffers, so new frames never redraw the interface.
nonisolated final class VideoOutput: Sendable {
    @MainActor fileprivate let layer = AVSampleBufferDisplayLayer()

    private struct Sample: @unchecked Sendable { let buffer: CMSampleBuffer }

    /// The last seconds as small pictures, for a question about something that just happened.
    private struct Stills {
        var isKeeping = false
        var pictures: [(jpeg: Data, time: ContinuousClock.Instant)] = []
        var last: ContinuousClock.Instant?
        var isBusy = false
        /// Goes up when everything is forgotten, so a picture still being made is not kept.
        var round = 0
    }

    private static let stillCount = 8
    private static let stillInterval: Duration = .seconds(1)
    /// Tessera takes at most 1,536 KB for one picture.
    private static let largestPicture = 1_400_000
    private static let context = CIContext()

    private let latest = Mutex<Sample?>(nil)
    private let stills = Mutex(Stills())
    private let stillQueue = DispatchQueue(label: "vision.stills", qos: .utility)
    private let start = ContinuousClock.now

    @MainActor init() {
        layer.videoGravity = .resizeAspectFill
    }

    func show(_ buffer: CMSampleBuffer) {
        let sample = Sample(buffer: buffer)
        latest.withLock { $0 = sample }
        keepStill(sample)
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

    /// Larger than `side` only costs time and money.
    static func jpeg(of image: CIImage, side: CGFloat = 1280) -> Data? {
        let scale = min(1, side / max(image.extent.width, image.extent.height))
        // The camera's notes about the picture stay on the phone. They could hold a place.
        let plain = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)).settingProperties([:])
        for quality in [0.7, 0.4, 0.2] {
            let data = context.jpegRepresentation(
                of: plain,
                colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality]
            )
            guard let data, data.count > largestPicture else { return data }
        }
        return nil
    }

    // MARK: - The last seconds

    /// Only while questions can be asked, so no pictures pile up that nobody will use.
    func keepStills(_ isKeeping: Bool) {
        stills.withLock { stills in
            guard stills.isKeeping != isKeeping else { return }
            stills = Stills(isKeeping: isKeeping, round: stills.round + 1)
        }
    }

    /// The last few seconds, oldest first, each with its time.
    func recentStills() -> [ChatQuestion.Picture] {
        let now = ContinuousClock.now
        return stills.withLock(\.pictures)
            .filter { now - $0.time < Self.stillInterval * Double(Self.stillCount + 2) }
            .map { ChatQuestion.Picture(jpeg: $0.jpeg, time: ($0.time - start) / .seconds(1)) }
    }

    /// Keeps finished pictures rather than the camera's own buffers, because holding those can stop
    /// the video.
    private func keepStill(_ sample: Sample) {
        let now = ContinuousClock.now
        let round: Int? = stills.withLock { stills in
            guard stills.isKeeping, !stills.isBusy, stills.last.map({ now - $0 >= Self.stillInterval }) ?? true else { return nil }
            stills.isBusy = true
            stills.last = now
            return stills.round
        }
        guard let round else { return }
        stillQueue.async { [self] in
            let jpeg = CMSampleBufferGetImageBuffer(sample.buffer).flatMap { Self.jpeg(of: CIImage(cvPixelBuffer: $0), side: 960) }
            stills.withLock { stills in
                guard stills.round == round else { return }
                stills.isBusy = false
                if let jpeg { stills.pictures = (stills.pictures + [(jpeg, now)]).suffix(Self.stillCount) }
            }
        }
    }

    /// Forgets every picture once the camera is off, so no old one is ever sent.
    func clear() {
        latest.withLock { $0 = nil }
        stills.withLock { $0 = Stills(isKeeping: $0.isKeeping, round: $0.round + 1) }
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
