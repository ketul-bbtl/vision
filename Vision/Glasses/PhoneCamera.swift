import AVFoundation
import Synchronization

/// The iPhone's own back camera, for working without glasses. It gives the same upright 9:16
/// picture the glasses give, so nothing after it needs to know the difference.
///
/// `@unchecked` because the capture session is only ever touched on `queue`.
nonisolated final class PhoneCamera: NSObject, @unchecked Sendable {
    enum Event: Sendable {
        /// Another app or a call took the camera, or this app left the screen.
        case paused
        case resumed
        case failed(String)
    }

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "vision.phone.camera", qos: .userInitiated)
    private let frames = DispatchQueue(label: "vision.phone.frames", qos: .userInitiated)
    private let onFrame: @Sendable (CMSampleBuffer) -> Void
    private let onEvent: @Sendable (Event) -> Void
    private let isOn = Mutex(false)
    private var isReady = false
    private var observers: [any NSObjectProtocol] = []

    init(onFrame: @escaping @Sendable (CMSampleBuffer) -> Void, onEvent: @escaping @Sendable (Event) -> Void) {
        self.onFrame = onFrame
        self.onEvent = onEvent
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// The wearer said no earlier, so only the Settings app can change it.
    static var isDenied: Bool { AVCaptureDevice.authorizationStatus(for: .video) == .denied }

    func start() async throws {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            throw ConnectionProblem("Brainbean Lens needs the camera to read labels. Allow it in Settings.")
        }
        try Task.checkCancellation()
        isOn.withLock { $0 = true }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            queue.async { [self] in
                done.resume(with: Result {
                    try prepare()
                    // It may have been switched off again while this waited its turn.
                    if isOn.withLock({ $0 }) { session.startRunning() }
                })
            }
        }
    }

    /// No frame is passed on after this, even one already on its way.
    func stop() {
        isOn.withLock { $0 = false }
        queue.async { [self] in
            if !isOn.withLock({ $0 }) { session.stopRunning() }
        }
    }

    // MARK: - Setting up

    private func prepare() throws {
        guard !isReady else { return }
        // The first two switch to the close-up lens by themselves when a label is held near.
        let cameras = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInTripleCamera, .builtInDualWideCamera, .builtInWideAngleCamera],
            mediaType: .video, position: .back
        ).devices
        guard let camera = cameras.first else { throw ConnectionProblem("This device has no camera Brainbean Lens can use.") }

        let input = try AVCaptureDeviceInput(device: camera)
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: frames)

        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        session.outputs.forEach(session.removeOutput)
        // Small print needs the detail.
        session.sessionPreset = session.canSetSessionPreset(.hd1920x1080) ? .hd1920x1080 : .hd1280x720
        guard session.canAddInput(input), session.canAddOutput(output) else {
            session.commitConfiguration()
            throw ConnectionProblem("The camera is busy. Try again.")
        }
        session.addInput(input)
        session.addOutput(output)
        // The sensor lies on its side. Turn the picture upright.
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        session.commitConfiguration()

        try camera.lockForConfiguration()
        // These cameras begin at the widest lens. Begin at the ordinary one, as the Camera app does.
        if let ordinary = camera.virtualDeviceSwitchOverVideoZoomFactors.first, camera.deviceType != .builtInWideAngleCamera {
            camera.videoZoomFactor = min(CGFloat(truncating: ordinary), camera.activeFormat.videoMaxZoomFactor)
        }
        if camera.isFocusModeSupported(.continuousAutoFocus) { camera.focusMode = .continuousAutoFocus }
        camera.unlockForConfiguration()

        if observers.isEmpty { watch() }
        isReady = true
    }

    private func watch() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { [weak self] _ in
                self?.onEvent(.paused)
            },
            center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil) { [weak self] _ in
                self?.onEvent(.resumed)
            },
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] note in
                let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
                self?.recover(from: error?.code)
            },
        ]
    }

    private func recover(from code: AVError.Code?) {
        queue.async { [self] in
            guard isOn.withLock({ $0 }) else { return }
            // The phone restarted its camera service. Starting again is all it needs.
            if code == .mediaServicesWereReset {
                session.startRunning()
            } else {
                onEvent(.failed("The camera stopped. Try again."))
            }
        }
    }
}

nonisolated extension PhoneCamera: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        if isOn.withLock({ $0 }) { onFrame(sample) }
    }
}
