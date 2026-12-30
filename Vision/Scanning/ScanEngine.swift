import CoreGraphics
import CoreMedia
import Foundation
import OSLog
import Synchronization
import VideoToolbox
import Vision

/// A confirmed read, with the picture it came from.
nonisolated struct ConfirmedScan: Sendable {
    let sighting: Sighting
    let firstSeen: ContinuousClock.Instant
    /// The part of the frame around the code, and where that part sits in the frame.
    let photo: CGImage
    let photoBox: CGRect
}

/// Reads barcodes and invoice numbers from video, on the phone and off the main thread.
///
/// The quick lane checks every frame for a barcode, then for text it can read at a glance.
/// A barcode carries a check digit, so two matching reads are enough. An invoice number does
/// not, and quick reading gets about one in ten wrong while the head is moving (2025 becomes
/// 2026). So the quick lane only finds the number, and the careful lane has to read the same
/// spot before anything is looked up.
///
/// Each lane drops frames while it is busy, so both always work on what is in view now.
nonisolated final class ScanEngine: Sendable {
    enum Event: Sendable {
        case looking(Sighting?)
        case confirmed(ConfirmedScan)
    }

    private struct Frame: @unchecked Sendable {
        let pixels: CVPixelBuffer
        let time = ContinuousClock.now
    }

    private struct State {
        /// What to look for. `nil` while the scanner is off.
        var rules: ScanRules?
        var voter = ScanVoter()
        var isQuickBusy = false
        var isCarefulBusy = false
        var lastFullLook: ContinuousClock.Instant?
    }

    private static let fullLookInterval: Duration = .milliseconds(700)
    private static let log = Logger(subsystem: "in.brainbean.vision", category: "scan")

    private let quickLane = DispatchQueue(label: "vision.scan.quick", qos: .userInitiated)
    private let carefulLane = DispatchQueue(label: "vision.scan.careful", qos: .userInitiated)
    private let state = Mutex(State())
    private let onEvent: @Sendable (Event) -> Void

    init(onEvent: @escaping @Sendable (Event) -> Void) {
        self.onEvent = onEvent
    }

    /// Loads the recognition models, so the first label is read as fast as the tenth.
    func warmUp() {
        var blank: CVPixelBuffer?
        CVPixelBufferCreate(nil, 360, 640, kCVPixelFormatType_32BGRA, nil, &blank)
        guard let blank else { return }
        let frame = Frame(pixels: blank)
        let middle = CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
        quickLane.async {
            _ = Self.crop(frame.pixels, around: middle)
            _ = Self.barcode(in: frame.pixels)
            _ = Self.lines(in: frame.pixels, level: .fast)
        }
        carefulLane.async { _ = Self.lines(in: frame.pixels, level: .accurate, around: middle) }
    }

    func start(lookingFor rules: ScanRules) {
        state.withLock { state in
            state.voter = ScanVoter()
            state.rules = rules.findsSomething ? rules : nil
        }
    }

    func stop() {
        state.withLock { $0.rules = nil }
    }

    func submit(_ sample: CMSampleBuffer) {
        guard let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
        let wanted: ScanRules? = state.withLock { state in
            guard let rules = state.rules, !state.isQuickBusy else { return nil }
            state.isQuickBusy = true
            return rules
        }
        guard let wanted else { return }
        let frame = Frame(pixels: pixels)
        quickLane.async { [self] in
            look(at: frame, for: wanted)
            state.withLock { $0.isQuickBusy = false }
        }
    }

    // MARK: - Quick lane

    private func look(at frame: Frame, for rules: ScanRules) {
        if rules.barcodes, let sighting = Self.barcode(in: frame.pixels) {
            onEvent(.looking(sighting))
            vote(for: sighting, in: frame)
            return
        }
        guard let pattern = rules.invoices else { return onEvent(.looking(nil)) }
        // Text requests run one at a time inside Apple's framework. Waiting for the careful
        // lane here would hold up the next barcode.
        guard !state.withLock({ $0.isCarefulBusy }) else { return }

        let lines = Self.lines(in: frame.pixels, level: .fast)
        if let found = Self.invoiceNumber(in: lines, matching: pattern) {
            onEvent(.looking(found))
            let isAnswered = state.withLock { $0.voter.isAnswered(found.code, at: frame.time) }
            if !isAnswered { readCarefully(found, in: frame, matching: pattern) }
        } else {
            onEvent(.looking(nil))
            #if !targetEnvironment(simulator)
            // Takes seconds without a Neural Engine, so the simulator skips it.
            if !lines.isEmpty { readWholeFrame(frame, matching: pattern) }
            #endif
        }
    }

    // MARK: - Careful lane

    /// Reads one spot again, slowly. Both readers agreeing is enough to act on.
    private func readCarefully(_ found: Sighting, in frame: Frame, matching pattern: InvoicePattern) {
        onCarefulLane { [self] in
            let lines = Self.lines(in: frame.pixels, level: .accurate, around: found.box)
            guard let careful = Self.invoiceNumber(in: lines, matching: pattern) else { return }
            vote(for: Sighting(code: careful.code, box: found.box), votes: careful.code == found.code ? 2 : 1, in: frame)
        }
    }

    /// For print too small or faint for the quick lane.
    private func readWholeFrame(_ frame: Frame, matching pattern: InvoicePattern) {
        let isDue = state.withLock { state in
            if let last = state.lastFullLook, frame.time - last < Self.fullLookInterval { return false }
            state.lastFullLook = frame.time
            return true
        }
        guard isDue else { return }
        onCarefulLane { [self] in
            guard let found = Self.invoiceNumber(in: Self.lines(in: frame.pixels, level: .accurate), matching: pattern) else { return }
            onEvent(.looking(found))
            vote(for: found, in: frame)
        }
    }

    private func onCarefulLane(_ work: @escaping @Sendable () -> Void) {
        let isFree = state.withLock { state in
            defer { state.isCarefulBusy = true }
            return !state.isCarefulBusy
        }
        guard isFree else { return }
        carefulLane.async { [self] in
            work()
            state.withLock { $0.isCarefulBusy = false }
        }
    }

    // MARK: - Confirming

    private func vote(for sighting: Sighting, votes: Int = 1, in frame: Frame) {
        guard let firstSeen = state.withLock({ $0.voter.see(sighting.code, votes: votes, at: frame.time) }) else { return }
        guard let (photo, box) = Self.crop(frame.pixels, around: sighting.box) else {
            Self.log.error("Could not crop the photo for a confirmed code")
            return
        }
        onEvent(.confirmed(ConfirmedScan(sighting: sighting, firstSeen: firstSeen, photo: photo, photoBox: box)))
    }

    // MARK: - Reading

    static func barcode(in pixels: CVPixelBuffer) -> Sighting? {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.ean13, .ean8, .upce, .code128, .code39, .itf14, .qr]
        #if targetEnvironment(simulator)
        // Newer revisions need a GPU that the simulator does not offer.
        request.revision = 1
        #endif
        guard perform(request, on: pixels) else { return nil }
        // One barcode can come back as several slices. Join them to cover the whole code.
        var boxes: [String: CGRect] = [:]
        for result in request.results ?? [] {
            guard let value = result.payloadStringValue, ScanCode.barcode(value).canBeLookedUp else { continue }
            let box = flip(result.boundingBox)
            boxes[value] = boxes[value]?.union(box) ?? box
        }
        // With several codes in view, take the one nearest the middle: it is what the wearer faces.
        return boxes
            .min { distanceFromMiddle($0.value) < distanceFromMiddle($1.value) }
            .map { Sighting(code: .barcode($0.key), box: $0.value) }
    }

    /// `area` limits reading to one spot, with a margin. It only narrows the search, so the
    /// boxes that come back are relative to that spot.
    static func lines(in pixels: CVPixelBuffer, level: VNRequestTextRecognitionLevel, around area: CGRect? = nil) -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        request.usesLanguageCorrection = false
        if let area {
            request.regionOfInterest = flip(area.insetBy(dx: -0.04, dy: -0.015)).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        guard perform(request, on: pixels) else { return [] }
        return request.results ?? []
    }

    static func invoiceNumber(in lines: [VNRecognizedTextObservation], matching pattern: InvoicePattern) -> Sighting? {
        for line in lines {
            guard let candidate = line.topCandidates(1).first,
                  let found = pattern.find(in: candidate.string), ScanCode.invoice(found.value).canBeLookedUp else { continue }
            let box = (try? candidate.boundingBox(for: found.range))?.boundingBox ?? line.boundingBox
            return Sighting(code: .invoice(found.value), box: flip(box))
        }
        return nil
    }

    private static func perform(_ request: VNRequest, on pixels: CVPixelBuffer) -> Bool {
        do {
            try VNImageRequestHandler(cvPixelBuffer: pixels).perform([request])
            return true
        } catch {
            log.error("\(type(of: request)) failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Vision measures from the bottom left. The rest of the app measures from the top left.
    private static func flip(_ box: CGRect) -> CGRect {
        CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
    }

    private static func distanceFromMiddle(_ box: CGRect) -> CGFloat {
        hypot(box.midX - 0.5, box.midY - 0.5)
    }

    // MARK: - Photo

    private static func crop(_ pixels: CVPixelBuffer, around box: CGRect) -> (CGImage, CGRect)? {
        var converted: CGImage?
        VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &converted)
        guard let frame = converted else { return nil }
        let size = CGSize(width: frame.width, height: frame.height)
        let side = min(max(box.width * size.width, box.height * size.height) * 1.25, size.width).rounded()
        let x = min(max(box.midX * size.width - side / 2, 0), size.width - side).rounded()
        let y = min(max(box.midY * size.height - side / 2, 0), size.height - side).rounded()
        guard let part = frame.cropping(to: CGRect(x: x, y: y, width: side, height: side)) else { return nil }

        // A cropped image keeps the whole frame in memory. Draw it small, since scans are kept all day.
        let edge = Int(min(side, 420))
        guard let canvas = CGContext(data: nil, width: edge, height: edge, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        canvas.interpolationQuality = .high
        canvas.draw(part, in: CGRect(x: 0, y: 0, width: edge, height: edge))
        guard let photo = canvas.makeImage() else { return nil }
        return (photo, CGRect(x: x / size.width, y: y / size.height, width: side / size.width, height: side / size.height))
    }
}
