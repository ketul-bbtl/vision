import SwiftUI

/// How to start a conversation with Siri, a way to try it without Siri, and what happened.
struct SiriView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var lines = SiriLog.lines
    @State private var isWaiting = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("“Hey Siri, talk to Brainbean Lens”").foregroundStyle(Color.ink)
                } footer: {
                    Text("Claude calls you, also while the iPhone is locked. Answer on the glasses, talk, and hang up when you are done. Whoever wears the glasses or holds the iPhone can answer without unlocking it.")
                }
                .listRowBackground(Color.sheet)

                Section {
                    Text("“Hey Siri, start listening with Brainbean Lens”").foregroundStyle(Color.ink)
                } footer: {
                    Text("An experiment. It tries to begin without a call, and calls you when iOS does not allow that.")
                }
                .listRowBackground(Color.sheet)

                Section {
                    Button(isWaiting ? "Lock the iPhone now" : "Call me in 5 seconds", action: callSoon)
                        .foregroundStyle(Color.ink)
                        .disabled(isWaiting)
                } footer: {
                    Text("Tries the call without Siri.")
                }
                .listRowBackground(Color.sheet)

                Section {
                    if lines.isEmpty {
                        Text("Nothing yet").foregroundStyle(Color.quiet)
                    } else {
                        Text(lines.joined(separator: "\n"))
                            .font(.footnote.monospaced())
                            .foregroundStyle(Color.quiet)
                            .textSelection(.enabled)
                        ShareLink("Share", item: lines.joined(separator: "\n")).foregroundStyle(Color.ink)
                        Button("Clear", role: .destructive) {
                            SiriLog.clear()
                            lines = []
                        }
                    }
                } header: {
                    Text("What happened")
                } footer: {
                    Text("Kept on this iPhone only. What you say is never in it.")
                }
                .listRowBackground(Color.sheet)
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Siri")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.tint(Color.ink) }
        }
        .presentationDetents([.large])
        .presentationBackground(Color.paper)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in lines = SiriLog.lines }
    }

    private func callSoon() {
        isWaiting = true
        Task {
            await model.ringSoon()
            isWaiting = false
            lines = SiriLog.lines
        }
    }
}
