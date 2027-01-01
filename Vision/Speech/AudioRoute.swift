import AVFoundation
import Synchronization

/// The one place that sets up the phone's audio.
///
/// The glasses have two Bluetooth modes that cannot run together: full quality sound with no
/// microphone, and call quality sound with the microphone. The second is only used while the
/// wearer has the microphone on.
nonisolated enum AudioRoute {
    private static let isTalking = Mutex(false)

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
        guard !isTalking.withLock({ $0 }) else { return }
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? audio.setActive(true)
    }

    static func openForTalk() throws {
        let audio = AVAudioSession.sharedInstance()
        isTalking.withLock { $0 = true }
        do {
            // The mode for calls: it takes the app's own voice and the noise out of the microphone.
            try audio.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP, .defaultToSpeaker])
            try audio.setActive(true)
            if let glasses = audio.availableInputs?.first(where: { $0.portType == .bluetoothHFP }) {
                try audio.setPreferredInput(glasses)
            }
        } catch {
            closeTalk()
            throw error
        }
    }

    /// True once the microphone in use is the one that was asked for.
    static var isTalkReady: Bool {
        let audio = AVAudioSession.sharedInstance()
        let wantsGlasses = audio.availableInputs?.contains { $0.portType == .bluetoothHFP } ?? false
        return !wantsGlasses || audio.currentRoute.inputs.contains { $0.portType == .bluetoothHFP }
    }

    static func closeTalk() {
        isTalking.withLock { $0 = false }
        prepareToSpeak()
    }
}
