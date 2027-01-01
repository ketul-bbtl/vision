import SwiftUI

/// The conversation. The orb is in the middle, and what is said stands under it. The camera opens out of
/// the orb, which then moves down into the bar and comes back when the camera is switched off. A result
/// stays on screen either way, so people can go on asking about it.
struct LiveView: View {
    private enum Page: Identifiable {
        case recent, settings, typeCode, claude, details
        var id: Self { self }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @State private var page: Page?

    private var isCameraOn: Bool { model.glasses.isCameraOn }
    private var isOnPhone: Bool { model.glasses.source == .phone }
    /// A new result waits a moment, so the eye first catches the code that was read.
    private var shown: Scan? { model.capture == .held ? nil : model.current }

    var body: some View {
        GeometryReader { screen in
            let plan = Plan(size: screen.size, isCameraOn: isCameraOn, hasResult: shown != nil)
            ZStack(alignment: .top) {
                camera(plan)
                VStack(spacing: 0) {
                    header.frame(height: Plan.header)
                    Color.clear.frame(height: plan.stage)
                    if let shown {
                        ResultCard(scan: shown) { page = .details }
                            .padding(.horizontal, Plan.margin)
                            .padding(.top, 12)
                            .id(shown.id)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 40)))
                    }
                    words
                    if !isCameraOn {
                        Text(status)
                            .font(.footnote)
                            .foregroundStyle(Color.quiet)
                            .padding(.bottom, 12)
                            .transition(.opacity)
                            // The orb says the same.
                            .accessibilityHidden(true)
                    }
                    bar(gap: plan.gap).frame(height: Plan.bar)
                }
                orb(plan)
            }
            .frame(width: screen.size.width, height: screen.size.height, alignment: .top)
            .animation(reduceMotion ? Animation.settle : Animation.orb, value: isCameraOn)
            .animation(reduceMotion ? Animation.settle : Animation.orb, value: shown?.id)
        }
        .padding(.bottom, 8)
        .sensoryFeedback(trigger: model.current?.outcome) { _, outcome in
            switch outcome {
            case .found: .success
            case .notFound, .failed: .warning
            case .lookingUp, nil: nil
            }
        }
        .sheet(item: $page) { page in
            switch page {
            case .recent: RecentView()
            case .settings: VoiceView()
            case .typeCode: TypeCodeView()
            case .claude: ClaudeKeyView()
            case .details: if let scan = model.current { ResultDetails(scan: scan) }
            }
        }
        .confirmationDialog("How should the app listen?", isPresented: isAskingForLiveVoice, titleVisibility: .visible) {
            Button("LiveKit, for noisy places") { model.answerLiveVoiceQuestion(true) }
            Button("This iPhone only") { model.answerLiveVoiceQuestion(false) }
            Button("Cancel", role: .cancel) { model.answerLiveVoiceQuestion(nil) }
        } message: {
            Text(LiveVoiceNote.question)
        }
        .onChange(of: model.isAskingForClaude) { _, isAsking in
            guard isAsking else { return }
            model.isAskingForClaude = false
            page = .claude
        }
        .onChange(of: model.currentID) { _, id in
            if id == nil, page == .details { page = nil }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { model.startScanning() }
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    // MARK: - Layout

    /// Where things are, from the height of the screen and what is on it.
    private struct Plan {
        static let header: CGFloat = 56
        static let bar: CGFloat = 56
        static let margin: CGFloat = 12
        /// The orb between the buttons of the bar.
        private static let docked: CGFloat = 80

        /// The height of the camera, or of the room around the orb.
        let stage: CGFloat
        let orb: CGPoint
        /// How much smaller the orb is than it is drawn.
        let orbScale: CGFloat
        /// The room for the orb in the middle of the bar.
        let gap: CGFloat
        let dock: CGPoint

        init(size: CGSize, isCameraOn: Bool, hasResult: Bool) {
            let room = max(size.height - Self.header - Self.bar, 0)
            dock = CGPoint(x: size.width / 2, y: size.height - Self.bar / 2)
            gap = isCameraOn ? Self.docked + 4 : 0
            if isCameraOn {
                stage = room * (hasResult ? 0.33 : 0.70)
                orb = dock
                orbScale = Self.docked / (Orb.box * Orb.ball)
            } else {
                stage = room * (hasResult ? 0.29 : 0.56)
                orb = CGPoint(x: size.width / 2, y: Self.header + stage / 2)
                orbScale = min(size.width * 0.66, stage * 0.84) / (Orb.box * Orb.ball)
            }
        }
    }

    // MARK: - The orb

    private func orb(_ plan: Plan) -> some View {
        Button(action: tapOrb) {
            Orb(mood: mood, voiceLevel: { model.voiceLevel }, lastWord: { model.lastWord })
                // Its glow lies over the buttons next to it, and must not take their taps.
                .contentShape(Circle().inset(by: Orb.box * (1 - Orb.ball) / 2))
        }
        .buttonStyle(.plain)
        .scaleEffect(plan.orbScale)
        .position(plan.orb)
        .accessibilityLabel(status)
        .accessibilityHint(tapMeaning)
    }

    private var mood: OrbMotion.Mood {
        switch model.activity {
        case .hearing: return .listening
        case .lookingUp: return .checking
        case .speaking: return isTrouble ? .trouble : .speaking
        case .seeing: return .seeing
        case .looking, .paused: break
        }
        return switch model.microphone {
        case .on: .listening
        case .starting: .idle
        // With the camera on, it still looks for codes.
        case .off: isCameraOn ? .idle : .off
        }
    }

    private var isTrouble: Bool {
        // An answer to a question is no trouble, even while the result above it is.
        guard model.exchange == nil else { return false }
        return switch model.current?.outcome {
        case .notFound, .failed: true
        case .lookingUp, .found, nil: false
        }
    }

    private var status: String {
        switch model.activity {
        case .hearing: return "Listening"
        case .lookingUp: return "Checking the ERP"
        case .speaking: return "Tap to interrupt"
        case .seeing: return "Reading the code"
        case .looking, .paused: break
        }
        return switch model.microphone {
        case .on: "Listening"
        case .starting: "Starting the microphone"
        case .off: "Microphone is off"
        }
    }

    private func tapOrb() {
        if model.isSpeaking {
            model.stopSpeaking()
        } else if model.isAwaitingAnswer {
            model.dropQuestion()
        } else if let closed = model.closedInView {
            model.open(closed)
        } else if model.microphone == .off {
            model.toggleMicrophone()
        } else {
            model.sayAgain()
        }
    }

    private var tapMeaning: String {
        if model.isSpeaking { return "Stops the voice" }
        if model.isAwaitingAnswer { return "Stops the question" }
        if model.closedInView != nil { return "Opens the result again" }
        if model.microphone == .off { return "Turns the microphone on" }
        return model.current == nil ? "" : "Says the answer again"
    }

    // MARK: - Words

    /// The question and its answer, or what to do next.
    private var words: some View {
        let isAsking = !model.heard.isEmpty
        let question = isAsking ? model.heard : model.exchange?.question
        let answer = isAsking ? nil : model.exchange?.answer
        let isSmall = isCameraOn || shown != nil
        return ScrollView {
            VStack(spacing: 6) {
                if let question {
                    Text(question)
                        .font(.callout)
                        .foregroundStyle(Color.quiet)
                        .contentTransition(.opacity)
                    if let answer {
                        Text(answer)
                            // A long answer is read, not glanced at.
                            .font(isSmall || answer.count > 90 ? .title3.weight(.semibold) : .title.weight(.semibold))
                            .foregroundStyle(Color.ink)
                            .contentTransition(.opacity)
                    }
                } else if let hint {
                    Text(hint)
                        .font(isSmall ? .title3.weight(.semibold) : .title.weight(.semibold))
                        .foregroundStyle(Color.ink)
                        .id(hint)
                        .transition(.opacity.animation(.easeOut(duration: 0.15)))
                    if model.glasses.cameraProblem != nil, PhoneCamera.isDenied {
                        Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }.sideAction()
                    }
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: .infinity)
        .animation(.settle, value: question)
        .animation(.settle, value: answer)
        .animation(.settle, value: hint)
    }

    /// What to do next, when the screen does not already say it.
    private var hint: String? {
        if let problem = model.glasses.cameraProblem { return problem }
        if let notice = model.notice { return notice }
        if model.glasses.phase == .paused { return isOnPhone ? "The camera is paused." : "Paused. Tap the glasses to resume." }
        if model.current != nil { return nil }
        guard isCameraOn else {
            if model.microphone == .off { return "Tap the microphone when you want to ask something." }
            return model.session.isClaudeReady ? "Ask about stock, prices or invoices." : "Turn on the camera to scan a label, then ask about it."
        }
        if !model.glasses.hasPicture { return "Starting the camera" }
        if model.closedInView != nil { return "Already read. Tap the orb to open it." }
        if model.sighting != nil { return "Found a code. Hold still." }
        let verb = isOnPhone ? "Point" : "Look"
        return switch (model.session.rules.barcodes, model.session.rules.invoices != nil) {
        case (true, true): "\(verb) at a barcode or an invoice number."
        case (true, false): "\(verb) at a barcode."
        case (false, true): "\(verb) at an invoice number."
        case (false, false): model.session.canTypeInvoice ? "Type an invoice number with the keyboard button." : "Scanning is not set up for your ERP yet."
        }
    }

    // MARK: - Buttons

    private var header: some View {
        HStack {
            RoundButton(name: "Voice and account", icon: "slider.horizontal.3", size: 48) { page = .settings }
            Spacer(minLength: 8)
            Text(model.glasses.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.quiet)
                .lineLimit(1)
            Spacer(minLength: 8)
            RoundButton(name: "Recent scans", icon: "clock", size: 48) { page = .recent }
                .disabled(model.scans.isEmpty)
                .opacity(model.scans.isEmpty ? 0.45 : 1)
        }
        .padding(.horizontal, 16)
    }

    private func bar(gap: CGFloat) -> some View {
        HStack(spacing: 12) {
            RoundButton(name: isCameraOn ? "Turn camera off" : "Turn camera on", icon: isCameraOn ? "video" : "video.slash", tone: isCameraOn ? .sky : .plain, action: model.toggleCamera)
            RoundButton(name: "Type a code", icon: "keyboard") { page = .typeCode }
                .disabled(!canType)
                .opacity(canType ? 1 : 0.45)
            Color.clear.frame(width: gap, height: 1)
            RoundButton(
                name: model.microphone == .off ? "Turn microphone on" : "Turn microphone off",
                icon: model.microphone == .off ? "mic.slash" : "mic",
                tone: model.microphone == .off ? .plain : .ink,
                action: model.toggleMicrophone
            )
            RoundButton(name: closeMeaning, icon: "xmark", action: close)
        }
    }

    private var canType: Bool { model.session.canTypeBarcode || model.session.canTypeInvoice }

    /// Closes the top thing: first an open question, then the result, then the phone's camera, and at last
    /// the session. The camera of the glasses belongs to the session.
    private func close() {
        if model.isAwaitingAnswer {
            model.dropQuestion()
        } else if model.current != nil {
            model.closeResult()
        } else if isCameraOn, isOnPhone {
            model.toggleCamera()
        } else {
            model.endSession()
        }
    }

    private var closeMeaning: String {
        if model.isAwaitingAnswer { return "Stop the question" }
        if model.current != nil { return "Close result" }
        return isCameraOn && isOnPhone ? "Turn camera off" : "End session"
    }

    /// Only the buttons answer it. Whoever taps next to it is asked again with the next tap on the microphone.
    private var isAskingForLiveVoice: Binding<Bool> {
        Binding(get: { model.isAskingForLiveVoice }, set: { if !$0 { model.isAskingForLiveVoice = false } })
    }

    // MARK: - Camera

    private func camera(_ plan: Plan) -> some View {
        GeometryReader { card in
            // Keeps the code that was read in the middle while the card gets lower.
            let space = VideoSpace(view: card.size, keeping: model.current?.box, in: 0...max(card.size.height, 0))
            ZStack(alignment: .topLeading) {
                GlassesVideo(output: model.video)
                    .accessibilityLabel(isOnPhone ? "Video from the phone camera" : "Video from your glasses")
                if let sighting = model.sighting {
                    let box = space.placeInPicture(sighting.box).insetBy(dx: -6, dy: -6)
                    Color.marker
                        .blendMode(.multiply)
                        .clipShape(.rect(cornerRadius: 4))
                        .frame(width: box.width, height: box.height)
                        .offset(x: box.minX, y: box.minY)
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
                // The last frame must not look like a live one.
                Color.sheet
                    .opacity(model.glasses.hasPicture ? 0 : 1)
                    .animation(.easeOut(duration: 0.25), value: model.glasses.hasPicture)
            }
            .frame(width: space.picture.width, height: space.picture.height)
            .animation(.settle, value: model.sighting)
            .offset(x: space.origin.x, y: space.origin.y)
            .frame(width: card.size.width, height: card.size.height, alignment: .topLeading)
            .background(Color.sheet)
            .clipShape(.rect(cornerRadius: 34))
        }
        .frame(height: plan.stage)
        .padding(.horizontal, Plan.margin)
        .padding(.top, Plan.header)
        .frame(maxHeight: .infinity, alignment: .top)
        // It opens out of the orb, and closes into it.
        .mask {
            if reduceMotion {
                Color.black.opacity(isCameraOn ? 1 : 0)
            } else {
                let reach = hypot(plan.dock.x, plan.dock.y) * 2
                Circle()
                    .frame(width: isCameraOn ? reach : 0, height: isCameraOn ? reach : 0)
                    .position(plan.dock)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(!isCameraOn)
    }
}

struct ScanPhoto: View {
    /// A typed code has none.
    let image: CGImage?

    var body: some View {
        if let image {
            Image(decorative: image, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .clipShape(.rect(cornerRadius: 10))
        } else {
            Image(systemName: "keyboard")
                .font(.title3)
                .foregroundStyle(Color.quiet)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.sheet, in: .rect(cornerRadius: 10))
                .accessibilityHidden(true)
        }
    }
}

/// Where the 9:16 glasses picture sits in the view that shows it. The picture always fills
/// the view, so some of it is off the edges.
nonisolated struct VideoSpace {
    static let frame = CGSize(width: 720, height: 1280)

    /// The size of the whole picture, and where its top left corner is in the view.
    let picture: CGSize
    let origin: CGPoint

    /// Shows the middle of the picture. With `box`, moves it up or down so that spot sits in
    /// the middle of `clear`, as far as the picture reaches.
    init(view: CGSize, keeping box: CGRect? = nil, in clear: ClosedRange<CGFloat>? = nil) {
        let scale = max(view.width / Self.frame.width, view.height / Self.frame.height)
        picture = CGSize(width: Self.frame.width * scale, height: Self.frame.height * scale)
        var y = (view.height - picture.height) / 2
        if let box, let clear {
            let wanted = (clear.lowerBound + clear.upperBound) / 2 - box.midY * picture.height
            y = min(max(wanted, view.height - picture.height), 0)
        }
        origin = CGPoint(x: (view.width - picture.width) / 2, y: y)
    }

    func placeInPicture(_ box: CGRect) -> CGRect {
        CGRect(x: box.minX * picture.width, y: box.minY * picture.height, width: box.width * picture.width, height: box.height * picture.height)
    }

    func place(_ box: CGRect) -> CGRect {
        placeInPicture(box).offsetBy(dx: origin.x, dy: origin.y)
    }
}
