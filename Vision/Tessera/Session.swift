import Foundation
import Observation

/// Who is using the app, and which ERP their answers come from.
@Observable
final class Session {
    enum State: Equatable {
        case signedOut
        case signedIn(TesseraUser)
        /// Trying the app with made-up records, without a sign-in.
        case sample
    }

    private(set) var state: State
    /// Why the last sign-in ended, if the user did not end it.
    private(set) var farewell: String?
    /// The user has read what is sent to Claude and agreed to it, on this phone.
    private(set) var hasAgreedToClaude = false
    /// Whether the microphone goes live to LiveKit. `nil` until the user was asked, because their voice
    /// then leaves the phone.
    private(set) var usesLiveVoice: Bool?

    /// Called when the user is gone, whoever ended it. Nothing of theirs may stay on screen.
    @ObservationIgnored var onEnd: () -> Void = {}
    @ObservationIgnored private(set) var erp: any ERPService = SampleERP()
    @ObservationIgnored private var client: TesseraClient
    @ObservationIgnored private let settings: UserDefaults
    @ObservationIgnored private let vault: Vault

    var user: TesseraUser? {
        if case .signedIn(let user) = state { user } else { nil }
    }

    var isClaudeReady: Bool { user?.hasClaudeKey == true && hasAgreedToClaude }

    /// The user's ERP lets people talk through LiveKit.
    var offersLiveVoice: Bool { isClaudeReady && user?.erp.voice == true }

    /// What this user's ERP can look up.
    var rules: ScanRules {
        switch state {
        case .signedOut: ScanRules()
        case .sample: SampleERP.rules
        case .signedIn(let user): ScanRules(
            barcodes: user.erp.lookups.contains("barcode"),
            invoices: user.erp.lookups.contains("invoice") ? InvoicePattern(user.erp.invoiceNumberPattern) : nil
        )
        }
    }

    /// The kinds of code that can be typed. An invoice number needs no pattern for that.
    var canTypeBarcode: Bool { rules.barcodes }
    var canTypeInvoice: Bool { rules.invoices != nil || user?.erp.lookups.contains("invoice") == true }

    /// Filled in again on the sign-in screen. The password never is.
    var lastAddress: String { settings.string(forKey: "erp-address") ?? "" }
    var lastUsername: String { settings.string(forKey: "username") ?? "" }

    init(client: TesseraClient = TesseraClient(base: TesseraClient.address), settings: UserDefaults = .standard, vault: Vault = Vault()) {
        self.client = client
        self.vault = vault
        self.settings = settings
        state = .signedOut
        if !settings.bool(forKey: "has-started-with-tessera") {
            // The Keychain outlives a deleted app, so whatever is in it is from another time.
            vault.removeOldClaudeKey()
            vault.remove()
            settings.set(true, forKey: "has-started-with-tessera")
        }
        if let saved = vault.saved { begin(token: saved.token, user: saved.user) }
    }

    // MARK: - Sign in and out

    func signIn(erp address: String, username: String, password: String, device: String) async throws {
        let answer = try await client.signIn(erp: address, username: username, password: password, device: device)
        try Task.checkCancellation()
        settings.set(address, forKey: "erp-address")
        settings.set(username, forKey: "username")
        vault.save(.init(token: answer.token, user: answer.user))
        begin(token: answer.token, user: answer.user)
    }

    func trySampleData() {
        farewell = nil
        erp = SampleERP()
        state = .sample
    }

    /// Ends the sign-in on this phone even when Tessera cannot be told.
    func signOut() {
        let (old, erp) = (client, erp)
        let wasSignedIn = user != nil
        end(because: nil)
        guard wasSignedIn else { return }
        Task {
            await erp.endConversation()
            try? await old.signOut()
        }
    }

    private func begin(token: String, user: TesseraUser) {
        client.token = token
        client.onSignedOut = { [weak self] reason in
            Task { @MainActor in
                // An old request must not end a newer sign-in.
                guard let self, self.client.token == token else { return }
                self.end(because: reason)
            }
        }
        erp = TesseraERP(client: client)
        farewell = nil
        state = .signedIn(user)
        hasAgreedToClaude = settings.bool(forKey: agreement(of: user))
        usesLiveVoice = settings.object(forKey: liveVoice(of: user)) as? Bool
    }

    private func end(because reason: String?) {
        vault.remove()
        client.token = nil
        client.onSignedOut = { _ in }
        // Before the state changes, so an open question is still dropped at the right place.
        onEnd()
        erp = SampleERP()
        hasAgreedToClaude = false
        usesLiveVoice = nil
        farewell = reason
        state = .signedOut
    }

    // MARK: - The user

    /// Reads the user and the ERP's settings again. Without a connection the last ones stay.
    func refresh() async {
        guard user != nil else { return }
        if let user = try? await client.me() { update(user) }
    }

    private func update(_ user: TesseraUser) {
        // The answer may be late, after a sign-out.
        guard let token = client.token, self.user?.id == user.id, self.user != user else { return }
        state = .signedIn(user)
        vault.save(.init(token: token, user: user))
    }

    // MARK: - Live voice

    private func liveVoice(of user: TesseraUser) -> String { "live-voice-\(user.erp.baseUrl)-\(user.id)" }

    func useLiveVoice(_ isOn: Bool) {
        guard let user else { return }
        settings.set(isOn, forKey: liveVoice(of: user))
        usesLiveVoice = isOn
    }

    // MARK: - Claude

    private func agreement(of user: TesseraUser) -> String { "claude-agreed-\(user.erp.baseUrl)-\(user.id)" }

    func agreeToClaude() {
        guard let user else { return }
        settings.set(true, forKey: agreement(of: user))
        hasAgreedToClaude = true
    }

    /// Tessera checks the key with Claude before it keeps it.
    func saveClaudeKey(_ key: String) async throws {
        update(try await client.saveClaudeKey(key))
    }

    /// Also takes back the agreement.
    func removeClaudeKey() async throws {
        let user = try await client.removeClaudeKey()
        settings.removeObject(forKey: agreement(of: user))
        hasAgreedToClaude = false
        update(user)
    }

    // MARK: - Past questions

    /// Deletes every conversation at Tessera, with its pictures. `progress` gets how many are
    /// gone and how many there were.
    func deleteQuestions(progress: (Int, Int) -> Void) async throws {
        await erp.endConversation()
        var gone = 0
        var total: Int?
        while true {
            let page = try await patiently { try await client.conversations() }
            let all = max(total ?? 0, page.meta.total + gone)
            total = all
            guard !page.data.isEmpty else { return }
            for item in page.data {
                do {
                    try await patiently { try await client.deleteConversation(item.id) }
                } catch let problem as TesseraProblem where problem.code == .notFound {
                    // Gone already.
                }
                gone += 1
                progress(gone, all)
                // Tessera takes 60 calls a minute, and the app needs a few for itself.
                if all > 40 { try await Task.sleep(for: .milliseconds(1200)) }
            }
        }
    }

    private func patiently<Answer>(_ call: () async throws -> Answer) async throws -> Answer {
        do {
            return try await call()
        } catch let problem as TesseraProblem where problem.code == .tooMany {
            try await Task.sleep(for: .seconds(min(problem.retryAfter ?? 20, 60)))
            return try await call()
        }
    }
}
