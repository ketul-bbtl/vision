import SwiftUI

/// Who is signed in, and the way out.
struct AccountView: View {
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingDelete = false
    @State private var deleting: Task<Void, Never>?
    @State private var news: String?

    var body: some View {
        NavigationStack {
            Form {
                if let user = session.user {
                    Section {
                        LabeledContent("User", value: user.name ?? user.username)
                        LabeledContent("ERP", value: user.erp.name)
                    }
                    .listRowBackground(Color.sheet)
                    Section {
                        Button(role: .destructive) { isConfirmingDelete = true } label: {
                            HStack(spacing: 10) {
                                Text(deleting == nil ? "Delete my questions" : "Deleting")
                                if deleting != nil { ProgressView() }
                            }
                        }
                        .disabled(deleting != nil)
                    } footer: {
                        Text(news ?? "Your questions, the answers and the pictures sent with them are kept at Tessera, Brainbean's server. This deletes all of them.")
                            .contentTransition(.opacity)
                    }
                    .listRowBackground(Color.sheet)
                    Section {
                        Button("Sign out") {
                            dismiss()
                            session.signOut()
                        }
                        .foregroundStyle(Color.ink)
                    }
                    .listRowBackground(Color.sheet)
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.tint(Color.ink) }
            .animation(.settle, value: news)
            .confirmationDialog("Delete all your questions and answers?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive, action: delete)
            } message: {
                Text("This cannot be undone.")
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color.paper)
        .onDisappear { deleting?.cancel() }
    }

    private func delete() {
        news = nil
        deleting = Task {
            defer { deleting = nil }
            do {
                try await session.deleteQuestions { gone, all in news = "\(gone) of \(all) conversations deleted." }
                news = news == nil ? "There was nothing to delete." : "All your questions are deleted."
            } catch {
                if !Task.isCancelled { news = "\(error.localizedDescription) Some questions may still be there." }
            }
        }
    }
}
