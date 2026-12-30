import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
import Observation

/// One thing the wearer looked at, and what the ERP said about it.
struct Scan: Identifiable {
    enum Outcome: Equatable {
        case lookingUp
        case found(ERPRecord)
        case notFound
        /// With the reason, in words for the wearer.
        case failed(String)
    }

    let id = UUID()
    let code: ScanCode
    /// Where the code was in the video. A typed code has no place and no photo.
    var box: CGRect?
    var photo: CGImage?
    var photoBox: CGRect?
    let time = Date.now
    var outcome: Outcome = .lookingUp
    /// How many records in the ERP share the code. The newest one is shown.
    var matches = 1
    /// From the first frame that showed the code to the answer being ready.
    var answerTime: Duration?
}

/// A spoken question and its answer.
struct Exchange: Equatable {
    let question: String
    /// Empty while Tessera is working on it.
    var answer: String?
}

@Observable
final class AppModel {
    enum Microphone {
        case off
        case starting
        /// Stays on, so one question can follow another without touching the phone.
        case on
    }

    /// What the photo of a new scan is doing.
    enum Capture {
        case none
        /// Held at its place in the video, so the eye catches it.
        case held
        /// Moving into the result card while the video makes room.
        case travelling
    }

    /// What the app is doing right now, as the centre of the control bar shows it.
    enum Activity {
        case looking
        /// A code is in view.
        case seeing
        case lookingUp
        case speaking
        /// The wearer is asking something.
        case hearing
        case paused
    }

    private(set) var scans: [Scan] = []
    private(set) var currentID: Scan.ID?
    /// The code in view right now, for the highlight over the video.
    private(set) var sighting: Sighting?
    private(set) var capture: Capture = .none
    var isMuted = false {
        didSet { if isMuted { speaker.stop() } }
    }

    private(set) var isSpeaking = false
    private(set) var microphone: Microphone = .off
    /// The question so far, while it is being asked.
    private(set) var heard = ""
    private(set) var exchange: Exchange?
    /// A short message about the microphone.
    private(set) var notice: String?
    /// Set when a question needs Claude and it is not on yet, so its screen opens.
    var isAskingForClaude = false
    /// How loud the wearer is. Read once per drawn frame, so it is not observed.
    var voiceLevel: Double { listener.level }
    /// When the voice began its latest word. Read once per drawn frame, so it is not observed.
    @ObservationIgnored private(set) var lastWord = Date.distantPast

    var current: Scan? { scans.first { $0.id == currentID } }

    /// The scan that was just closed, while the wearer is still looking at its code. The scanner
    /// stays quiet about a code it has answered, so this is how the wearer gets it back.
    var closedInView: Scan? {
        guard currentID == nil, let closed, sighting?.code == closed.code else { return nil }
        return closed
    }

    var activity: Activity {
        if current?.outcome == .lookingUp || isAwaitingAnswer { return .lookingUp }
        if isSpeaking { return .speaking }
        if !heard.isEmpty { return .hearing }
        if glasses.phase == .paused || !glasses.hasPicture { return .paused }
        return sighting == nil ? .looking : .seeing
    }

    private var closed: Scan?

    @ObservationIgnored let video: VideoOutput
    let session: Session
    let voice: VoiceChoice
    @ObservationIgnored private let speaker: Speaker
    @ObservationIgnored private let listener: Listener
    @ObservationIgnored private var microphoneTask: Task<Void, Never>?
    @ObservationIgnored private var answerTask: Task<Void, Never>?
    @ObservationIgnored private var checkingTask: Task<Void, Never>?
    @ObservationIgnored private var resumeTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var clearTask: Task<Void, Never>?
    /// The question Tessera is answering, and the one "Checking" was said for.
    @ObservationIgnored private var waitingFor: UUID?
    @ObservationIgnored private var saidChecking: UUID?
    /// What "say again" repeats, if it is not the record itself.
    @ObservationIgnored private var lastAnswer: String?
    /// Remembered between sessions, so the microphone can open before the camera does.
    @ObservationIgnored private var wantsMicrophone: Bool {
        get { UserDefaults.standard.bool(forKey: "microphone") }
        set { UserDefaults.standard.set(newValue, forKey: "microphone") }
    }
    @ObservationIgnored private var captureTask: Task<Void, Never>?
    @ObservationIgnored private var lastSighting = ContinuousClock.now
    @ObservationIgnored private let scanner: ScanEngine
    let glasses: GlassesConnection

