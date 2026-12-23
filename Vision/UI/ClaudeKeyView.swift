import SwiftUI

/// Where a Claude key is pasted or removed.
struct ClaudeKeyView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var problem: String?
    @State private var checking: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if model.hasClaudeKey {
                        Label("Claude is on", systemImage: "checkmark.circle.fill").foregroundStyle(Color.good)
                        Button("Remove the key", role: .destructive) { model.setClaudeKey(nil) }
                    } else {
                        SecureField("Paste your key", text: $key)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .disabled(checking != nil)
                        Button(action: save) {
                            HStack(spacing: 10) {
                                Text(checking == nil ? "Check and save" : "Checking the key")
                                if checking != nil { ProgressView() }
                            }
                        }
                        .foregroundStyle(Color.ink)
                        .disabled(trimmed.isEmpty || checking != nil)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 10) {
                        if let problem { Text(problem).foregroundStyle(Color.bad) }
                        Text("Get a key at platform.claude.com. Each question costs a little.")
                        Text("Your question, the record on screen and one picture from the camera are sent to Claude. The key stays on this iPhone.")
                    }
                    .font(.footnote)
                    .padding(.top, 4)
                }
                .listRowBackground(Color.sheet)
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.tint(Color.ink) }
            .animation(.settle, value: model.hasClaudeKey)
            .animation(.settle, value: problem)
        }
        .presentationDetents([.medium, .large])
        // The dark button on the start screen would show through the small print.
        .presentationBackground(Color.paper)
        .onDisappear { checking?.cancel() }
    }

    private var trimmed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        problem = nil
        let new = trimmed
        checking = Task {
            defer { checking = nil }
            do {
                try await ClaudeDirect(key: new).check()
                guard !Task.isCancelled else { return }
                if model.setClaudeKey(new) { key = "" } else { problem = "The iPhone could not save the key." }
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }
}
