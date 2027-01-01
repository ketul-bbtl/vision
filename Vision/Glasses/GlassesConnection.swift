import CoreMedia
import Foundation
import MWDATCamera
import MWDATCore
import Observation
import Synchronization

/// Owns the link to the glasses: registration, the device session and the camera stream. Without
/// glasses, the phone's own camera can take their place.
/// Everything above this type only sees `phase`, `problem` and video frames.
@Observable
final class GlassesConnection {
    enum Phase: Equatable {
        case idle
        case connecting(String)
        case live
        case paused
    }

    enum Source {
        case glasses
        case phone
    }

    private(set) var phase: Phase = .idle
    /// What the picture comes from, or was last asked to come from.
    private(set) var source: Source = .glasses
    private(set) var problem: String?
    private(set) var name = "Glasses"
    /// What the wearer asked for. The link to the glasses stays open while the camera is off.
    private(set) var isCameraOn = false
    /// False from the moment the camera is switched off until a new picture is on its way.
    private(set) var hasPicture = false
    /// Why the phone's camera could not be switched on. The conversation goes on without it.
    private(set) var cameraProblem: String?

    @ObservationIgnored private let onFrame: @Sendable (CMSampleBuffer) -> Void
    @ObservationIgnored private var connectTask: Task<Void, Never>?
    @ObservationIgnored private var session: DeviceSession?
    @ObservationIgnored private var camera: Camera?
    /// Set only while the phone's camera stands in for the glasses.
    @ObservationIgnored private var phone: PhoneCamera?
    /// The camera that was switched off last. A new one cannot start until it has let go.
    @ObservationIgnored private var closing: Camera?
    @ObservationIgnored private var switchTask: Task<Void, Never>?
    /// The camera is down for a moment while something else needs the glasses.
    @ObservationIgnored private var isHeld = false
    /// Called when the connection is lost, not when the wearer ends it.
    @ObservationIgnored var onLost: () -> Void = {}
    @ObservationIgnored private var watchers: [Task<Void, Never>] = []
    @ObservationIgnored private let tokens = ListenerTokenBag()

    init(onFrame: @escaping @Sendable (CMSampleBuffer) -> Void) {
        self.onFrame = onFrame
    }

    // MARK: - Connect and disconnect

    /// `beforeCamera` runs once the glasses are linked, before any video flows. Without `withCamera` the
    /// camera stays off until `setCamera` switches it on.
    func connect(to source: Source, withCamera: Bool, beforeCamera: @escaping () async -> Void) {
        guard connectTask == nil, session == nil, phone == nil else { return }
        problem = nil
        cameraProblem = nil
        isCameraOn = withCamera
        hasPicture = withCamera
        self.source = source
        connectTask = Task {
            do {
                switch source {
                case .glasses: try await openSession(beforeCamera: beforeCamera)
                case .phone: try await openPhone(beforeCamera: beforeCamera)
                }
            } catch is CancellationError {
                tearDown()
            } catch {
                fail(Self.explain(error))
            }
            connectTask = nil
        }
    }

    func disconnect() {
        connectTask?.cancel()
        tearDown()
    }

    /// A stopped stream cannot be started again, so switching on means adding a new camera to
    /// the session that is already open.
    func setCamera(on: Bool) {
        guard phase == .live || phase == .paused, on != isCameraOn else { return }
        cameraProblem = nil
        if let phone {
            isCameraOn = on
            phase = .live
            return switchPhone(phone, on: on)
        }
        guard let session else { return }
        isCameraOn = on
        phase = .live
        guard !isHeld else { return }
        if on { reopenCamera(in: session) } else { closeCamera() }
    }

    /// Opening the glasses microphone while video is flowing can leave it silent, so the camera
    /// stops for the moment it takes.
    func withoutCamera(_ work: () async throws -> Void) async throws {
        guard let session, isCameraOn, !isHeld else { return try await work() }
        isHeld = true
        closeCamera()
        defer {
            isHeld = false
            if isCameraOn, self.session === session { reopenCamera(in: session) }
        }
        try await work()
    }

    private func closeCamera() {
        switchTask?.cancel()
        hasPicture = false
        tokens.clear()
        if let camera {
            camera.stop()
            closing = camera
        }
        camera = nil
    }

