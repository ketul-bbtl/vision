import AVFAudio
import Foundation
import Speech
import os

/// What has to be true before Siri can start a conversation. A locked iPhone can ask for nothing.
nonisolated enum HandsFree {
    /// What Siri tells the wearer to do first, or `nil` when all is ready.
    static func problem(isSignedIn: Bool, isClaudeReady: Bool, mayListen: Bool, mayRecognise: Bool) -> String? {
        if !isSignedIn { return "Open Brainbean Lens and sign in first." }
        if !isClaudeReady { return "Open Brainbean Lens and turn on Claude first." }
        if !mayListen { return "Open Brainbean Lens and turn the microphone on once, so the iPhone can ask for it." }
        if !mayRecognise { return "Open Brainbean Lens, choose This iPhone only, and turn the microphone on once." }
        return nil
    }

    @MainActor static func problem(for session: Session) -> String? {
        problem(
            isSignedIn: session.user != nil,
            isClaudeReady: session.isClaudeReady,
            mayListen: AVAudioApplication.shared.recordPermission == .granted,
            // LiveKit understands the words itself.
            mayRecognise: session.offersLiveVoice && session.usesLiveVoice == true || SFSpeechRecognizer.authorizationStatus() == .authorized
        )
    }
}

/// What happened when Siri started Lens, for finding out what iOS allows. It is shown under **Voice and
/// account**, stays on this iPhone and never holds what was said.
nonisolated enum SiriLog {
    private static let key = "siri-log"
    private static let log = Logger(subsystem: "in.brainbean.vision", category: "siri")

    static var lines: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    static func note(_ text: String) {
        log.notice("\(text, privacy: .public)")
        let time = Date.now.formatted(.dateTime.hour().minute().second())
        UserDefaults.standard.set(Array((lines + ["\(time)  \(text)"]).suffix(60)), forKey: key)
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}
