import SwiftUI

/// Where the picture comes from. The same orb waits here that the conversation then is about.
struct ConnectView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    /// Claude is offered once, before the first conversation. Afterwards it is under Voice and account.
    @AppStorage("claude-was-offered") private var wasOfferedClaude = false
    @State private var isShowingSetup = false
    @State private var isShowingSettings = false
    @State private var isOfferingClaude = false
    /// What was tapped before the offer.
    @State private var chosen: GlassesConnection.Source?

    private var step: String? {
        if case .connecting(let step) = model.glasses.phase { step } else { nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            account
            GeometryReader { room in
                Orb(mood: step == nil ? .idle : .checking)
                    .scaleEffect(min(room.size.width * 0.66, room.size.height * 0.9) / (Orb.box * Orb.ball))
                    .position(x: room.size.width / 2, y: room.size.height / 2)
            }
            Text("What should I see through?")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(model.glasses.problem ?? explanation)
                .font(.body)
                .foregroundStyle(model.glasses.problem == nil ? Color.quiet : Color.bad)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
                .padding(.horizontal, 12)
                .contentTransition(.opacity)

            if model.glasses.problem != nil {
                switch model.glasses.source {
                case .glasses: fix("Check the glasses setup") { isShowingSetup = true }
                case .phone where PhoneCamera.isDenied: fix("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                case .phone: EmptyView()
                }
            }

            actions
                .padding(.top, 24)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .sheet(isPresented: $isShowingSetup) { SetupView() }
        .sheet(isPresented: $isShowingSettings) { VoiceView() }
        .sheet(isPresented: $isOfferingClaude, onDismiss: connectToChosen) { ClaudeKeyView(isOffer: true) }
        .animation(.settle, value: step)
        .animation(.settle, value: model.glasses.problem)
        #if DEBUG
        // For repeatable checks: xcrun simctl launch booted in.brainbean.vision -sample-video
        // Add "-ask question.wav" to play recorded questions in place of the microphone.
        .onAppear {
            let arguments = ProcessInfo.processInfo.arguments
            if model.scans.isEmpty, arguments.contains("-sample-video") { playSample() }
            if let ask = arguments.firstIndex(of: "-ask") {
                model.rehearse(arguments[(ask + 1)...].map { URL(filePath: $0) })
            }
        }
        #endif
    }

    private var explanation: String {
        if model.session.user?.erp.lookups.isEmpty == true {
            return "Scanning is not set up for your ERP yet. Ask your administrator. You can still ask Claude about what you see."
        }
        return "You can talk without the camera too, and switch it on or off at any time."
    }

    /// Whose data this is, and the way out.
    private var account: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                if let user = model.session.user {
                    Text(user.erp.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                    Text(user.name ?? user.username).font(.footnote).foregroundStyle(Color.quiet)
                } else {
                    Text("Sample data").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                    Text("Not from a real ERP").font(.footnote).foregroundStyle(Color.quiet)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if model.session.user == nil {
                Button { model.session.signOut() } label: {
                    Text("Sign in").font(.subheadline.weight(.semibold)).padding(.horizontal, 18).frame(minHeight: 48).background(Color.sheet, in: .capsule).contentShape(.capsule)
                }
                .buttonStyle(Pressable())
            }
            RoundButton(name: "Voice and account", icon: "slider.horizontal.3", size: 48) { isShowingSettings = true }
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(Color.ink)
        .padding(.top, 8)
        .disabled(step != nil)
    }

    private func fix(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .sideAction()
            .padding(.top, 4)
            .transition(.opacity)
    }

    @ViewBuilder private var actions: some View {
        if let step {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(step).foregroundStyle(Color.ink)
                }
                .frame(maxWidth: .infinity, minHeight: 54)
                Button("Cancel", action: model.glasses.disconnect).sideAction()
            }
            .transition(.opacity)
        } else {
            VStack(spacing: 12) {
                choice("Meta glasses", "Hands free", icon: "eyeglasses", background: .paleSky) { start(with: .glasses) }
                choice("This iPhone", "Point it at a label", icon: "iphone", background: .sheet) { start(with: .phone) }
                #if DEBUG
                Button("Sample video", action: playSample).sideAction()
                #endif
            }
            .transition(.opacity)
        }
    }

    private func choice(_ name: String, _ detail: String, icon: String, background: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 18) {
                Image(systemName: icon).font(.title.weight(.medium)).frame(width: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(Color.quiet)
                }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(minHeight: 80)
            .background(background, in: .rect(cornerRadius: 28))
            .contentShape(.rect(cornerRadius: 28))
        }
        .buttonStyle(Pressable())
    }

    private func start(with source: GlassesConnection.Source) {
        chosen = source
        if model.session.user != nil, !model.session.isClaudeReady, !wasOfferedClaude {
            wasOfferedClaude = true
            isOfferingClaude = true
        } else {
            connectToChosen()
        }
    }

    private func connectToChosen() {
        guard let source = chosen else { return }
        chosen = nil
        #if DEBUG
        // Simulated glasses from an earlier test would be found instead of the real pair.
        if source == .glasses { SimulatedGlasses.putAway() }
        #endif
        model.connect(to: source)
    }

    #if DEBUG
    private func playSample() {
        do {
            try SimulatedGlasses.wear()
            model.connect(to: .glasses)
        } catch {
            assertionFailure("Simulated glasses failed: \(error)")
        }
    }
    #endif
}
