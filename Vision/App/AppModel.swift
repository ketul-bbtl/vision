import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
import Observation
import UIKit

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
nonisolated struct Exchange: Equatable {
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

    /// What the app is doing right now, as the orb shows it.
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
        didSet {
            if isMuted { speaker.stop() }
            call?.setMuted(isMuted)
        }
    }

    private(set) var isSpeaking = false
    private(set) var microphone: Microphone = .off
    /// Who has the word, the wearer or the app, while the phone itself listens.
    private var conversation = Conversation()
    /// The same while the microphone goes live to the voice service.
    private var talk = LiveTalk()
    /// The question so far, while it is being asked.
    var heard: String { talk.heard.isEmpty ? conversation.heard : talk.heard }
    private(set) var exchange: Exchange?
    /// A short message about the microphone.
    private(set) var notice: String?
    /// Set when a question needs Claude and it is not on yet, so its screen opens.
    var isAskingForClaude = false
    /// Set when the microphone is turned on for the first time and could go live to LiveKit.
    var isAskingForLiveVoice = false
    /// How loud the wearer is. Read once per drawn frame, so it is not observed.
    var voiceLevel: Double { call?.level ?? listener.level }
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
        if conversation.isWaiting || !talk.heard.isEmpty { return .hearing }
        if current?.outcome == .lookingUp || isAwaitingAnswer { return .lookingUp }
        if isSpeaking { return .speaking }
        if glasses.phase == .paused || !glasses.hasPicture { return .paused }
        return sighting == nil ? .looking : .seeing
    }

    private var closed: Scan?

    @ObservationIgnored let video: VideoOutput
    let session: Session
    let voice: VoiceChoice
    @ObservationIgnored private let speaker: Speaker
    @ObservationIgnored private let listener: Listener
    /// The call with the voice service, while there is one. Then the phone itself does not listen or speak.
    @ObservationIgnored private var call: LiveVoice?
    @ObservationIgnored private var pass: VoicePass?
    /// Ends the last call, and begins the next in time.
    @ObservationIgnored private var hangUp: Task<Void, Never>?
    /// The right microphone is open, though the voice service may not listen yet.
    @ObservationIgnored private var isSoundOpen = false
    @ObservationIgnored private var newsTask: Task<Void, Never>?
    @ObservationIgnored private var renewTask: Task<Void, Never>?
    @ObservationIgnored private var heardTask: Task<Void, Never>?
    /// When the call broke and was begun again.
    @ObservationIgnored private var breaks: [Date] = []
    /// How many pictures the conversation holds since the call began, as Tessera takes no more than 40.
    @ObservationIgnored private var picturesSent = 0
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
    /// What came while the wearer was speaking. Only said if that was nothing after all.
    @ObservationIgnored private var heldSpeech: String?
    /// The voice is about to begin, and when it last ended.
    @ObservationIgnored private var isAboutToSpeak = false
    /// The first sound of what it says now, and the last sound of what it said before.
    @ObservationIgnored private var beganAt: Date?
    @ObservationIgnored private var spokeAt = Date.distantPast
    /// Remembered between sessions, so the microphone can open before the camera does. Until someone has
    /// chosen, the phone opens ready to talk. On the glasses an open microphone makes all sound call
    /// quality, so there it waits to be asked for.
    @ObservationIgnored private var wantsMicrophone: Bool {
        get { UserDefaults.standard.object(forKey: "microphone") as? Bool ?? (glasses.source == .phone) }
        set { UserDefaults.standard.set(newValue, forKey: "microphone") }
    }
    @ObservationIgnored private var captureTask: Task<Void, Never>?
    @ObservationIgnored private var lastSighting = ContinuousClock.now
    @ObservationIgnored private let scanner: ScanEngine
    /// Siri began this conversation, and nobody looks at the iPhone. It ends with the microphone.
    private(set) var isHandsFree = false
    /// The call that Siri asked for, see "Siri".
    @ObservationIgnored private var phoneCall: PhoneCall?
    @ObservationIgnored private var ringing: BackgroundTime?
    @ObservationIgnored private var ringTask: Task<Void, Never>?
    @ObservationIgnored private var greetTask: Task<Void, Never>?
    let glasses: GlassesConnection

    init(session: Session, voice: VoiceChoice = VoiceChoice()) {
        self.session = session
        self.voice = voice
        let (events, feed) = AsyncStream.makeStream(of: ScanEngine.Event.self)
        let scanner = ScanEngine { feed.yield($0) }
        let (spoken, spokenFeed) = AsyncStream.makeStream(of: Speaker.Event.self)
        let talk = TalkAudio()
        speaker = Speaker(natural: voice.natural, talk: talk) { spokenFeed.yield($0) }
        let (speech, speechFeed) = AsyncStream.makeStream(of: Listener.Event.self)
        listener = Listener(talk: talk) { speechFeed.yield($0) }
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
        // Left over if the app was closed while it listened.
        ListeningStatus.hide()
    }

    /// The phone opens with the orb, and its camera is added when it is wanted. Someone who wears the
    /// glasses has no hand free for that, so their camera is on from the start.
    ///
    /// `isForSiri` turns the microphone on without a question, because nobody looks at the iPhone.
    func connect(to source: GlassesConnection.Source, isForSiri: Bool = false) {
        scanner.warmUp()
        speaker.warmUp()
        voice.warmUp()
        glasses.connect(to: source, withCamera: source == .glasses) { [weak self] in
            guard let self, isForSiri || wantsMicrophone else { return }
            guard isForSiri || !mustAskForLiveVoice else { return isAskingForLiveVoice = true }
            turnMicrophoneOn(holdingCamera: false)
            // The camera follows once the microphone has its sound. The voice service can take longer.
            while microphone != .off, microphone != .on, !isSoundOpen, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
        }
        // The ERP's settings may have changed since the app was opened.
        Task { await session.refresh() }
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
        if isHandsFree { endHandsFree() }
        captureTask?.cancel()
        notice = nil
        sighting = nil
        closed = nil
        currentID = nil
        capture = .none
        // The next session starts a new conversation.
        let (erp, last) = (session.erp, hangUp)
        // The iPhone may be locked, and nothing may stay open at LiveKit or Tessera.
        let time = BackgroundTime("End the conversation")
        Task {
            await erp.endConversation()
            await last?.value
            time.end()
        }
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
        call?.hush()
    }

    /// For the voice page, also while the answers are muted.
    func hearVoice() {
        conversation.startOver()
        say("Steel bolts, 8 mm. 240 in stock, rack B-4. Price 1,250 rupees.")
    }

    func sayAgain() {
        conversation.startOver()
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
        guard wantsMicrophone else {
            closeMicrophone()
            if isHandsFree { endHandsFree() }
            return
        }
        guard !mustAskForLiveVoice else { return isAskingForLiveVoice = true }
        turnMicrophoneOn()
    }

    private func turnMicrophoneOn(holdingCamera: Bool = AudioRoute.isOnBluetooth) {
        breaks = []
        microphone = .starting
        let last = microphoneTask
        microphoneTask = Task {
            await last?.value
            guard !Task.isCancelled else { return }
            await openMicrophone(holdingCamera: holdingCamera)
        }
    }

    private func openMicrophone(holdingCamera: Bool) async {
        microphone = .starting
        isSoundOpen = false
        notice = nil
        // The last call still has the sound.
        await hangUp?.value
        guard !Task.isCancelled else { return }
        if session.offersLiveVoice, session.usesLiveVoice == true {
            do {
                try await openCall(holdingCamera: holdingCamera)
                microphone = .on
                listen()
                if glasses.phase == .live { show(notice: invitation) }
                return
            } catch {
                guard !Task.isCancelled else { return }
                // The phone's own voice goes on in the same conversation.
            }
            await hangUp?.value
            guard !Task.isCancelled else { return }
        }
        await openPhonesMicrophone(holdingCamera: holdingCamera, isFallback: session.offersLiveVoice && session.usesLiveVoice == true)
    }

    private func openPhonesMicrophone(holdingCamera: Bool, isFallback: Bool) async {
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
            if glasses.phase == .live { show(notice: isFallback ? "LiveKit is not available. The phone itself listens now" : invitation) }
        } catch {
            guard !(error is CancellationError) else { return listener.close() }
            closeMicrophone()
            show(notice: error.localizedDescription)
        }
    }

    private func closeMicrophone() {
        microphoneTask?.cancel()
        resumeTask?.cancel()
        endCall()
        listener.close()
        microphone = .off
        video.keepStills(false)
        forgetExchange()
        // It may have been waiting for a voice that nobody listens to any more.
        speaker.carryOn()
        // Turned off between two calls, when neither of them gives the sound back.
        guard let last = hangUp else { return }
        hangUp = Task {
            await last.value
            if microphone == .off, AudioRoute.isOpenForTalk { AudioRoute.closeTalk() }
        }
    }

    private var invitation: String {
        // Without echo cancelling the microphone rests while the app speaks.
        if call == nil, !listener.hearsWhileSpeaking { return "Microphone is on. Speak when the app is quiet" }
        if session.isClaudeReady { return "Claude is listening. Say anything" }
        return switch current?.outcome {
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

    private func forgetExchange() {
        if talk.question != nil || isSpeaking { call?.hush() }
        talk.forget()
        dropAnswer()
        conversation.startOver()
        heldSpeech = nil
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
        if let call { return call.expect(Question.vocabulary(for: subject)) }
        guard !isSpeaking || listener.hearsWhileSpeaking else { return }
        listener.listen(for: Question.vocabulary(for: subject))
    }

    /// What the wearer speaks over. "Stop" can also come just after the last word. Who speaks right
    /// after the first one has heard nothing of the answer yet, and is still asking.
    private var turn: Conversation.App {
        if isAwaitingAnswer || isAboutToSpeak || isSpeaking && Date.now.timeIntervalSince(beganAt ?? .now) < 1 { return .working }
        return isSpeaking || Date.now.timeIntervalSince(spokeAt) < 1 ? .speaking : .quiet
    }

    private func handle(_ event: Listener.Event) {
        note(event)
        guard microphone == .on else { return }
        switch conversation.hear(event, while: turn) {
        case .hold:
            notice = nil
            speaker.hold()
            listener.appHolds()
        case .carryOn:
            carryOn()
        case .beQuiet:
            // The last answer can still be repeated.
            heldSpeech = nil
            dropAnswer()
            speaker.stop()
            listen()
        case .answer(let question):
            note("answers \(question)")
            heldSpeech = nil
            speaker.stop()
            answer(question)
        }
        if case .stopped(let reason) = event {
            if isHandsFree {
                SiriLog.note("The microphone stopped")
                return endSession()
            }
            closeMicrophone()
            show(notice: reason)
        }
    }

    private func carryOn() {
        if let text = heldSpeech {
            heldSpeech = nil
            say(text)
        } else {
            speaker.carryOn()
            listener.appCarriesOn()
        }
    }

    /// Cancelling the task also cancels the question at Tessera, see `TesseraChat`.
    private func dropAnswer() {
        answerTask?.cancel()
        checkingTask?.cancel()
        waitingFor = nil
        exchange = nil
    }

    private func answer(_ question: String) {
        dropAnswer()
        let canAskClaude = session.isClaudeReady
        if canAskClaude, Question.isAboutTheView(question) || Question.isAboutMovement(question) { return ask(question) }
        switch Question.reply(to: question, about: subject) {
        // One word can fit the record while the question is about something else.
        case .answer where canAskClaude && Question.isAboutMore(question, than: subject): ask(question)
        case .answer(let answer): reply(answer, to: question)
        // The picture may hold it, such as the total of an invoice the ERP does not have yet.
        case .needsScan where canAskClaude: ask(question)
        case .needsScan: reply("Look at a product or an invoice first.", to: question)
        case .notInRecord where !canAskClaude: reply("The ERP record does not say.", to: question)
        case .sayAgain where lastAnswer != nil || current != nil: sayAgain()
        // Greetings and other talk too: Tessera and Claude decide what to say, not the app.
        case .notAQuestion where !canAskClaude, .sayAgain where !canAskClaude: listen()
        case .notInRecord, .unknown, .notAQuestion, .sayAgain: ask(question)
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
        let erp = session.erp

        answerTask?.cancel()
        waitingFor = id
        exchange = Exchange(question: text)
        tellWhenSlow(id)
        answerTask = Task {
            question.pictures = await pictures(for: text, photo: photo)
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

    /// What the wearer sees, when that helps.
    private func pictures(for text: String, photo: CGImage?) async -> [ChatQuestion.Picture] {
        let wantsStills = Question.isAboutMovement(text)
        guard wantsStills || current == nil && Question.isAsking(text) || Question.isAboutTheView(text) || Question.isAboutLooks(text) else { return [] }
        let stills = wantsStills ? video.recentStills() : []
        // One still says no more than a picture of now.
        guard stills.count < 2 else { return stills }
        var jpeg = await video.picture()
        if jpeg == nil, let photo { jpeg = VideoOutput.jpeg(of: CIImage(cgImage: photo)) }
        return jpeg.map { [.init(jpeg: $0)] } ?? []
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
        if !isMuted, !conversation.isWaiting { say("Checking.") }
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
            guard !Task.isCancelled, !isSpeaking, !isAboutToSpeak, exchange == shown else { return }
            exchange = nil
            talk.forget()
        }
    }

    /// The microphone stays open, so the wearer can interrupt. Only where the app would hear
    /// itself does it rest.
    private func say(_ text: String) {
        if let call {
            talk.forget()
            exchange = nil
            return call.say(text)
        }
        // Never talk over the wearer.
        if conversation.isWaiting { return heldSpeech = text }
        if !listener.hearsWhileSpeaking { listener.pause() }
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
        note(event)
        switch event {
        case .preparing:
            isAboutToSpeak = true
            beganAt = nil
            if listener.hearsWhileSpeaking { listener.appWillSpeak() }
        case .started(let words, let length):
            resumeTask?.cancel()
            if beganAt == nil { beganAt = .now }
            isAboutToSpeak = false
            isSpeaking = true
            // The microphone may be back already, if this voice took long to begin.
            if listener.hearsWhileSpeaking { listener.appSays(words, length: length) } else { listener.pause() }
        case .word: lastWord = .now
        case .ended:
            isAboutToSpeak = false
            isSpeaking = false
            spokeAt = .now
            listener.appIsQuiet()
            if exchange?.answer != nil { clearExchange(after: .seconds(4)) }
            // Long enough for the last word to fade from the room.
            resume(after: .milliseconds(250))
        }
    }

    // MARK: - Live voice

    private var mustAskForLiveVoice: Bool { session.offersLiveVoice && session.usesLiveVoice == nil }

    /// The answer to the question when the microphone is first turned on. `nil` when the wearer chose
    /// neither, and then the microphone stays off.
    func answerLiveVoiceQuestion(_ isOn: Bool?) {
        isAskingForLiveVoice = false
        guard let isOn else { return wantsMicrophone = false }
        session.useLiveVoice(isOn)
        turnMicrophoneOn()
    }

    /// From the voice page.
    func useLiveVoice(_ isOn: Bool) {
        guard isOn != session.usesLiveVoice else { return }
        session.useLiveVoice(isOn)
        guard microphone != .off else { return }
        closeMicrophone()
        turnMicrophoneOn()
    }

    private func openCall(holdingCamera: Bool) async throws {
        let erp = session.erp
        let pass = try await erp.startVoice()
        let (news, feed) = AsyncStream.makeStream(of: LiveTalk.Event.self)
        let call = LiveVoice { [weak self] in await self?.context(for: $0) ?? LiveContext() } report: { feed.yield($0) }
        do {
            try Task.checkCancellation()
            try await call.join(pass)
            if holdingCamera {
                sighting = nil
                try await glasses.withoutCamera { try await call.openMicrophone() }
            } else {
                try await call.openMicrophone()
            }
            isSoundOpen = true
            try await call.waitForService()
            try Task.checkCancellation()
        } catch {
            feed.finish()
            // The phone's own microphone follows, unless the wearer has turned it off.
            let isFollowed = !Task.isCancelled
            hangUp = Task {
                await call.leave(keepingAudio: isFollowed)
                await erp.endVoice(pass.session.id)
            }
            throw error
        }
        call.setMuted(isMuted)
        self.call = call
        self.pass = pass
        talk = LiveTalk()
        picturesSent = 0
        // One after another, so that words stay in order. It ends with the call.
        newsTask = Task { [weak self, weak call] in
            for await event in news {
                guard let self, let call, self.call === call else { return }
                handle(event)
            }
        }
        renewTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self else { return }
                if mustRenew { return begin(anew: picturesSent >= 30) }
            }
        }
    }

    private func endCall(keepingAudio: Bool = false) {
        guard let call, let pass else { return }
        self.call = nil
        self.pass = nil
        newsTask?.cancel()
        renewTask?.cancel()
        heardTask?.cancel()
        talk = LiveTalk()
        isSpeaking = false
        let erp = session.erp
        hangUp = Task {
            await call.leave(keepingAudio: keepingAudio)
            await erp.endVoice(pass.session.id)
        }
    }

    /// A call lasts about an hour. The next one begins while nobody speaks, or a minute before the end.
    private var mustRenew: Bool {
        guard let end = pass?.end else { return false }
        let left = end.timeIntervalSinceNow
        return left < 60 || (left < 600 || picturesSent >= 30) && talk.isIdle
    }

    /// Hangs up and calls again, in the same conversation unless that is nearly full.
    private func begin(anew: Bool = false) {
        endCall(keepingAudio: true)
        let erp = session.erp
        microphoneTask = Task {
            if anew { await erp.endConversation() }
            // Turned off in the meantime.
            guard !Task.isCancelled else { return }
            await openMicrophone(holdingCamera: false)
        }
    }

    /// The voice service asks what goes with a question, right after the wearer has finished it.
    private func context(for text: String) async -> LiveContext {
        clearTask?.cancel()
        heardTask?.cancel()
        talk.asks(text)
        exchange = talk.exchange
        let photo = current?.photo
        if let answer = answerFromTheScreen(to: text) { return LiveContext(answer: answer) }
        let context = LiveContext(scan: current?.code, pictures: await pictures(for: text, photo: photo))
        picturesSent += context.pictures.count
        return context
    }

    /// The same that the phone answers by itself, see `answer`. Everything else goes to Claude.
    private func answerFromTheScreen(to question: String) -> String? {
        if Question.isAboutTheView(question) || Question.isAboutMovement(question) { return nil }
        switch Question.reply(to: question, about: subject) {
        case .answer(let answer) where !Question.isAboutMore(question, than: subject): return answer
        case .sayAgain:
            if let lastAnswer { return lastAnswer }
            guard let current, case .found(let record) = current.outcome else { return nil }
            return SpokenAnswer.text(for: record, matches: current.matches)
        default: return nil
        }
    }

    private func handle(_ event: LiveTalk.Event) {
        talk.take(event)
        switch event {
        case .hearing(_, _, let isFinal):
            heardTask?.cancel()
            guard isFinal else { return }
            // "Stop" and the like are never answered.
            heardTask = Task {
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled { talk.forgetHeard() }
            }
        case .saying:
            lastWord = .now
            guard let now = talk.exchange else { return }
            clearTask?.cancel()
            exchange = now
            if let answer = now.answer { lastAnswer = answer }
        case .turn(let turn):
            isSpeaking = turn == .speaking
            // Without an answer, it was stopped.
            if turn == .listening { clearExchange(after: .seconds(4)) }
        case .ended(.closed) where talk.wasSilent():
            // Asked for again by hand, because a call is paid by the minute.
            if isHandsFree {
                SiriLog.note("Ended, because nobody spoke")
                return endSession()
            }
            closeMicrophone()
            show(notice: "Microphone is off, because nobody spoke. Tap it to talk again")
        case .ended:
            breaks = breaks.filter { Date.now.timeIntervalSince($0) < 300 } + [.now]
            guard breaks.count < 4 else {
                // It keeps breaking, so the phone itself listens until the microphone is turned on again.
                endCall(keepingAudio: true)
                microphoneTask = Task {
                    await hangUp?.value
                    guard !Task.isCancelled else { return }
                    await openPhonesMicrophone(holdingCamera: false, isFallback: true)
                }
                return
            }
            begin()
        }
    }

    // MARK: - Siri

    /// How long it rings. iOS lets the app run for about half a minute without a window.
    private static let ringTime: Duration = .seconds(20)

    /// Siri was asked for a conversation, and the iPhone may be locked. Returns once it rings.
    func ring() async throws {
        noteSiri("Asked to call")
        try checkHandsFree()
        let call = phoneCall ?? PhoneCall { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        phoneCall = call
        // Until it is answered nothing else keeps the app running.
        let time = BackgroundTime("Ring")
        do { try await call.ring() } catch {
            time.end()
            throw error
        }
        ringing = time
        SiriLog.note("It rings")
        ringTask?.cancel()
        ringTask = Task {
            try? await Task.sleep(for: Self.ringTime)
            guard !Task.isCancelled, !call.isAnswered else { return }
            SiriLog.note("Nobody answered")
            call.finish(.unanswered)
            stopRinging()
        }
    }

    /// To try it without Siri, with time to lock the iPhone.
    func ringSoon() async {
        let time = BackgroundTime("Ring soon")
        try? await Task.sleep(for: .seconds(5))
        do { try await ring() } catch { SiriLog.note((error as? SiriProblem)?.text ?? error.localizedDescription) }
        time.end()
    }

    private func stopRinging() {
        ringTask?.cancel()
        ringing?.end()
        ringing = nil
    }

    private func handle(_ event: PhoneCall.Event) {
        switch event {
        case .answered:
            SiriLog.note("Answered")
            ringTask?.cancel()
            // iOS sometimes does not tell that the sound is on. Then it is tried all the same.
            ringTask = Task {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                SiriLog.note("iOS did not turn the sound on. Trying anyway")
                takeCall()
            }
        case .hasSound:
            SiriLog.note("iOS turned the sound on")
            takeCall()
        case .ended:
            SiriLog.note("Hung up")
            stopRinging()
            if isHandsFree { endSession() }
        }
    }

    private func takeCall() {
        guard let phoneCall, phoneCall.isAnswered, !isHandsFree else { return }
        ringTask?.cancel()
        // Signed out while it rang.
        guard HandsFree.problem(for: session) == nil else {
            phoneCall.finish(.failed)
            return stopRinging()
        }
        isHandsFree = true
        Task {
            let isHeard = await converse()
            if isHeard { greet() } else if isHandsFree { endSession() }
            stopRinging()
        }
    }

    /// The same without a call. iOS may not allow that while the iPhone is locked, and then it rings.
    func listenWithoutRinging() async throws {
        noteSiri("Asked to listen without a call")
        try checkHandsFree()
        let wasIdle = glasses.phase == .idle
        do { try ListeningStatus.show() } catch { SiriLog.note("No Live Activity: \(Self.code(of: error))") }
        isHandsFree = true
        if await openSound(), await converse() {
            SiriLog.note("It listens without a call")
            return greet()
        }
        // Siri was asked to stop, or the wearer has.
        guard isHandsFree else { return }
        SiriLog.note("It cannot listen without a call")
        if wasIdle { endSession() } else { endHandsFree() }
        if AudioRoute.isOpenForTalk { AudioRoute.closeTalk() }
        try await ring()
    }

    /// Siri still has the sound for a moment.
    private func openSound() async -> Bool {
        for attempt in 1...6 {
            do {
                try AudioRoute.openForTalk()
                SiriLog.note("Sound is on, try \(attempt)")
                return true
            } catch {
                SiriLog.note("No sound, try \(attempt): \(Self.code(of: error))")
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return false
    }

    private func checkHandsFree() throws {
        if let problem = HandsFree.problem(for: session) {
            SiriLog.note("Not ready: \(problem)")
            throw SiriProblem(problem)
        }
        if isHandsFree || microphone == .on { throw SiriProblem("Brainbean Lens is already listening.") }
    }

    /// Opens the microphone for someone who does not look at the iPhone. The phone mode without the camera
    /// is there at once, and its sound goes through the glasses too when they are connected.
    /// - Returns: True once sound comes in.
    private func converse() async -> Bool {
        // Nobody would hear the answers.
        isMuted = false
        isSoundOpen = false
        if glasses.phase == .idle {
            connect(to: .phone, isForSiri: true)
        } else if microphone == .off {
            turnMicrophoneOn()
        }
        let start = ContinuousClock.now
        var hasBegun = false
        while microphone != .on, !isSoundOpen {
            if microphone != .off { hasBegun = true }
            let patience: Duration = hasBegun ? .seconds(45) : .seconds(5)
            guard isHandsFree, !(hasBegun && microphone == .off), ContinuousClock.now - start < patience else {
                SiriLog.note("The microphone did not open. \(notice ?? glasses.problem ?? "")")
                return false
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        SiriLog.note("Microphone is open. On Bluetooth: \(AudioRoute.isOnBluetooth)")
        return true
    }

    /// Says when to begin. LiveKit can need some seconds after the microphone is open.
    private func greet() {
        greetTask?.cancel()
        greetTask = Task {
            while microphone == .starting, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
            guard !Task.isCancelled, isHandsFree else { return }
            guard microphone == .on else {
                SiriLog.note("The microphone did not stay open. \(notice ?? "")")
                return endSession()
            }
            SiriLog.note("Ready. With LiveKit: \(call != nil)")
            say("Claude is listening.")
        }
    }

    private func endHandsFree() {
        isHandsFree = false
        greetTask?.cancel()
        phoneCall?.finish()
        ListeningStatus.hide()
    }

    private func noteSiri(_ text: String) {
        let app = UIApplication.shared
        SiriLog.note("\(text). On screen: \(app.applicationState == .active). Locked: \(!app.isProtectedDataAvailable)")
    }

    private static func code(of error: any Error) -> String {
        let error = error as NSError
        return "\(error.domain) \(error.code)"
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
        guard id == currentID else { return }
        // The names on it are now worth expecting.
        listen()
        speak(scans[index])
    }

    private func speak(_ scan: Scan, evenIfMuted: Bool = false) {
        // The answer to a question matters more.
        guard !isAwaitingAnswer || evenIfMuted else { return }
        guard evenIfMuted || !isMuted else { return listen() }
        switch scan.outcome {
        case .lookingUp: break
        case .found(let record): say(SpokenAnswer.text(for: record, matches: scan.matches))
        case .notFound: say(SpokenAnswer.notFound(scan.code))
        case .failed(let reason): say(reason)
        }
    }

    private func note(_ event: Any) {
        #if DEBUG
        if let event = event as? Speaker.Event, case .word = event { return }
        PretendMicrophone.note("\(event)")
        #endif
    }

    #if DEBUG
    /// Asks recorded questions one after another, each once the last answer has been given. See the README.
    func rehearse(_ questions: [URL]) {
        let arguments = ProcessInfo.processInfo.arguments
        func number(after name: String) -> Double? { arguments.firstIndex(of: name).flatMap { Double(arguments[$0 + 1]) } }
        let microphone = PretendMicrophone(echo: number(after: "-echo"), noise: number(after: "-noise") ?? -65)
        listener.pretend(with: microphone)
        // Each recording is spoken this long after the app has begun to answer the one before.
        let patience = number(after: "-interrupt")
        Task {
            let wantsInvoice = arguments.contains("-invoice")
            @MainActor func isReady() -> Bool {
                guard capture == .none, case .found(let record) = current?.outcome else { return false }
                return if case .invoice = record { wantsInvoice } else { !wantsInvoice }
            }
            @MainActor func wait(until isDone: @MainActor () -> Bool) async {
                while !isDone() { try? await Task.sleep(for: .milliseconds(50)) }
            }
            await wait { isReady() }
            // Otherwise the sample video scans something new over every question.
            toggleCamera()
            if self.microphone == .off { toggleMicrophone() }
            await wait { self.microphone == .on }
            for (index, question) in questions.enumerated() {
                if let patience, index > 0 {
                    let before = lastAnswer
                    await wait { isSpeaking && !conversation.isWaiting }
                    try? await Task.sleep(for: .seconds(patience))
                    try? await microphone.say(question)
                    // Long enough for a new answer, if there is going to be one.
                    for _ in 0..<80 where lastAnswer == before { try? await Task.sleep(for: .milliseconds(100)) }
                    continue
                }
                await wait { !isSpeaking && !isAboutToSpeak && !conversation.isWaiting && !isAwaitingAnswer }
                try? await Task.sleep(for: .seconds(1))
                try? await microphone.say(question)
                try? await Task.sleep(for: .seconds(3))
            }
            await wait { !isSpeaking && !isAboutToSpeak && !conversation.isWaiting && !isAwaitingAnswer }
            try? await Task.sleep(for: .seconds(1))
            note("finished")
        }
    }
    #endif
}
