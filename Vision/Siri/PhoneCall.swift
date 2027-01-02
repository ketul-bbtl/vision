import AVFAudio
import CallKit
import Synchronization
import UIKit

/// Lens rings like a phone call, and the wearer answers on the glasses. The only file that touches CallKit.
///
/// While the iPhone is locked, iOS does not let an app turn the microphone on by itself. Answering a call
/// does. No other phone is on the line: the conversation is the same as in the app.
nonisolated final class PhoneCall: NSObject, CXProviderDelegate, @unchecked Sendable {
    enum Event: Sendable {
        case answered
        /// iOS has turned the sound on, so the microphone can open.
        case hasSound
        /// The wearer has hung up or declined, or iOS has ended the call.
        case ended
    }

    private struct Line {
        let id: UUID
        var isAnswered = false
    }

    private let line = Mutex<Line?>(nil)
    private let provider: CXProvider
    private let report: @Sendable (Event) -> Void

    var isAnswered: Bool { line.withLock { $0?.isAnswered ?? false } }
    private var isBusy: Bool { line.withLock { $0 != nil } }

    init(report: @escaping @Sendable (Event) -> Void) {
        self.report = report
        let settings = CXProviderConfiguration()
        settings.supportsVideo = false
        settings.maximumCallGroups = 1
        settings.maximumCallsPerCallGroup = 1
        settings.supportedHandleTypes = [.generic]
        // Nobody can be called back from there.
        settings.includesCallsInRecents = false
        provider = CXProvider(configuration: settings)
        super.init()
        provider.setDelegate(self, queue: nil)
    }

    /// Returns once the iPhone rings.
    func ring() async throws {
        let id = UUID()
        let isFree = line.withLock { line in
            guard line == nil else { return false }
            line = Line(id: id)
            return true
        }
        guard isFree else { throw SiriProblem("Brainbean Lens is already calling you.") }

        let caller = CXCallUpdate()
        caller.remoteHandle = CXHandle(type: .generic, value: "Claude")
        caller.localizedCallerName = "Claude"
        caller.hasVideo = false
        caller.supportsHolding = false
        caller.supportsGrouping = false
        caller.supportsUngrouping = false
        caller.supportsDTMF = false
        do {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
                provider.reportNewIncomingCall(with: id, update: caller) { error in
                    if let error { done.resume(throwing: error) } else { done.resume() }
                }
            }
        } catch {
            line.withLock { $0 = nil }
            let error = error as NSError
            SiriLog.note("iOS did not let it ring: \(error.domain) \(error.code)")
            throw SiriProblem(Self.explain(error))
        }
    }

    /// Ends the call from the app's side. Does nothing when there is none.
    func finish(_ reason: CXCallEndedReason = .remoteEnded) {
        guard let old = take() else { return }
        provider.reportCall(with: old.id, endedAt: nil, reason: reason)
        AudioRoute.endCall()
    }

    private func take() -> Line? {
        line.withLock { line in
            defer { line = nil }
            return line
        }
    }

    private static func explain(_ error: NSError) -> String {
        // See CXErrorCodeIncomingCallError.
        switch (error.domain, error.code) {
        case (CXErrorDomainIncomingCall, 1): "This version of Brainbean Lens is not allowed to ring."
        case (CXErrorDomainIncomingCall, 3): "A Focus is on, so Brainbean Lens cannot ring. Allow it in the Focus settings."
        default: "Brainbean Lens could not ring. Open the app instead."
        }
    }

    // MARK: - What the wearer and iOS do

    func provider(_: CXProvider, perform action: CXAnswerCallAction) {
        let isOurs = line.withLock { line in
            guard line?.id == action.callUUID else { return false }
            line?.isAnswered = true
            return true
        }
        guard isOurs else { return action.fail() }
        // Before `fulfill`, because iOS then turns the sound on the way it is set up here.
        AudioRoute.beginCall()
        action.fulfill()
        report(.answered)
    }

    func provider(_: CXProvider, perform action: CXEndCallAction) {
        action.fulfill()
        guard take() != nil else { return }
        AudioRoute.endCall()
        report(.ended)
    }

    func provider(_: CXProvider, perform action: CXSetMutedCallAction) {
        // Better no mute button than one that leaves the microphone on.
        action.fail()
    }

    func provider(_: CXProvider, didActivate _: AVAudioSession) { report(.hasSound) }

    func provider(_: CXProvider, didDeactivate _: AVAudioSession) {
        if !isBusy { AudioRoute.endCall() }
    }

    func providerDidReset(_: CXProvider) {
        guard take() != nil else { return }
        AudioRoute.endCall()
        report(.ended)
    }
}

/// Keeps the app running for up to about half a minute after it has left the screen.
final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
