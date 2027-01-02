import AVFoundation
import Synchronization

/// The one place that sets up the phone's audio.
///
/// The glasses have two Bluetooth modes that cannot run together: full quality sound with no
/// microphone, and call quality sound with the microphone. The second is only used while the
/// wearer has the microphone on.
nonisolated enum AudioRoute {
    private struct State {
        var isTalking = false
        /// iOS turns the sound on and off during a phone call, see `PhoneCall`.
        var isInCall = false
        /// The microphone was opened during that call. iOS also takes the sound back after it.
        var talksInCall = false
    }

    private static let state = Mutex(State())

    static var isOpenForTalk: Bool { state.withLock { $0.isTalking } }
    static var isInCall: Bool { state.withLock { $0.isInCall } }

    /// True when sound is going to Bluetooth, which here means the glasses.
    static var isOnBluetooth: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains($0.portType) }
    }

    /// True when the sound goes straight to the wearer's ears, so that hardly any of it comes back.
    static var isAtTheEar: Bool {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        return !outputs.isEmpty && outputs.allSatisfy { [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .headphones].contains($0.portType) }
    }

    static func prepareToSpeak() {
        guard !state.withLock({ $0.isTalking || $0.isInCall }) else { return }
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? audio.setActive(true)
    }

    static func openForTalk() throws {
        let audio = AVAudioSession.sharedInstance()
        state.withLock {
            $0.isTalking = true
            $0.talksInCall = $0.isInCall
        }
        do {
            try setUpTalk()
            try audio.setActive(true)
            if let glasses = audio.availableInputs?.first(where: { $0.portType == .bluetoothHFP }) {
                try audio.setPreferredInput(glasses)
            }
        } catch {
            closeTalk()
            throw error
        }
    }

    /// The mode for calls: it takes the app's own voice and the noise out of the microphone.
    private static func setUpTalk() throws {
        try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP, .defaultToSpeaker])
    }

    /// Someone has answered. iOS turns the sound on a moment later.
    static func beginCall() {
        state.withLock { $0.isInCall = true }
        try? setUpTalk()
    }

    static func endCall() { state.withLock { $0.isInCall = false } }

    /// True once the microphone in use is the one that was asked for.
    static var isTalkReady: Bool {
        let audio = AVAudioSession.sharedInstance()
        let wantsGlasses = audio.availableInputs?.contains { $0.portType == .bluetoothHFP } ?? false
        return !wantsGlasses || audio.currentRoute.inputs.contains { $0.portType == .bluetoothHFP }
    }

    /// Returns once the microphone that was asked for is there. The glasses take a moment to switch
    /// their Bluetooth mode.
    static func waitUntilReadyToTalk() async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while !isTalkReady {
            guard ContinuousClock.now < deadline else {
                throw ConnectionProblem("The glasses microphone did not start. Try again.")
            }
            try await Task.sleep(for: .milliseconds(80))
        }
    }

    /// 0 for a quiet room to 1 for a clear voice. It falls slowly.
    static func level(of decibels: Double, after last: Double) -> Double { max(min(max((decibels + 50) / 35, 0), 1), last * 0.8) }

    static func closeTalk() {
        let wasInCall = state.withLock { state in
            defer { (state.isTalking, state.talksInCall) = (false, false) }
            return state.talksInCall
        }
        // Also when the call has just ended: nothing is left to say then, and the iPhone may be locked.
        if !wasInCall { prepareToSpeak() }
    }
}