    private func reopenCamera(in session: DeviceSession) {
        switchTask?.cancel()
        switchTask = Task {
            do {
                try await wait(upTo: .seconds(10), else: "The glasses camera is busy. Try again.") {
                    closing.map { $0.state == .stopped } ?? true
                }
                closing = nil
                try await startCamera(in: session)
                hasPicture = true
            } catch is CancellationError {
                // Switched off again, or the session ended.
            } catch {
                fail(Self.explain(error))
            }
        }
    }

    /// Meta AI returns to the app through a link after registration or a permission request.
    func handle(_ url: URL) {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        guard query?.contains(where: { $0.name == "metaWearablesAction" }) == true else { return }
        Task {
            do {
                _ = try await Wearables.shared.handleUrl(url)
            } catch {
                fail(Self.explain(error))
            }
        }
    }

    private func openSession(beforeCamera: () async -> Void) async throws {
        let wearables = Wearables.shared

        if wearables.registrationState != .registered {
            phase = .connecting("Approve Brainbean Lens in the Meta AI app")
            try await wearables.startRegistration()
            try await wait(upTo: .seconds(120), else: "Meta AI did not approve the connection. Try again.") {
                wearables.registrationState == .registered
            }
        }

        name = "Glasses"
        phase = .connecting("Looking for your glasses")
        let selector = AutoDeviceSelector(wearables: wearables)
        do {
            try await wait(upTo: .seconds(20), else: "") { selector.activeDevice != nil }
        } catch let problem as ConnectionProblem {
            throw problem.errorDescription?.isEmpty == true ? ConnectionProblem(Self.whyNoGlasses(in: wearables)) : problem
        }
        if let id = selector.activeDevice, let device = wearables.deviceForIdentifier(id) {
            name = device.nameOrId()
        }

        phase = .connecting("Starting the camera")
        let session = try wearables.createSession(deviceSelector: selector)
        self.session = session
        watch(session)
        try session.start()
        try await wait(upTo: .seconds(20), else: "The glasses did not respond. Try again.") {
            session.state == .started
        }

        if try await wearables.checkPermissionStatus(.camera) != .granted {
            phase = .connecting("Allow the camera in the Meta AI app")
            guard try await wearables.requestPermission(.camera) == .granted else {
                throw ConnectionProblem("Brainbean Lens needs the glasses camera to read labels. Allow it in the Meta AI app.")
            }
        }

        await beforeCamera()
        try Task.checkCancellation()
        if isCameraOn {
            phase = .connecting("Starting the camera")
            try await startCamera(in: session)
        }
        phase = .live
    }

    /// Returns once the first picture has arrived.
    private func startCamera(in session: DeviceSession) async throws {
        // Full size with fewer frames: small print needs detail more than smooth motion.
        let settings = StreamConfiguration(videoCodec: .raw, resolution: .high, frameRate: 15)
        guard let camera = try session.addCamera(config: settings) else {
            throw ConnectionProblem("The glasses camera is busy. Try again.")
        }
        self.camera = camera
        let picture = FirstPicture()
        watch(camera.stream, picture: picture)
        camera.stream.start()
        try await wait(upTo: .seconds(20), else: "No picture from the glasses. Try again.") {
            camera.stream.state == .streaming && picture.hasArrived
        }
    }

    // MARK: - The phone's camera

    private func openPhone(beforeCamera: () async -> Void) async throws {
        name = "iPhone camera"
        phase = .connecting(isCameraOn ? "Starting the camera" : "Getting ready")
        await beforeCamera()
        try Task.checkCancellation()
        let picture = FirstPicture()
        let phone = PhoneCamera { [onFrame] frame in
            onFrame(frame)
            picture.arrived()
        } onEvent: { [weak self] event in
            Task { @MainActor in self?.phoneChanged(event) }
        }
        self.phone = phone
        if isCameraOn {
            try await phone.start()
            try await wait(upTo: .seconds(10), else: "No picture from the camera. Try again.") { picture.hasArrived }
        }
        phase = .live
    }

    private func switchPhone(_ phone: PhoneCamera, on: Bool) {
        switchTask?.cancel()
        hasPicture = false
        guard on else { return phone.stop() }
        switchTask = Task {
            do {
                try await phone.start()
                try Task.checkCancellation()
                hasPicture = true
            } catch is CancellationError {
                // Switched off again, or the session ended.
            } catch {
                isCameraOn = false
                cameraProblem = error.localizedDescription
            }
        }
    }