    init(session: Session, voice: VoiceChoice = VoiceChoice()) {
        self.session = session
        self.voice = voice
        let (events, feed) = AsyncStream.makeStream(of: ScanEngine.Event.self)
        let scanner = ScanEngine { feed.yield($0) }
        let (spoken, spokenFeed) = AsyncStream.makeStream(of: Speaker.Event.self)
        speaker = Speaker(natural: voice.natural) { spokenFeed.yield($0) }
        let (speech, speechFeed) = AsyncStream.makeStream(of: Listener.Event.self)
        listener = Listener { speechFeed.yield($0) }
        let video = VideoOutput()
        self.scanner = scanner
        self.video = video
        glasses = GlassesConnection { sample in
            video.show(sample)
            scanner.submit(sample)
        }
        Task { [weak self] in
            for await event in events { self?.handle(event) }
        }
        Task { [weak self] in
            for await event in spoken { self?.handle(event) }
        }
        Task { [weak self] in
            for await event in speech { self?.handle(event) }
        }
        glasses.onLost = { [weak self] in self?.cleanUp() }
        // The next user may belong to another company.
        session.onEnd = { [weak self] in
            self?.endSession()
            self?.scans = []
        }
    }

    func connect(to source: GlassesConnection.Source) {
        scanner.warmUp()
        speaker.warmUp()
        voice.warmUp()
        glasses.connect(to: source) { [weak self] in
            guard let self, wantsMicrophone else { return }
            await openMicrophone(holdingCamera: false)
        }
    }

    /// Called once the live screen has settled, so the first capture does not race its entrance.
    func startScanning() {
        listen()
        guard glasses.isCameraOn else { return }
        scanner.start(lookingFor: session.rules)
    }

    func toggleCamera() {
        let on = !glasses.isCameraOn
        glasses.setCamera(on: on)
        if on {
            scanner.start(lookingFor: session.rules)
        } else {
            scanner.stop()
            video.clear()
            sighting = nil
        }
    }

    func endSession() {
        glasses.disconnect()
        cleanUp()
    }

    private func cleanUp() {
        scanner.stop()
        video.clear()
        closeMicrophone()
        speaker.stop()
        captureTask?.cancel()
        notice = nil
        sighting = nil
        closed = nil
        currentID = nil
        capture = .none
        // The next session starts a new conversation.
        let erp = session.erp
        Task { await erp.endConversation() }
    }

    /// Back to the full view through the glasses.
    func closeResult() {
        speaker.stop()
        captureTask?.cancel()
        capture = .none
        closed = current
        currentID = nil
        forgetExchange()
        listen()
    }

    func open(_ scan: Scan) {
        forgetExchange()
        currentID = scan.id
        listen()
        // The stock may have changed since. The figures shown stay until the new ones are here.
        Task { await lookUpAgain(scan) }
    }

    private func lookUpAgain(_ scan: Scan) async {
        do {
            let found = try await session.erp.lookUp(scan.code)
            guard let index = scans.firstIndex(where: { $0.id == scan.id }) else { return }
            scans[index].outcome = found.record.map(Scan.Outcome.found) ?? .notFound
            scans[index].matches = found.matches
        } catch {
            guard currentID == scan.id, case .found = scan.outcome else { return }
            show(notice: "Could not refresh. These figures are from \(scan.time.formatted(.dateTime.hour().minute())).")
        }
    }

    func stopSpeaking() {
        speaker.stop()
    }

