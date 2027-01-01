import AVFoundation
import Foundation
import LiveKit
import Synchronization
import UIKit
import os

/// The call with the voice service, over LiveKit. The only file that touches LiveKit.
///
/// The microphone goes there live. The voice service takes out noise and other voices, asks Tessera
/// and speaks the answer. What both sides tell each other is in Tessera's `docs/MOBILE-API.md`,
/// under "Live voice".
nonisolated final class LiveVoice: NSObject, RoomDelegate, @unchecked Sendable {
    /// What goes with a question.
    typealias Context = @Sendable (String) async -> LiveContext

    /// On LiveKit's free plan the voice service sleeps, and takes up to 20 seconds to wake.
    private static let patience: Duration = .seconds(25)
    /// How long the room may still be there after the voice service has left it.
    private static let farewell: Duration = .seconds(3)
    private static let log = Logger(subsystem: "in.brainbean.vision", category: "live")

    private let report: @Sendable (LiveTalk.Event) -> Void
    private let context: Context
    private let loudness = Loudness()
    private let room = Room()
    private let observers = OSAllocatedUnfairLock<[any NSObjectProtocol]>(uncheckedState: [])
    private let hasEnded = Mutex(false)
    private let isMuted = Mutex(false)

    /// 0 to 1, for the picture of the voice.
    var level: Double { loudness.level }

    init(context: @escaping Context, report: @escaping @Sendable (LiveTalk.Event) -> Void) {
        self.context = context
        self.report = report
        super.init()
    }

    /// The app sets up the phone's audio itself, see `AudioRoute`, because of the glasses. Until that
    /// is done LiveKit must not start any sound.
    private static let isPrepared: Void = {
        AudioManager.shared.audioSession.isAutomaticConfigurationEnabled = false
    }()

    // MARK: - Begin and end

    /// Joins the room, still without any sound.
    func join(_ pass: VoicePass) async throws {
        _ = Self.isPrepared
        try AudioManager.shared.setEngineAvailability(.none)
        room.add(delegate: self)
        // Before joining, so that nothing is missed.
        try await room.registerTextStreamHandler(for: "lk.transcription") { [weak self] reader, sender in
            try await self?.read(reader, from: sender)
        }
        try await room.registerRpcMethod("question_context") { [weak self] call in
            await self?.answer(call) ?? "{}"
        }
        try await room.connect(url: pass.url, token: pass.token)
    }

    /// Returns once sound is going out from the right microphone.
    func openMicrophone() async throws {
        guard await AVAudioApplication.requestRecordPermission() else {
            throw ConnectionProblem("Allow the microphone for Brainbean Lens in the iPhone's Settings.")
        }
        try AudioRoute.openForTalk()
        try await AudioRoute.waitUntilReadyToTalk()
        watchInterruptions()
        try AudioManager.shared.setEngineAvailability(.default)
        AudioManager.shared.add(localAudioRenderer: loudness)
        try await room.localParticipant.setMicrophone(enabled: true)
    }

    /// Returns once the voice service listens.
    func waitForService() async throws {
        let end = ContinuousClock.now + Self.patience
        while !isServiceListening {
            guard ContinuousClock.now < end, !hasEnded.withLock({ $0 }) else { throw ConnectionProblem("The voice service did not answer.") }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    private var isServiceListening: Bool {
        switch room.agentParticipant?.agentState {
        case .listening, .thinking, .speaking: true
        default: false
        }
    }

    /// - Parameter keepingAudio: Another call follows at once. The glasses should not change their
    ///   Bluetooth mode twice for that.
    func leave(keepingAudio: Bool = false) async {
        hasEnded.withLock { $0 = true }
        observers.withLockUnchecked { all in
            all.forEach(NotificationCenter.default.removeObserver)
            all = []
        }
        AudioManager.shared.remove(localAudioRenderer: loudness)
        await room.disconnect()
        try? AudioManager.shared.setEngineAvailability(.none)
        if !keepingAudio { AudioRoute.closeTalk() }
    }

    /// A phone call or Siri takes the sound away. That it is over is not always told, but then the
    /// wearer comes back to the app.
    private func watchInterruptions() {
        let center = NotificationCenter.default
        let isInterrupted = Mutex(false)
        for name in [AVAudioSession.interruptionNotification, UIApplication.didBecomeActiveNotification] {
            let observer = center.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                if type == AVAudioSession.InterruptionType.began.rawValue {
                    isInterrupted.withLock { $0 = true }
                    try? AudioManager.shared.setEngineAvailability(.none)
                } else if isInterrupted.withLock({ $0 }), self?.hasEnded.withLock({ $0 }) == false,
                          (try? AVAudioSession.sharedInstance().setActive(true)) != nil {
                    isInterrupted.withLock { $0 = false }
                    try? AudioManager.shared.setEngineAvailability(.default)
                }
            }
            observers.withLockUnchecked { $0.append(observer) }
        }
    }

    // MARK: - Tell the voice service

    /// Has something spoken that is no answer, such as the result of a scan.
    func say(_ text: String) { tell("say", ["text": text]) }

    /// Names on screen that are easily misheard.
    func expect(_ words: [String]) { tell("expect", ["words": words]) }

    /// Be quiet, and forget the open question.
    func hush() { tell("stop", [:]) }

    /// The answers still come as text.
    func setMuted(_ isMuted: Bool) {
        self.isMuted.withLock { $0 = isMuted }
        for publication in room.agentParticipant?.audioTracks ?? [] { setVolume(of: publication) }
    }

    private func setVolume(of publication: TrackPublication) {
        (publication.track as? RemoteAudioTrack)?.volume = isMuted.withLock { $0 } ? 0 : 1
    }

    func room(_: Room, participant _: RemoteParticipant, didSubscribeTrack publication: RemoteTrackPublication) {
        setVolume(of: publication)
    }

    private func tell(_ method: String, _ content: [String: Any]) {
        guard let service = room.agentParticipant?.identity, let payload = Self.json(content) else { return }
        Task { [room] in
            do {
                _ = try await room.localParticipant.performRpc(destinationIdentity: service, method: method, payload: payload)
            } catch {
                Self.log.notice("The voice service did not take \(method, privacy: .public)")
            }
        }
    }

    // MARK: - Hear from the voice service

    private func answer(_ call: RpcInvocationData) async -> String? {
        guard let asked = try? JSONDecoder().decode(Asked.self, from: Data(call.payload.utf8)) else { return nil }
        let context = await context(asked.question)
        if let answer = context.answer { return Self.json(["answer": answer]) }
        // The question waits for no more than this answer. The pictures follow.
        let service = call.callerIdentity
        Task { await send(context.pictures, for: asked.id, to: service) }
        return Self.json(["scan": context.scan.map { $0.sent as Any } ?? NSNull(), "pictures": context.pictures.count])
    }

    private struct Asked: Decodable {
        let id: String
        let question: String
    }

    private func send(_ pictures: [ChatQuestion.Picture], for question: String, to service: Participant.Identity) async {
        for picture in pictures {
            var attributes = ["question": question]
            if let time = picture.time { attributes["time"] = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), time) }
            let options = StreamByteOptions(
                topic: "question-pictures", attributes: attributes, destinationIdentities: [service], mimeType: "image/jpeg", name: "picture.jpg",
                // A JPEG gets no smaller.
                compress: false
            )
            do {
                try await room.localParticipant.sendBytes(picture.jpeg, options: options)
            } catch {
                Self.log.notice("A picture did not get through")
            }
        }
    }

    /// Each part comes as a stream of its own. The wearer's words come again and again until they
    /// are final. The answer grows while it is spoken.
    private func read(_ reader: TextStreamReader, from sender: Participant.Identity) async throws {
        let part = reader.info.attributes["lk.segment_id"] ?? reader.info.id
        let isWearer = sender == room.localParticipant.identity
        var text = ""
        for try await piece in reader {
            text += piece
            if !isWearer { report(.saying(text, part: part)) }
        }
        if isWearer { report(.hearing(text, part: part, isFinal: reader.info.attributes["lk.transcription_final"] == "true")) }
    }

    func room(_: Room, participant: Participant, didUpdateAttributes _: [String: String]) {
        guard participant.isAgent else { return }
        switch participant.agentState {
        case .speaking: report(.turn(.speaking))
        case .thinking: report(.turn(.working))
        case .listening: report(.turn(.listening))
        default: break
        }
    }

    func room(_: Room, participantDidDisconnect participant: RemoteParticipant) {
        guard participant.isAgent else { return }
        // It closes the room behind it, unless it has crashed.
        Task { [weak self] in
            try? await Task.sleep(for: Self.farewell)
            self?.end(.lost)
        }
    }

    func room(_: Room, didDisconnectWithError error: LiveKitError?) {
        end(error?.type == .roomDeleted || error?.type == .participantRemoved ? .closed : .lost)
    }

    /// Only once, and not after the app itself has left.
    private func end(_ ending: LiveTalk.Ending) {
        guard hasEnded.withLock({ hasEnded in
            defer { hasEnded = true }
            return !hasEnded
        }) else { return }
        report(.ended(ending))
    }

    private static func json(_ content: [String: Any]) -> String? {
        (try? JSONSerialization.data(withJSONObject: content)).map { String(decoding: $0, as: UTF8.self) }
    }
}

/// How loud the microphone is right now.
private nonisolated final class Loudness: NSObject, AudioRenderer, @unchecked Sendable {
    private let latest = Mutex(0.0)
    var level: Double { latest.withLock { $0 } }

    func render(pcmBuffer: AVAudioPCMBuffer) {
        let decibels = pcmBuffer.decibels
        latest.withLock { $0 = AudioRoute.level(of: decibels, after: $0) }
    }
}
