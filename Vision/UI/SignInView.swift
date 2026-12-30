import SwiftUI

/// The first screen without a sign-in. People use the login they already have for their ERP.
struct SignInView: View {
    private enum Field { case address, username, password }

    @Environment(Session.self) private var session
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var problem: String?
    @State private var signingIn: Task<Void, Never>?
    @FocusState private var field: Field?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Sign in with your\nERP account.")
                    .font(.title.weight(.semibold))
                    .foregroundStyle(Color.ink)
                Text("Use the same address, user name and password as in your ERP.")
                    .foregroundStyle(Color.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)

                fields.padding(.top, 28)

                if let message = problem ?? session.farewell {
                    Text(message)
                        .foregroundStyle(Color.bad)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 16)
                        .transition(.opacity)
                }

                VStack(spacing: 10) {
                    Button(action: signIn) {
                        HStack(spacing: 10) {
                            if signingIn != nil { ProgressView().tint(Color.paper) }
                            Text(signingIn == nil ? "Sign in" : "Signing in").foregroundStyle(isFilledIn ? Color.paper : Color.quiet)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .mainAction()
                    .disabled(!isFilledIn)
                    .allowsHitTesting(signingIn == nil)
                    Button { session.trySampleData() } label: { Text("Try with sample data").frame(maxWidth: .infinity) }
                        .sideAction()
                        .disabled(signingIn != nil)
                }
                .padding(.top, 28)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .animation(.settle, value: problem)
        .animation(.settle, value: signingIn != nil)
        .onAppear {
            address = session.lastAddress
            username = session.lastUsername
        }
        .onDisappear { signingIn?.cancel() }
    }

    private var fields: some View {
        VStack(spacing: 0) {
            row("ERP address") {
                TextField("ERP address", text: $address, prompt: Text(verbatim: "erp.example.com"))
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .submitLabel(.next)
                    .focused($field, equals: .address)
                    .onSubmit { field = .username }
            }
            Rectangle().fill(Color.rule).frame(height: 1).padding(.leading, 18)
            row("User name") {
                TextField("User name", text: $username, prompt: Text("Name or email"))
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .submitLabel(.next)
                    .focused($field, equals: .username)
                    .onSubmit { field = .password }
            }
            Rectangle().fill(Color.rule).frame(height: 1).padding(.leading, 18)
            row("Password") {
                SecureField("Password", text: $password, prompt: Text("Your ERP password"))
                    .textContentType(.password)
                    .submitLabel(.go)
                    .focused($field, equals: .password)
                    .onSubmit { if isFilledIn { signIn() } }
            }
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .disabled(signingIn != nil)
        .background(Color.sheet, in: .rect(cornerRadius: 20))
    }

    private func row(_ name: String, @ViewBuilder field: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.footnote).foregroundStyle(Color.quiet).accessibilityHidden(true)
            field().foregroundStyle(Color.ink)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    /// Checked here first, so a refusal from Tessera is always about the login itself.
    private var isFilledIn: Bool {
        [address.trimmed, username.trimmed, password].allSatisfy { !$0.isEmpty && $0.count <= 255 }
    }

    private func signIn() {
        guard signingIn == nil else { return }
        problem = nil
        field = nil
        signingIn = Task {
            defer { signingIn = nil }
            do {
                try await session.signIn(erp: address.trimmed, username: username.trimmed, password: password, device: UIDevice.current.model)
                password = ""
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }
}
