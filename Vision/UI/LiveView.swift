import SwiftUI

/// The video fills the whole screen while looking. When something is read, the photo of it
/// travels from its place in the video into the result, which rises over the lower part. The
/// result can be pulled down to its title, to see the video again, and back up.
/// Controls float above both as glass: say again, camera, the live code, microphone and cancel
/// in one bar at the bottom, and everything else behind the three dots at the top.
struct LiveView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var travel
    @State private var isShowingRecent = false
    @State private var isShowingClaude = false
    @State private var isShowingVoice = false
    @State private var isTypingCode = false
    /// True from a result until it is closed, so later scans reuse the same layout.
    @State private var hasResult = false

    /// How much of the screen the video keeps once there is a result, status bar included.
    private static let videoHeight: CGFloat = 336
    private static let sheetCorner: CGFloat = 32
    /// The control bar and the gap above it, without the home indicator.
    private static let barSpace: CGFloat = 72

    /// True while the wearer keeps the result pulled down. Later scans leave it there.
    @State private var isLowered = false
    @State private var titleHeight: CGFloat = 104
    @State private var isScrolledToTop = true
    @GestureState(resetTransaction: Transaction(animation: .travel)) private var pull: Pull?

    private struct Pull {
        /// Set by the first movement: either the sheet moves or its rows scroll, never both.
        let movesSheet: Bool
        let start: CGFloat
        var distance: CGFloat = 0
    }

    private var isHeld: Bool { model.capture == .held }
    private var isOnPhone: Bool { model.glasses.source == .phone }
    private var shown: Scan? { isHeld ? nil : model.current }

    var body: some View {
        GeometryReader { screen in
            let insets = screen.safeAreaInsets
            ZStack(alignment: .top) {
                let full = CGSize(width: screen.size.width, height: screen.size.height + insets.top + insets.bottom)
                let range = Self.openTop...max(Self.openTop, full.height - insets.bottom - Self.barSpace - titleHeight)
                let top = sheetTop(in: range)
                viewport(full: full, insets: insets, sheetTop: top)
                    .frame(height: hasResult ? top + Self.sheetCorner : full.height)
                if hasResult {
                    results(openness: (range.upperBound - top) / max(range.upperBound - range.lowerBound, 1))
                        .simultaneousGesture(pulling(in: range))
                        .padding(.top, top)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                        .zIndex(1)
                }
            }
            .ignoresSafeArea()
        }
        .overlay(alignment: .topTrailing) { options }
        .overlay(alignment: .bottom) { controls }
        .animation(.travel, value: hasResult)
        .animation(.travel, value: shown?.id)
        .sensoryFeedback(trigger: model.current?.outcome) { _, outcome in
            switch outcome {
            case .found: .success
            case .notFound, .failed: .warning
            case .lookingUp, nil: nil
            }
        }
        .sheet(isPresented: $isShowingRecent) { RecentView() }
        .sheet(isPresented: $isShowingClaude) { ClaudeKeyView() }
        .sheet(isPresented: $isShowingVoice) { VoiceView() }
        .sheet(isPresented: $isTypingCode) { TypeCodeView() }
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
            isShowingClaude = true
        }
        .onChange(of: shown?.id) { _, id in
            guard id != nil else { return }
            if !hasResult { isLowered = false }
            hasResult = true
        }
        .onChange(of: model.currentID) { _, id in
            if id == nil { hasResult = false }
            // Picked from the list, so the wearer wants to read it.
            if id != nil, isShowingRecent || isTypingCode { isLowered = false }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { model.startScanning() }
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    // MARK: - Result

    /// Where the top of the sheet is when it is open.
    private static var openTop: CGFloat { videoHeight - sheetCorner }

    private func restingTop(in range: ClosedRange<CGFloat>) -> CGFloat {
        isLowered ? range.upperBound : range.lowerBound
    }

    private func sheetTop(in range: ClosedRange<CGFloat>) -> CGFloat {
        guard let pull, pull.movesSheet else { return restingTop(in: range) }
        // Past either end it gives a little, then holds.
        let wanted = restingTop(in: range) + pull.distance
        let held = min(max(wanted, range.lowerBound), range.upperBound)
        return held + (wanted - held) * 0.12
    }

    private func pulling(in range: ClosedRange<CGFloat>) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($pull) { value, pull, _ in
                var now = pull ?? Pull(movesSheet: movesSheet(value, in: range), start: value.translation.height)
                now.distance = value.translation.height - now.start
                pull = now
            }
            .onEnded { value in
                // `pull` may be gone by now, so this asks again instead of reading it.
                guard movesSheet(value, in: range) else { return }
                // A quick flick counts as far as it would have carried.
                let end = restingTop(in: range) + value.predictedEndTranslation.height
                lower(end > (range.lowerBound + range.upperBound) / 2)
            }
    }

    /// The title always moves the sheet. The rows do too, once there is nothing above them to
    /// scroll back to.
    private func movesSheet(_ value: DragGesture.Value, in range: ClosedRange<CGFloat>) -> Bool {
        let isOnTitle = value.startLocation.y < restingTop(in: range) + titleHeight
        let isDownFromTop = isScrolledToTop && value.translation.height > abs(value.translation.width)
        return isLowered || isOnTitle || isDownFromTop
    }

    private func lower(_ isDown: Bool) {
        withAnimation(.travel) { isLowered = isDown }
    }

    /// Shows that the sheet can be pulled, and does the same with a tap.
    private var handle: some View {
        Button { lower(!isLowered) } label: {
            Capsule()
                .fill(Color.quiet.opacity(0.35))
                .frame(width: 38, height: 5)
                .frame(width: 110, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isLowered ? "Show the details" : "Hide the details")
    }

    /// The surface stays put while one result replaces another on it.
    private func results(openness: CGFloat) -> some View {
        ZStack(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: Self.sheetCorner, topTrailingRadius: Self.sheetCorner)
                .fill(Color.sheet)
                // A white invoice in the video still needs an edge against the card.
                .shadow(color: .black.opacity(0.16), radius: 14, y: -3)
            if let shown {
                ResultCard(scan: shown, travel: travel, openness: openness, canScroll: !isLowered && pull?.movesSheet != true, titleHeight: $titleHeight, isScrolledToTop: $isScrolledToTop)
                    .id(shown.id)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 24)), removal: .opacity))
            }
            if isLowered {
                Color.clear
                    .frame(height: titleHeight)
                    .contentShape(.rect)
                    .onTapGesture { lower(false) }
                    .accessibilityHidden(true)
            }
            handle
        }
    }

    // MARK: - Floating controls

    private var controls: some View {
        VStack(spacing: 16) {
            if !model.heard.isEmpty || model.exchange != nil {
                TalkPanel(question: model.heard.isEmpty ? model.exchange?.question ?? "" : model.heard, answer: model.heard.isEmpty ? model.exchange?.answer : nil)
                    .padding(.bottom, titleSpace)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 16)))
            } else if let note {
                Text(note)
                    .font(.callout.weight(.medium))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .glass()
                    .padding(.bottom, titleSpace)
                    .id(note)
                    .transition(.opacity.animation(.easeOut(duration: 0.12)))
            }
            HStack(spacing: 0) {
                barButton("Say again", icon: "arrow.counterclockwise", action: model.sayAgain)
                    .disabled(model.current == nil)
                Spacer(minLength: 6)
                barButton(
                    model.glasses.isCameraOn ? "Turn camera off" : "Turn camera on",
                    icon: model.glasses.isCameraOn ? "video" : "video.slash",
                    action: model.toggleCamera
                )
                Spacer(minLength: 6)
                liveCode
                Spacer(minLength: 6)
                barButton(
                    model.microphone == .off ? "Turn microphone on" : "Turn microphone off",
                    icon: model.microphone == .off ? "mic.slash" : "mic",
                    isLit: model.microphone == .on,
                    action: model.toggleMicrophone
                )
                Spacer(minLength: 6)
                barButton(model.isAwaitingAnswer ? "Stop the question" : model.current == nil ? "End session" : "Close result", icon: "xmark") {
                    // Closes the top thing: first an open question, then the result, then the session.
                    if model.isAwaitingAnswer { model.dropQuestion() } else if model.current == nil { model.endSession() } else { model.closeResult() }
                }
            }
            .frame(maxWidth: 400)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
        .animation(.settle, value: note)
        .animation(.settle, value: model.heard)
        .animation(.settle, value: model.exchange)
        .animation(.travel, value: model.activity)
    }

    /// Keeps messages off the title of a lowered result.
    private var titleSpace: CGFloat { hasResult && isLowered ? titleHeight : 0 }

    /// What to do next, when the screen does not already say it.
    private var note: String? {
        if model.microphone == .starting { return "Starting the microphone" }
        if let notice = model.notice { return notice }
        if model.glasses.phase == .paused { return isOnPhone ? "The camera is paused" : "Paused. Tap the glasses to resume" }
        if hasResult || model.current != nil { return nil }
        if !model.glasses.isCameraOn { return "Camera is off" }
        if !model.glasses.hasPicture { return "Starting the camera" }
        if model.closedInView != nil { return "Already read. Tap below to open it" }
        if model.sighting != nil { return "Hold still" }
        switch (model.session.rules.barcodes, model.session.rules.invoices != nil) {
        case (true, false): return isOnPhone ? "Point at a barcode" : "Look at a barcode"
        case (false, true): return isOnPhone ? "Point at an invoice number" : "Look at an invoice number"
        case (false, false): return model.session.canTypeInvoice ? "Type an invoice number from the menu" : "Scanning is not set up for your ERP yet"
        case (true, true): break
        }
        return isOnPhone ? "Point at a barcode or an invoice number" : "Look at a barcode or an invoice number"
    }

    private var options: some View {
        Menu {
            Section(model.glasses.name) {
                Button("Recent scans", systemImage: "clock") { isShowingRecent = true }
                    .disabled(model.scans.isEmpty)
                Button("Type a code", systemImage: "keyboard") { isTypingCode = true }
                    .disabled(!model.session.canTypeBarcode && !model.session.canTypeInvoice)
                Toggle("Speak answers", systemImage: "speaker.wave.2", isOn: speaksAnswers)
                Button("Voice", systemImage: "waveform") { isShowingVoice = true }
            }
            if model.session.user != nil {
                Section {
                    Button(model.session.isClaudeReady ? "Claude is on" : "Turn on Claude", systemImage: "key") { isShowingClaude = true }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .rotationEffect(.degrees(90))
                .frame(width: 44, height: 44)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glass(in: .circle, interactive: true)
        .accessibilityLabel("Options")
        .padding(.trailing, 14)
        .padding(.top, 4)
    }

    /// Only the buttons answer it. Whoever taps next to it is asked again with the next tap on the microphone.
    private var isAskingForLiveVoice: Binding<Bool> {
        Binding(get: { model.isAskingForLiveVoice }, set: { if !$0 { model.isAskingForLiveVoice = false } })
    }

    private var speaksAnswers: Binding<Bool> {
        Binding(get: { !model.isMuted }, set: { model.isMuted = !$0 })
    }

    /// Tapping it stops the voice, repeats the answer on screen, or reopens the one just closed.
    private var liveCode: some View {
        Button {
            if model.isSpeaking {
                model.stopSpeaking()
            } else if let closed = model.closedInView {
                model.open(closed)
            } else {
                model.sayAgain()
            }
        } label: {
            LiveCode(activity: model.activity, isTrouble: isTrouble, lastWord: { model.lastWord }, voiceLevel: { model.voiceLevel })
                .frame(width: 124, height: 60)
                .contentShape(.capsule)
        }
        .darkGlass()
        .accessibilityLabel(activityLabel)
        .accessibilityHint(tapMeaning)
    }

    private func barButton(_ name: String, icon: String, isLit: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.body.weight(.medium))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isLit ? AnyShapeStyle(Color.paper) : AnyShapeStyle(.primary))
                .frame(width: 50, height: 50)
                .background(Color.ink.opacity(isLit ? 1 : 0), in: .circle)
                .contentShape(.circle)
        }
        .glass(in: .circle, interactive: true)
        .accessibilityLabel(name)
    }

    private var tapMeaning: String {
        if model.isSpeaking { return "Stops the voice" }
        if model.closedInView != nil { return "Opens the result again" }
        return model.current == nil ? "" : "Says the answer again"
    }

    private var isTrouble: Bool {
        switch model.current?.outcome {
        case .notFound, .failed: model.activity == .speaking
        case .lookingUp, .found, nil: false
        }
    }

    private var activityLabel: String {
        switch model.activity {
        case .looking: "Looking"
        case .seeing: "Reading a code"
        case .lookingUp: "Looking up"
        case .speaking: "Speaking"
        case .hearing: "Listening"
        case .paused: model.glasses.isCameraOn ? "Paused" : "Camera off"
        }
    }

    // MARK: - Video

    private func viewport(full: CGSize, insets: EdgeInsets, sheetTop: CGFloat) -> some View {
        GeometryReader { space in
            // The part of the video that nothing floats over.
            let clear = insets.top...max(insets.top, sheetTop)
            let whole = VideoSpace(view: full)
            let now = hasResult
                ? VideoSpace(view: space.size, keeping: model.current?.box, in: clear)
                : VideoSpace(view: space.size)

            // The picture is laid out once, at full size, then only scaled and moved. That keeps
            // the highlight locked to the print while the screen rearranges around it.
            ZStack(alignment: .topLeading) {
                GlassesVideo(output: model.video)
                    .accessibilityLabel(isOnPhone ? "Video from the phone camera" : "Video from your glasses")
                if let sighting = model.sighting {
                    let box = whole.placeInPicture(sighting.box).insetBy(dx: -6, dy: -6)
                    Color.marker
                        .blendMode(.multiply)
                        .clipShape(.rect(cornerRadius: 4))
                        .frame(width: box.width, height: box.height)
                        .offset(x: box.minX, y: box.minY)
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
                // The last frame must not look like a live one.
                Color.paper
                    .opacity(model.glasses.hasPicture ? 0 : 1)
                    .animation(.easeOut(duration: 0.25), value: model.glasses.hasPicture)
            }
            .frame(width: whole.picture.width, height: whole.picture.height)
            .animation(.settle, value: model.sighting)
            .scaleEffect(now.picture.width / whole.picture.width, anchor: .topLeading)
            .offset(x: now.origin.x, y: now.origin.y)
            .frame(width: space.size.width, height: space.size.height, alignment: .topLeading)
            .background(Color.black)
            .clipped()
            .overlay(alignment: .top) { statusBarBlur(height: insets.top + 14) }
            .overlay {
                // Without a result, the note above the bar says it instead.
                if hasResult, !model.glasses.hasPicture {
                    Text(model.glasses.isCameraOn ? "Starting the camera" : "Camera is off")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Color.quiet)
                        .padding(.top, insets.top - Self.sheetCorner)
                        .transition(.opacity)
                }
            }
            .overlay {
                // Outside the clip, so the photo can leave the video on its way to the card.
                if isHeld, let scan = model.current, let photoBox = scan.photoBox {
                    let box = now.place(photoBox)
                    ScanPhoto(image: scan.photo)
                        .matchedGeometryEffect(id: scan.id, in: travel)
                        .frame(width: box.width, height: box.height)
                        .position(x: box.midX, y: box.midY)
                        .transition(.opacity)
                }
            }
        }
        .zIndex(isHeld ? 2 : 0)
    }

    /// Keeps the clock and battery readable over any picture.
    private func statusBarBlur(height: CGFloat) -> some View {
        Rectangle()
            .fill(.regularMaterial)
            .frame(height: height)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            .allowsHitTesting(false)
    }
}

/// What was asked and what the answer is. A solid surface, because it carries figures.
private struct TalkPanel: View {
    let question: String
    let answer: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(question)
                .font(answer == nil ? .title3.weight(.medium) : .subheadline)
                .foregroundStyle(answer == nil ? Color.ink : Color.quiet)
                .lineLimit(3)
                .truncationMode(.head)
                .contentTransition(.opacity)
            if let answer {
                Text(answer)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.ink)
                    .transition(.opacity)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(Color.sheet, in: .rect(cornerRadius: 26))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
        .accessibilityElement(children: .combine)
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
                .background(Color.paper, in: .rect(cornerRadius: 10))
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