    /// For the voice page, also while the answers are muted.
    func hearVoice() {
        say("Steel bolts, 8 mm. 240 in stock, rack B-4. Price 1,250 rupees.")
    }

    func sayAgain() {
        if let lastAnswer {
            say(lastAnswer)
        } else if let current {
            speak(current, evenIfMuted: true)
        }
    }

    /// Stops waiting for an answer. Tessera is told too, so the next question can follow at once.
    func dropQuestion() {
        speaker.stop()
        forgetExchange()
        listen()
    }

    // MARK: - Questions

    func toggleMicrophone() {
        wantsMicrophone = microphone == .off
        guard wantsMicrophone else { return closeMicrophone() }
        let last = microphoneTask
        microphoneTask = Task {
            await last?.value
            guard !Task.isCancelled else { return }
            await openMicrophone(holdingCamera: AudioRoute.isOnBluetooth)
        }
    }

    private func openMicrophone(holdingCamera: Bool) async {
        microphone = .starting
        notice = nil
        do {
            if holdingCamera {
                sighting = nil
                try await glasses.withoutCamera { try await listener.open() }
            } else {
                try await listener.open()
            }
            try Task.checkCancellation()
            microphone = .on
            listen()
            if glasses.phase == .live { show(notice: invitation) }
        } catch {
            guard !(error is CancellationError) else { return listener.close() }
            closeMicrophone()
            show(notice: error.localizedDescription)
        }
    }

    private func closeMicrophone() {
        microphoneTask?.cancel()
        resumeTask?.cancel()
        listener.close()
        microphone = .off
        video.keepStills(false)
        forgetExchange()
    }

    private var invitation: String {
        switch current?.outcome {
        case .found(.product): "Ask about the price, stock or supplier"
        case .found(.invoice): "Ask about the total, due date or an item"
        default: "Microphone is on. Ask about anything you scan"
        }
    }

