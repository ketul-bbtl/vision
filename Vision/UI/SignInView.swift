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
            VStack(spacing: 0) {
                // The keyboard needs the room more.
                if field == nil {
                    Orb()
                        .scaleEffect(0.72)
                        .frame(width: 190, height: 190)
                        .padding(.bottom, 24)
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
                Text("Talk to your ERP")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(Color.ink)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text("Sign in the same way as in your ERP.")
                    .foregroundStyle(Color.quiet)
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)

                fields.padding(.top, 24)

                if let message = problem ?? session.farewell {
                    Text(message)
                        .foregroundStyle(Color.bad)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 16)
                        .transition(.opacity)
                }

                VStack(spacing: 8) {
                    Button(action: signIn) {
                        HStack(spacing: 10) {
                            if signingIn != nil { ProgressView().tint(Color.paper) }
                            Text(signingIn == nil ? "Sign in" : "Signing in")
                        }
                    }
                    .mainAction()
                    .disabled(!isFilledIn)
                    .allowsHitTesting(signingIn == nil)
                    Button("Try with sample data") { session.trySampleData() }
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
        .animation(.travel, value: field == nil)
        .animation(.settle, value: signingIn != nil)
        .onAppear {
            address = session.lastAddress
            username = session.lastUsername
        }
        .onDisappear { signingIn?.cancel() }
    }

    private var fields: some View {
        VStack(spacing: 12) {
            row("ERP address", .address) {
                TextField("ERP address", text: $address, prompt: Text(verbatim: "erp.example.com"))
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .submitLabel(.next)
                    .focused($field, equals: .address)
                    .onSubmit { field = .username }
            }
            row("User name", .username) {
                TextField("User name", text: $username, prompt: Text("Name or email"))
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .submitLabel(.next)
                    .focused($field, equals: .username)
                    .onSubmit { field = .password }
            }
            row("Password", .password) {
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
    }

    private func row(_ name: String, _ kind: Field, @ViewBuilder input: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(.footnote).foregroundStyle(Color.quiet).padding(.leading, 20).accessibilityHidden(true)
            input()
                .foregroundStyle(Color.ink)
                .padding(.horizontal, 20)
                .frame(minHeight: 54)
                .background(Color.sheet, in: .capsule)
                .overlay { Capsule().strokeBorder(Color.sky, lineWidth: field == kind ? 2 : 0) }
                .contentShape(.capsule)
                .onTapGesture { field = kind }
        }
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
