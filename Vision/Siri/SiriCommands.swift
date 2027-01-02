import AppIntents

/// "Hey Siri, talk to Brainbean Lens": Lens rings, and the conversation begins when the wearer answers.
/// This runs in the background, so it also works while the iPhone is locked.
nonisolated struct TalkIntent: AppIntent {
    static var title: LocalizedStringResource { "Talk to Claude" }
    static var description: IntentDescription { "Brainbean Lens calls you. Answer, and talk with Claude." }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    @MainActor func perform() async throws -> some IntentResult {
        try await VisionApp.model.ring()
        return .result()
    }
}

/// An experiment: the same without ringing. iOS may not allow it while the iPhone is locked, and then
/// Lens rings after all. iOS asks for a Live Activity as long as such a recording runs.
nonisolated struct ListenIntent: AudioRecordingIntent, LiveActivityIntent {
    static var title: LocalizedStringResource { "Start listening" }
    static var description: IntentDescription { "Talk with Claude without a call, where iOS allows it." }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    @MainActor func perform() async throws -> some IntentResult {
        try await VisionApp.model.listenWithoutRinging()
        return .result()
    }
}

/// Siri knows these as soon as the app is installed. Every phrase has to contain the app's name, or one
/// of the `INAlternativeAppNames` in Info.plist.
nonisolated struct SiriPhrases: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TalkIntent(),
            phrases: [
                "Talk to \(.applicationName)",
                "Talk to Claude with \(.applicationName)",
                "Talk to Claude on \(.applicationName)",
                "Call \(.applicationName)",
                "Call Claude with \(.applicationName)",
                "Call Claude on \(.applicationName)",
                "Ask \(.applicationName)",
            ],
            shortTitle: "Talk to Claude",
            systemImageName: "phone.fill"
        )
        AppShortcut(
            intent: ListenIntent(),
            phrases: [
                "Start listening with \(.applicationName)",
                "Start listening on \(.applicationName)",
            ],
            shortTitle: "Start listening",
            systemImageName: "waveform"
        )
    }
}

/// Siri says it.
nonisolated struct SiriProblem: Error, Equatable, CustomLocalizedStringResourceConvertible {
    let text: String
    init(_ text: String) { self.text = text }
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: text) }
}