    private func show(notice text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { notice = nil }
        }
    }

    /// Cancelling the task also cancels the question at Tessera, see `TesseraChat`.
    private func forgetExchange() {
        answerTask?.cancel()
        checkingTask?.cancel()
        heard = ""
        exchange = nil
        lastAnswer = nil
    }

    /// What questions are about: the result on screen, or else the last one found.
    private var subject: ERPRecord? {
        // With nothing on screen, Claude is asked about what is in view, not about an old scan.
        if current == nil, session.isClaudeReady { return nil }
        let scan = current ?? scans.first { if case .found = $0.outcome { true } else { false } }
        guard case .found(let record) = scan?.outcome else { return nil }
        return record
    }

    private func listen() {
        guard microphone == .on else { return }
        video.keepStills(session.isClaudeReady)
        guard !isSpeaking, !isAwaitingAnswer else { return }
        listener.listen(for: Question.vocabulary(for: subject))
    }

    private func handle(_ event: Listener.Event) {
        guard microphone == .on else { return }
        switch event {
        case .hearing(let text):
            if heard.isEmpty, !text.isEmpty {
                notice = nil
                exchange = nil
                answerTask?.cancel()
                checkingTask?.cancel()
            }
            heard = text
        case .question(let text):
            heard = ""
            answer(text)
        case .stopped(let reason):
            closeMicrophone()
            show(notice: reason)
        }
    }

    private func answer(_ question: String) {
        let canAskClaude = session.isClaudeReady
        if canAskClaude, Question.isAboutTheView(question) || Question.isAboutMovement(question) { return ask(question) }
        switch Question.reply(to: question, about: subject) {
        case .answer(let answer): reply(answer, to: question)
        // The picture may hold it, such as the total of an invoice the ERP does not have yet.
        case .needsScan where canAskClaude: ask(question)
        case .needsScan: reply("Look at a product or an invoice first.", to: question)
        case .notInRecord where !canAskClaude: reply("The ERP record does not say.", to: question)
        case .sayAgain: sayAgain()
        case .notAQuestion: listen()
        case .notInRecord, .unknown: ask(question)
        }
    }

    var isAwaitingAnswer: Bool {
        if let exchange { exchange.answer == nil } else { false }
    }

    /// Sends on a question the phone cannot answer, with the code on screen, and pictures only
    /// when they help.
    private func ask(_ text: String) {
        guard session.isClaudeReady || session.user == nil else {
            isAskingForClaude = true
            return reply("Turn on Claude first, and I can answer that.", to: text)
        }
        var question = ChatQuestion(text: text, scan: current?.code)
        let id = question.id
        let photo = current?.photo
        let wantsStills = Question.isAboutMovement(text)
        let wantsPicture = wantsStills || current == nil || Question.isAboutTheView(text) || Question.isAboutLooks(text)
        let erp = session.erp

        answerTask?.cancel()
        waitingFor = id
        exchange = Exchange(question: text)
        tellWhenSlow(id)
        answerTask = Task {
            if wantsStills { question.pictures = video.recentStills() }
            // One still says no more than a picture of now.
            if question.pictures.count < 2, wantsPicture {
                var jpeg = await video.picture()
                if jpeg == nil, let photo { jpeg = VideoOutput.jpeg(of: CIImage(cgImage: photo)) }
                question.pictures = jpeg.map { [.init(jpeg: $0)] } ?? []
            }
            let answer: String
            do {
                answer = try await erp.ask(question) { [weak self] in
                    Task { @MainActor in self?.sayChecking(for: id) }
                }
            } catch {
                guard !Task.isCancelled else { return }
                answer = error.localizedDescription
                if let code = (error as? TesseraProblem)?.code, code == .noClaudeKey || code == .keyRejected {
                    isAskingForClaude = true
                    await session.refresh()
                }
            }
            if !Task.isCancelled, waitingFor == id { reply(answer, to: text) }
        }
    }

    /// People wearing glasses do not see the phone, so a long wait is said out loud, once.
    private func tellWhenSlow(_ id: UUID) {
        checkingTask?.cancel()
        checkingTask = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { sayChecking(for: id) }
        }
    }

    private func sayChecking(for id: UUID) {
        guard waitingFor == id, isAwaitingAnswer, saidChecking != id else { return }
        saidChecking = id
        checkingTask?.cancel()
        if !isMuted { speaker.say("Checking.") }
    }

    private func reply(_ answer: String, to question: String) {
        checkingTask?.cancel()
        exchange = Exchange(question: question, answer: answer)
        lastAnswer = answer
        if isMuted { listen() } else { say(answer) }
        clearExchange(after: .seconds(10))
    }

    private func clearExchange(after delay: Duration) {
        let shown = exchange
        clearTask?.cancel()
        clearTask = Task {
            try? await Task.sleep(for: delay)
            if !Task.isCancelled, !isSpeaking, exchange == shown { exchange = nil }
        }
    }

    /// The microphone rests while the app speaks, so it never answers itself.
    private func say(_ text: String) {
        listener.pause()
        speaker.say(text)
        // Normally the voice says when it has ended. This is for when it never begins.
        resume(after: .seconds(4))
    }

    private func resume(after delay: Duration) {
        resumeTask?.cancel()
        resumeTask = Task {
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { listen() }
        }
    }

    private func handle(_ event: Speaker.Event) {
        switch event {
        case .started:
            resumeTask?.cancel()
            isSpeaking = true
        case .word: lastWord = .now
        case .ended:
            isSpeaking = false
            if exchange?.answer != nil { clearExchange(after: .seconds(4)) }
            // Long enough for the last word to fade from the room.
            resume(after: .milliseconds(250))
        }
    }

    // MARK: - Scanning

    private func handle(_ event: ScanEngine.Event) {
        guard glasses.phase == .live, glasses.isCameraOn else { return }
        switch event {
        case .looking(let sighting):
            // One missed frame should not make the highlight flicker.
            if sighting != nil {
                lastSighting = .now
                self.sighting = sighting
            } else if self.sighting != nil, ContinuousClock.now - lastSighting > .milliseconds(200) {
                self.sighting = nil
            }
        case .confirmed(let confirmed):
            begin(confirmed)
        }
    }

    private func begin(_ confirmed: ConfirmedScan) {
        let scan = Scan(code: confirmed.sighting.code, box: confirmed.sighting.box, photo: confirmed.photo, photoBox: confirmed.photoBox)
        scans.insert(scan, at: 0)
        // A question being asked carries on, and will be about this scan. One already asked
        // still gets its answer.
        if !isAwaitingAnswer {
            exchange = nil
            lastAnswer = nil
        }
        capture = .held
        currentID = scan.id

        // Long enough to notice the capture. The lookup is already running meanwhile.
        captureTask?.cancel()
        captureTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(160))
                capture = .travelling
                try await Task.sleep(for: .milliseconds(520))
                capture = .none
            } catch {
                // A newer scan has taken over.
            }
        }
        Task { await lookUp(scan, since: confirmed.firstSeen) }
    }

    /// For a label that is torn, dirty or out of sight.
    func lookUp(typed code: ScanCode) {
        captureTask?.cancel()
        capture = .none
        forgetExchange()
        let scan = Scan(code: code)
        scans.insert(scan, at: 0)
        currentID = scan.id
        Task { await lookUp(scan, since: .now) }
    }

    private func lookUp(_ scan: Scan, since start: ContinuousClock.Instant) async {
        do {
            let found = try await session.erp.lookUp(scan.code)
            finish(scan.id, with: found.record.map(Scan.Outcome.found) ?? .notFound, matches: found.matches, since: start)
        } catch {
            finish(scan.id, with: .failed(error.localizedDescription), since: start)
            guard (error as? TesseraProblem)?.code == .lookupNotSetUp else { return }
            // The ERP's settings have changed since the sign-in.
            await session.refresh()
            if glasses.phase == .live, glasses.isCameraOn { scanner.start(lookingFor: session.rules) }
        }
    }

    private func finish(_ id: Scan.ID, with outcome: Scan.Outcome, matches: Int = 1, since start: ContinuousClock.Instant) {
        guard let index = scans.firstIndex(where: { $0.id == id }) else { return }
        scans[index].outcome = outcome
        scans[index].matches = matches
        scans[index].answerTime = ContinuousClock.now - start
        if id == currentID { speak(scans[index]) }
    }

    private func speak(_ scan: Scan, evenIfMuted: Bool = false) {
        // Never talk over a question, or in place of its answer.
        guard (heard.isEmpty && !isAwaitingAnswer) || evenIfMuted else { return }
        guard evenIfMuted || !isMuted else { return listen() }
        switch scan.outcome {
        case .lookingUp: break
        case .found(let record): say(SpokenAnswer.text(for: record, matches: scan.matches))
        case .notFound: say(SpokenAnswer.notFound(scan.code))
        case .failed(let reason): say(reason)
        }
    }

    #if DEBUG
    /// Asks recorded questions one after another, each once the last answer has been given.
    func rehearse(_ questions: [URL]) {
        listener.isRehearsing.withLock { $0 = true }
        Task {
            let wantsInvoice = ProcessInfo.processInfo.arguments.contains("-invoice")
            @MainActor func isReady() -> Bool {
                guard capture == .none, case .found(let record) = current?.outcome else { return false }
                return if case .invoice = record { wantsInvoice } else { !wantsInvoice }
            }
            while !isReady() { try? await Task.sleep(for: .milliseconds(200)) }
            // Otherwise the sample video scans something new over every question.
            toggleCamera()
            if microphone == .off { toggleMicrophone() }
            while microphone != .on { try? await Task.sleep(for: .milliseconds(200)) }
            for question in questions {
                while isSpeaking || !heard.isEmpty || exchange?.answer == nil && exchange != nil { try? await Task.sleep(for: .milliseconds(200)) }
                try? await Task.sleep(for: .seconds(1))
                try? await listener.hear(question)
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
    #endif
}