    private func phoneChanged(_ event: PhoneCamera.Event) {
        guard phone != nil else { return }
        switch event {
        case .paused where phase == .live && isCameraOn: phase = .paused
        case .resumed where phase == .paused: phase = .live
        case .failed(let message): fail(message)
        default: break
        }
    }

    // MARK: - Watching for changes

    private func watch(_ session: DeviceSession) {
        let states = session.stateStream()
        let errors = session.errorStream()
        watchers.append(Task { [weak self] in
            for await state in states {
                guard let self else { return }
                if state == .stopped, self.session != nil, connectTask == nil {
                    fail("The glasses disconnected.")
                    return
                }
            }
        })
        watchers.append(Task { [weak self] in
            for await error in errors {
                // This one is a compatibility notice. The session carries on.
                if error == .dwaOutOfStuRange { continue }
                self?.fail(Self.explain(error))
            }
        })
    }

    private func watch(_ stream: MWDATCamera.Stream, picture: FirstPicture) {
        let onFrame = onFrame
        stream.videoFramePublisher.listen { frame in
            onFrame(frame.sampleBuffer)
            picture.arrived()
        }.store(in: tokens)
        stream.statePublisher.listen { [weak self] state in
            Task { @MainActor in self?.streamChanged(to: state) }
        }.store(in: tokens)
        stream.errorPublisher.listen { [weak self] error in
            Task { @MainActor in self?.fail(Self.explain(error)) }
        }.store(in: tokens)
    }

    private func streamChanged(to state: StreamState) {
        switch state {
        case .paused where phase == .live && isCameraOn: phase = .paused
        case .streaming where phase == .paused: phase = .live
        default: break
        }
    }

    // MARK: - Helpers

    private func wait(upTo limit: Duration, else message: String, until ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + limit
        while !ready() {
            if let problem { throw ConnectionProblem(problem) }
            if ContinuousClock.now > deadline { throw ConnectionProblem(message) }
            try await Task.sleep(for: .milliseconds(60))
        }
    }

    private func fail(_ message: String) {
        problem = message
        tearDown()
        onLost()
    }

    /// Says what the wearer can do about it, where Meta's own message does not.
    private static func explain(_ error: any Error) -> String {
        switch error {
        case RegistrationError.metaAINotInstalled, PermissionError.metaAINotInstalled:
            "Install the Meta AI app on this iPhone and pair your glasses in it first."
        case RegistrationError.configurationInvalid:
            "Meta did not accept this app. Check that Developer Mode is on in the Meta AI app."
        case RegistrationError.networkUnavailable:
            "Connect the phone to the internet to approve Brainbean Lens, then try again."
        case PermissionError.noDevice, PermissionError.noDeviceWithConnection, PermissionError.connectionError:
            "The phone lost the glasses. Put them on, keep them close and try again."
        case DeviceSessionError.datAppOnTheGlassesUpdateRequired:
            "Your glasses need an update. Open the Meta AI app to install it."
        case DeviceSessionError.batteryCritical, DeviceSessionError.peakPowerShutdown:
            "The glasses battery is too low. Charge them and try again."
        case DeviceSessionError.thermalCritical, DeviceSessionError.thermalEmergency:
            "The glasses are too hot. Let them cool down and try again."
        default:
            error.localizedDescription
        }
    }

    private static func whyNoGlasses(in wearables: any WearablesInterface) -> String {
        let known = wearables.devices.compactMap(wearables.deviceForIdentifier)
        if known.isEmpty { return "No glasses found. Pair them in the Meta AI app and turn on Developer Mode there." }
        if known.contains(where: { $0.compatibility() == .deviceUpdateRequired }) {
            return "Your glasses need an update. Open the Meta AI app to install it."
        }
        return "\(known[0].nameOrId()) is not connected. Open the glasses, put them on and try again."
    }

    private func tearDown() {
        switchTask?.cancel()
        tokens.clear()
        watchers.forEach { $0.cancel() }
        watchers = []
        camera?.stop()
        camera = nil
        phone?.stop()
        phone = nil
        let old = session
        session = nil
        old?.stop()
        isCameraOn = false
        hasPicture = false
        cameraProblem = nil
        closing = nil
        phase = .idle
    }
}

/// Lets the app switch to the live screen with a picture already on it.
nonisolated private final class FirstPicture: Sendable {
    private let state = Atomic(false)
    var hasArrived: Bool { state.load(ordering: .relaxed) }
    func arrived() { state.store(true, ordering: .relaxed) }
}

struct ConnectionProblem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
