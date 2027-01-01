import SwiftUI

/// Where Claude is turned on or off. It says what is sent, and to whom, before anything is.
struct ClaudeKeyView: View {
    /// Shown before the first conversation, when nobody has asked for it.
    var isOffer = false
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var problem: String?
    @State private var working: Task<Void, Never>?

    private var hasKey: Bool { session.user?.hasClaudeKey == true }

    var body: some View {
        NavigationStack {
            Form {
                if session.isClaudeReady {
                    Section {
                        Label("Claude is on\(ending)", systemImage: "checkmark.circle.fill").foregroundStyle(Color.good)
                        Button("Remove the key", role: .destructive) { work { try await session.removeClaudeKey() } }
                            .disabled(working != nil)
                    } footer: {
                        notes("While the microphone is on, what it hears goes to Claude as text, and each reply costs a little. Turn the microphone off when you are not asking. Removing the key turns Claude off. Scans and simple questions still work.")
                    }
                    .listRowBackground(Color.sheet)
                } else {
                    Section("When Claude is on") {
                        fact("text.bubble", "While the microphone is on, what it hears is sent as text to Tessera, Brainbean's server, with the scanned code. That can include people near you. If your company uses LiveKit, you are asked about that separately.")
                        fact("camera", "If the question is about what you see, pictures from the camera are sent too.")
                        fact("arrow.up.forward", "Tessera sends them to Claude, made by Anthropic, with the ERP records needed for the answer.")
                        fact("tray", "Tessera keeps your questions and answers. You can delete them under Account.")
                    }
                    .listRowBackground(Color.sheet)
                    Section {
                        if !hasKey {
                            SecureField("Paste your Claude key", text: $key)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .disabled(working != nil)
                        }
                        Button(action: turnOn) {
                            HStack(spacing: 10) {
                                Text(working == nil ? "Agree and turn on Claude" : "Checking the key")
                                if working != nil { ProgressView() }
                            }
                        }
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.sky)
                        .disabled(!hasKey && key.trimmed.isEmpty || working != nil)
                    } footer: {
                        notes(hasKey
                            ? "Your Claude key\(ending) is already at Tessera."
                            : "Get a key at platform.claude.com. Each reply costs a little. The key is kept encrypted at Tessera, not on this iPhone.")
                    }
                    .listRowBackground(Color.sheet)
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(isOffer && !session.isClaudeReady ? "Only scan for now" : "Done") { dismiss() }.tint(Color.ink) }
            .animation(.settle, value: session.isClaudeReady)
            .animation(.settle, value: problem)
        }
        .presentationDetents(session.isClaudeReady ? [.medium, .large] : [.large])
        // The dark button on the start screen would show through the small print.
        .presentationBackground(Color.paper)
        .onDisappear { working?.cancel() }
    }

    private var ending: String { session.user?.claudeKeyLast4.map { ", key ending in \($0)" } ?? "" }

    private func fact(_ icon: String, _ text: String) -> some View {
        Label { Text(text).font(.subheadline).foregroundStyle(Color.ink) } icon: { Image(systemName: icon).foregroundStyle(Color.sky) }
            .padding(.vertical, 2)
    }

    private func notes(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let problem { Text(problem).foregroundStyle(Color.bad) }
            Text(text)
        }
        .font(.footnote)
        .padding(.top, 4)
    }

    private func turnOn() {
        guard !hasKey else { return session.agreeToClaude() }
        let new = key.trimmed
        // Checked here, so a refusal always means that Claude itself did not accept it.
        guard (20...400).contains(new.count), !new.contains(where: \.isWhitespace) else {
            problem = "That is not a whole Claude key. Copy it again."
            return
        }
        work {
            try await session.saveClaudeKey(new)
            session.agreeToClaude()
            key = ""
        }
    }

    private func work(_ step: @escaping () async throws -> Void) {
        problem = nil
        working = Task {
            defer { working = nil }
            do {
                try await step()
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }
}
