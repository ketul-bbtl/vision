import AVFoundation
import Speech
import Synchronization
import os

/// Turns speech into questions with Apple's recogniser, on the phone itself where it can.
///
/// Once opened, the microphone stays ready until `close()`, so the wearer can ask one question
/// after another without touching the phone, and can interrupt the app while it speaks or waits
/// for an answer. `pause()` is only for when the app would hear itself, see `hearsWhileSpeaking`.
///
/// An interruption begins with a voice over the app's own (`VoiceGate`), and the app is quiet at
/// once. Then the words decide: a question is answered, and after "okay" or nothing at all the app
/// goes on where it stopped.
///
/// While the app is quiet or waits for an answer, words alone are not enough either: in the noise of a
/// workshop the recogniser finds some where nobody speaks. There has to be a voice (`VoiceCheck`), and
/// the recogniser has to be fairly sure of them.
nonisolated final class Listener: @unchecked Sendable {
    enum Event: Sendable, Equatable {
        /// Someone speaks over the app. There are no words yet.
        case voice
        /// What has been understood so far. Empty when it was nothing after all.
        case hearing(String)
        /// The wearer has finished speaking.
        case question(String)
        case stopped(String)
    }

    /// How long a silence ends a question.
    private static let silence: TimeInterval = 0.7
    /// The same for a sentence that stops in the middle, such as "tell me about the".
    private static let thinking: TimeInterval = 2.5
    /// The same when that is not certain, see `TurnTaking.mayGoOn`.
    private static let hesitating: TimeInterval = 1.6
    /// The same after "okay" from someone who only listens, while the app waits to go on.
    private static let nodding: TimeInterval = 0.5
    /// In a noisy room it is never silent. Then no new words for this much longer end the question.
    private static let noise: TimeInterval = 1
    /// The last word often comes only with the finished sentence. This is how long to wait for it.
    private static let patience: TimeInterval = 1.5
    /// How long the app waits for words after a voice has gone, and in all, before it goes on.
    private static let doubt: TimeInterval = 2
    private static let longestDoubt: TimeInterval = 5
    /// How long the app's last word stays in the room.
    private static let echoFades: TimeInterval = 0.25
    /// How much sound before a voice is given to the recogniser too, and how much of that is not
    /// hushed. The first letters are quiet, and before them it is only the app.
    private static let lead: TimeInterval = 0.5
    private static let onset: TimeInterval = 0.2
    /// How long words can be on their way from the microphone.
    private static let delay: TimeInterval = 2.5

    /// How sure the recogniser has to be of words while the app is quiet. Names and codes get low marks
    /// too, so only what is mostly guessed is left out.
    private static let leastConfidence = 0.35

    /// How long a voice may go without a single word coming back. Doubles with each try, so a
    /// noisy room does not cause one restart after another.
    private static let deafness: TimeInterval = 3

    /// A few seconds of sound.
    private struct Stretch {
        private(set) var sound: [AVAudioPCMBuffer] = []
        private(set) var length: TimeInterval = 0
        var voiceBegan: ContinuousClock.Instant?

        mutating func add(_ buffer: AVAudioPCMBuffer, isVoice: Bool) {
            sound.append(buffer)
            length += buffer.length
            keep(8)
            if isVoice, voiceBegan == nil { voiceBegan = .now }
        }

        /// Only the last seconds of it.
        mutating func keep(_ seconds: TimeInterval) {
            while length > seconds, sound.count > 1 { length -= sound.removeFirst().length }
        }

        /// Nothing can be understood before the last seconds of it.
        mutating func hush(before seconds: TimeInterval) {
            var rest = length - seconds
            for index in sound.indices where rest > 0 {
                let length = sound[index].length
                sound[index] = sound[index].hushed(for: rest)
                rest -= length
            }
        }
    }

    /// Where the microphone's sound goes. Used on the audio thread.
    private struct Flow {
        var recognition: (any Recognition)?
        /// Sound that has not led to any words yet.
        var unheard = Stretch()
        /// Sound from between two recognitions, so that no word is lost there.
        var gap = Stretch()
        var isOpen = false
        /// The last two seconds, whatever was in them.
        var recent = Stretch()
        /// A voice that is not the app's: when it began, and when it was last heard.
        var voiceBegan = ContinuousClock.now
        var lastVoice = ContinuousClock.now
        /// Notices someone who speaks over the app.
        var gate = VoiceGate()
    }

    typealias Maker = @Sendable ([String], @escaping @Sendable (Heard) -> Void) -> any Recognition

    private let queue = DispatchQueue(label: "vision.listen", qos: .userInitiated)
    private let report: @Sendable (Event) -> Void
    private let talk: TalkAudio
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-IN"))
    private let loudness = Mutex(0.0)
    private let flow = OSAllocatedUnfairLock(uncheckedState: Flow())
    private let check = VoiceCheck()
    private static let log = Logger(subsystem: "in.brainbean.vision", category: "listen")

    // Only touched on `queue`.
    private var isOpen = false
    private var openings = 0
    private var isListening = false
    private var recognition: (any Recognition)?
    /// The newer recogniser, once iOS has it ready.
    private var newRecogniser: Maker?
    private var isPreparing = false
    private var newFailures = 0
    private var round = 0
    private var failures = 0
    /// How often the sound has been sent again since words last came back.
    private var retries = 0
    private var vocabulary: [String] = []
    /// After noise, a few different words are needed before anything is shown.
    private var isNoisy = false

    /// All that was heard in this round, the part of it that the wearer said, and that part once more
    /// in good order.
    private var latest = ""
    private var own = ""
    private var words = ""
    /// What was heard before there was any voice but the app's own, so it is an echo.
    private var echoed = ""
    private var changed = ContinuousClock.now
    /// The oldest sound in this round, and the earliest that the first words can have been said.
    private var soundBegan = ContinuousClock.now
    private var wordsBegan = ContinuousClock.now
    /// The same when the sound was given to the recogniser only later, such as for the second time.
    private var wordsBeganAtFirst = ContinuousClock.now
    /// How much of that older sound this round began with.
    private var olderSound: TimeInterval = 0
    /// How sure the recogniser is of the words of this round, if it says so.
    private var confidence: Double?
    /// The first words came while the app spoke or was about to, and whether they can be its own.
    private var isOverApp = false
    private var canBeEcho = false
    /// The words can only be the wearer's, even when no voice was noticed.
    private var isClear = false
    /// The sentence stops in the middle, so the wearer is only thinking.
    private var isUnfinished = false
    /// What the app has been told about the words of this round.
    private var reported = ""
    /// The wearer has stopped, and the finished sentence is on its way.
    private var isEnding = false

    private enum AppVoice { case quiet, preparing, speaking, held }
    private var app = AppVoice.quiet
    private var appEnded = ContinuousClock.now
    /// What it has said, for telling its echo from the wearer.
    private var script = Script()
    /// Since when the app waits to hear what a voice has to say.
    private var noticed: ContinuousClock.Instant?

    /// Speech stays on the phone where the phone can do it. Otherwise Apple's servers do.
    private var isOnPhone: Bool {
        #if targetEnvironment(simulator)
        // The simulator's own recogniser hears the same two words in everything, even silence.
        false
        #else
        recognizer?.supportsOnDeviceRecognition ?? false
        #endif
    }

    /// 0 to 1, for the picture of the voice.
    var level: Double { loudness.withLock { $0 } }

    /// False when the microphone would hear the app itself, so it has to rest while the app speaks.
    var hearsWhileSpeaking: Bool {
        #if DEBUG
        if isRehearsing.withLock({ $0 }) { return true }
        #endif
        return talk.hearsWhileSpeaking
    }

    /// - Parameter recogniser: Takes the place of Apple's in tests.
    init(talk: TalkAudio = TalkAudio(), recogniser: Maker? = nil, report: @escaping @Sendable (Event) -> Void) {
        self.talk = talk
        self.report = report
        newRecogniser = recogniser
    }

    // MARK: - Open and close

    /// Returns once sound is arriving from the right microphone.
    func open() async throws {
        guard await AVAudioApplication.requestRecordPermission() else {
            throw ConnectionProblem("Allow the microphone for Brainbean Lens in the iPhone's Settings.")
        }
        guard await Self.askToRecognise() == .authorized else {
            throw ConnectionProblem("Allow speech recognition for Brainbean Lens in the iPhone's Settings.")
        }
        guard let recognizer, recognizer.isAvailable else {
            throw ConnectionProblem("Speech recognition is not available right now.")
        }
        do {
            try await onQueue { [self] in
                guard !isOpen else { return }
                try AudioRoute.openForTalk()
                isOpen = true
                try talk.open(changed: { [weak self] in self?.restart() }, take: { [weak self] buffer in
                    #if DEBUG
                    if self?.isRehearsing.withLock({ $0 }) == true { return }
                    #endif
                    self?.take(buffer)
                })
                prepareNewRecogniser()
                check.warmUp()
                openings += 1
                lookAfterSound(openings)
            }
            // The glasses take a moment to switch their Bluetooth mode.
            let deadline = ContinuousClock.now + .seconds(4)
            while !AudioRoute.isTalkReady {
                guard ContinuousClock.now < deadline else {
                    throw ConnectionProblem("The glasses microphone did not start. Try again.")
                }
                try await Task.sleep(for: .milliseconds(80))
            }
        } catch {
            close()
            throw error
        }
    }

    func close() {
        queue.async { [self] in
            stopListening()
            talk.close()
            if isOpen { AudioRoute.closeTalk() }
            isOpen = false
            app = .quiet
            script = Script()
            check.startOver()
            flow.withLockUnchecked { $0.gate.appIsQuiet() }
            loudness.withLock { $0 = 0 }
        }
    }

    private static func askToRecognise() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { answer in
            SFSpeechRecognizer.requestAuthorization { answer.resume(returning: $0) }
        }
    }

    private func onQueue(_ work: @escaping @Sendable () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            queue.async { done.resume(with: Result(catching: work)) }
        }
    }

    /// The sound goes another way now, or a call is over.
    private func restart() {
        queue.async { [self] in
            // If this fails, `lookAfterSound` tries again.
            guard isOpen, (try? talk.restart()) == true else { return }
            flow.withLockUnchecked { $0.gate.routeHasChanged() }
        }
    }

    /// iOS can stop the sound without telling, and then nobody is heard.
    private func lookAfterSound(_ opening: Int) {
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, isOpen, openings == opening else { return }
            switch talk.checkUp() {
            case .good, .waiting: break
            case .restarted: flow.withLockUnchecked { $0.gate.routeHasChanged() }
            case .lost: return report(.stopped("The microphone stopped. Turn it on again."))
            }
            lookAfterSound(opening)
        }
    }

    /// The older recogniser does the work until the newer one is here.
    private func prepareNewRecogniser() {
        guard #available(iOS 26.0, *), newRecogniser == nil, !isPreparing else { return }
        isPreparing = true
        Task { [weak self] in
            let model = await NewRecognition.Model.prepare()
            guard let self else { return }
            queue.async { [self] in
                isPreparing = false
                guard let model else { return }
                newFailures = 0
                newRecogniser = { NewRecognition(model, expecting: $0, heard: $1) }
                if isListening, latest.isEmpty, !isEnding { startRound(repeating: unheardVoice) }
            }
        }
    }

    /// Runs on the audio thread.
    private func take(_ buffer: AVAudioPCMBuffer) {
        let level = buffer.decibels
        // Quiet room to a clear voice.
        loudness.withLock { $0 = max(min(max((level + 50) / 35, 0), 1), $0 * 0.8) }
        let canBeVoice = check.isVoice
        let pieces = buffer.pieces(of: 0.02)
        let isNoticed = flow.withLockUnchecked { flow in
            var isNoticed = false
            // While the app is quiet, this only tells when the wearer stops. Loudness does that without
            // delay, and noise that hides the voice for a moment must not cut a question short.
            let checked = flow.gate.isGuarding ? canBeVoice : nil
            for piece in pieces where flow.gate.add(piece.level, for: piece.length, canBeVoice: checked) { isNoticed = true }
            let isVoice = flow.gate.isVoice
            if isVoice || isNoticed {
                let now = ContinuousClock.now
                if isNoticed || now - flow.lastVoice > .seconds(Self.silence) { flow.voiceBegan = now - .seconds(flow.gate.age) }
                flow.lastVoice = now
            }
            flow.recent.add(buffer, isVoice: isVoice)
            flow.recent.keep(2)
            if let recognition = flow.recognition {
                recognition.append(buffer)
                flow.unheard.add(buffer, isVoice: isVoice)
            } else if flow.isOpen {
                flow.gap.add(buffer, isVoice: isVoice)
            }
            return isNoticed
        }
        // All the time, although it costs some battery: words without a voice are not for the app.
        check.add(buffer)
        if isNoticed { queue.async { [weak self] in self?.noticeVoice() } }
    }

    private var lastVoice: ContinuousClock.Instant { flow.withLockUnchecked { $0.lastVoice } }

    /// A voice that is not the app's was there when the words of this round were said.
    private var hasVoice: Bool { lastVoice >= wordsBegan }

    // MARK: - One question at a time

    /// Listens until `pause()` or `close()`, one question after another.
    func listen(for vocabulary: [String]) {
        queue.async { [self] in
            guard isOpen else { return }
            let isNew = vocabulary != self.vocabulary
            self.vocabulary = vocabulary
            if !isListening {
                isListening = true
                flow.withLockUnchecked { $0.isOpen = true }
                startRound()
            } else if isNew, latest.isEmpty, !isEnding {
                startRound(repeating: unheardVoice)
            }
        }
    }

    func pause() {
        queue.async { [self] in stopListening() }
    }

    private var unheardVoice: Stretch? {
        flow.withLockUnchecked { $0.unheard.voiceBegan == nil ? nil : $0.unheard }
    }

    private func stopListening() {
        isListening = false
        noticed = nil
        endRound()
        flow.withLockUnchecked {
            $0.isOpen = false
            $0.gap = Stretch()
        }
    }

    private func startRound(repeating missed: Stretch? = nil) {
        endRound()
        guard isOpen, isListening else { return }
        let id = round
        let start = ContinuousClock.now
        let heard: @Sendable (Heard) -> Void = { [weak self] news in
            self?.queue.async { [weak self] in self?.take(news, in: id, since: start) }
        }
        guard let new = newRecogniser?(vocabulary, heard)
            ?? recognizer.map({ ClassicRecognition($0, onPhone: isOnPhone, expecting: vocabulary, heard: heard) }) else { return }
        recognition = new
        let length = flow.withLockUnchecked { flow in
            let length = (missed?.length ?? 0) + flow.gap.length
            // Kept as unheard too, in case this round hears nothing either.
            for buffer in (missed?.sound ?? []) + flow.gap.sound {
                new.append(buffer)
                flow.unheard.add(buffer, isVoice: false)
            }
            flow.unheard.voiceBegan = missed?.voiceBegan == nil ? flow.gap.voiceBegan : .now
            flow.gap = Stretch()
            flow.recognition = new
            flow.gate.beginRound()
            return length
        }
        soundBegan = start - .seconds(length)
        olderSound = length
        watch(id)

        // Apple's servers end a request after a minute. Start afresh before that.
        if newRecogniser == nil, !isOnPhone {
            queue.asyncAfter(deadline: .now() + 50) { [weak self] in
                guard let self, round == id, latest.isEmpty else { return }
                startRound(repeating: unheardVoice)
            }
        }
    }

    /// Now and then a request is accepted and then never answered. The wearer should not have to
    /// ask twice, so the same sound goes into a new request.
    private func watch(_ id: Int) {
        queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, round == id, latest.isEmpty else { return }
            let missed = flow.withLockUnchecked { $0.unheard }
            let limit = Self.deafness * pow(2, Double(min(retries, 4)))
            guard let began = missed.voiceBegan, ContinuousClock.now - began > .seconds(limit) else { return watch(id) }
            retries += 1
            startRound(repeating: missed)
        }
    }

    private func endRound() {
        round += 1
        latest = ""
        own = ""
        words = ""
        echoed = ""
        reported = ""
        confidence = nil
        isEnding = false
        flow.withLockUnchecked {
            $0.recognition = nil
            $0.unheard = Stretch()
        }
        recognition?.cancel()
        recognition = nil
    }

    private func take(_ news: Heard, in id: Int, since start: ContinuousClock.Instant) {
        guard id == round else { return }
        if let confidence = news.confidence { self.confidence = confidence }
        if let text = news.text, !text.isEmpty, text != latest {
            failures = 0
            retries = 0
            newFailures = 0
            flow.withLockUnchecked { $0.unheard = Stretch() }
            understand(text)
            if Question.isNoise(own) {
                let isWaitedFor = !reported.isEmpty || noticed != nil
                endRound()
                isNoisy = true
                if isWaitedFor { letTheAppGoOn(afterVoice: false) }
                return startRound(after: 0.5)
            }
            tell()
            waitForTheEnd(of: id)
        }
        guard news.isLast || news.hasFailed else { return }
        if !latest.isEmpty { return finish() }

        if newRecogniser != nil, news.hasFailed {
            // The older one takes over for good, with the same sound.
            newFailures += 1
            if newFailures >= 2 { newRecogniser = nil }
            return startRound(repeating: unheardVoice)
        }
        // Silence also ends a request, so begin again. Failing over and over at once is a real fault.
        failures = ContinuousClock.now - start < .seconds(1) ? failures + 1 : 0
        guard failures < 5 else {
            failures = 0
            stopListening()
            report(.stopped("Speech recognition stopped. Check the phone's connection."))
            return
        }
        startRound(after: 0.3)
    }

    /// Finds the wearer's part in what was heard.
    private func understand(_ text: String) {
        let now = ContinuousClock.now
        if latest.isEmpty {
            wordsBegan = max(soundBegan, now - .seconds(Self.delay))
            wordsBeganAtFirst = max(soundBegan, now - .seconds(Self.delay + olderSound))
            isOverApp = app != .quiet || soundBegan < appEnded && now - appEnded < .seconds(Self.delay)
            canBeEcho = isOverApp && !AudioRoute.isAtTheEar
        }
        // One more comma or capital letter is no news.
        if HeardText.words(text) != HeardText.words(latest) { changed = now }
        latest = text

        // "Okay" may come first and the app's own voice after it.
        let rest = TurnTaking.withoutNods(text)
        let said = script.said(from: wordsBegan)
        var left = Echo.removed(from: rest, said: said, isLikely: canBeEcho)
        // Nobody was noticed in all the noise, but a question is a question.
        if canBeEcho, !hasVoice, let question = TurnTaking.question(in: left), Echo.removed(from: question, said: said) == question { left = question }
        // However badly an echo was heard, it comes the same way again in front of the wearer's words.
        if canBeEcho, !hasVoice, reported.isEmpty, !TurnTaking.beginsClearly(left) { echoed = left } else { left = Echo.removed(from: left, said: echoed, patience: 6) }
        own = left == rest ? text : left
        words = HeardText.tidy(own)
        isClear = TurnTaking.isClear(words) && !Echo.sharesAFigure(words, with: said)
        isUnfinished = TurnTaking.isUnfinished(own)
    }

    /// Whether the words are the wearer's, and meant to be heard.
    private func isForTheApp(atTheEnd: Bool = false) -> Bool {
        if words.isEmpty || isStillNoise(words) { return false }
        // Nobody was noticed, not even since the app is quiet. So it is an echo, unless the words leave
        // no doubt. Each new word can show that.
        if canBeEcho, !hasVoice, !isClear || atTheEnd && !TurnTaking.isFull(words) { return false }
        guard isOverApp else { return isSaidByAPerson(atTheEnd: atTheEnd) }
        if !reported.isEmpty { return true }
        // "Yes" after the app's last word is an answer. Before that it only shows that someone listens.
        if TurnTaking.isOnlyNod(words) { return app == .quiet && hasVoice && flow.withLockUnchecked { $0.voiceBegan } > appEnded }
        if app == .quiet || TurnTaking.isInterruption(words) { return true }
        // The app has stopped for this voice, so one word can be enough. Next to an echo it may be
        // a piece of that, unless it makes sense by itself.
        return noticed != nil && (TurnTaking.isShortQuestion(words) || atTheEnd && own == latest)
    }

    /// Whether someone said the words of this round, and not a machine, while the app was quiet.
    private func isSaidByAPerson(atTheEnd: Bool) -> Bool {
        // What is on screen already stays there until the end of the sentence decides.
        if !atTheEnd, !reported.isEmpty { return true }
        // Without an answer from the check the words have to be enough, as some iPhones may not have it.
        let heardVoice = check.heardVoice(since: wordsBeganAtFirst)
        let isSaid = heardVoice != false && (!atTheEnd || confidence ?? 1 >= Self.leastConfidence)
        // For finding the right limits on a real iPhone. Never the words themselves.
        if atTheEnd {
            let (voice, confidence) = (heardVoice.map { $0 ? "yes" : "no" } ?? "unknown", confidence ?? -1)
            Self.log.debug("Words while quiet. Voice: \(voice, privacy: .public), confidence: \(confidence), taken: \(isSaid)")
        }
        return isSaid
    }

    private func tell() {
        if isForTheApp() {
            guard words != reported else { return }
            if !hasVoice { echoed = "" }
            reported = words
            report(.hearing(words))
        } else if !reported.isEmpty {
            // With more words it turned out to be the app's own voice.
            reported = ""
            if let noticed { waitForWords(since: noticed) } else { letTheAppGoOn(afterVoice: false) }
        }
    }

    /// Both the words and the voice have to stop. New words can come late, while the wearer is
    /// still speaking.
    private func waitForTheEnd(of id: Int) {
        let text = latest
        queue.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, round == id, latest == text, !isEnding else { return }
            let now = ContinuousClock.now
            let isWaitedFor = noticed != nil && reported.isEmpty
            let isNod = isWaitedFor && !words.isEmpty && TurnTaking.isOnlyNod(words)
            let needed = isNod ? Self.nodding : isUnfinished ? Self.thinking : TurnTaking.mayGoOn(own) ? Self.hesitating : Self.silence
            if now - max(changed, lastVoice) >= .seconds(needed) { return isNod ? finish() : endQuestion() }
            // The app is quiet for this voice already, so its words get a little more time.
            if now - changed >= .seconds(needed + Self.noise * (isWaitedFor ? 2 : 1)) { return endQuestion() }
            waitForTheEnd(of: id)
        }
    }

    private func isStillNoise(_ text: String) -> Bool {
        isNoisy && Set(HeardText.words(text)).count <= 2
    }

    private func startRound(after delay: TimeInterval) {
        let id = round
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, round == id else { return }
            startRound(repeating: unheardVoice)
        }
    }

    private func endQuestion() {
        isEnding = true
        flow.withLockUnchecked { $0.recognition = nil }
        recognition?.end()
        let id = round
        queue.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
            guard let self, round == id else { return }
            finish()
        }
    }

    private func finish() {
        // A machine or the app's own voice must not keep Claude busy.
        if isForTheApp(atTheEnd: true) {
            isNoisy = false
            noticed = nil
            if !isOverApp, app == .quiet { flow.withLockUnchecked { $0.gate.wearerHasSpoken() } }
            report(.question(words))
        } else if !reported.isEmpty || noticed != nil {
            letTheAppGoOn(afterVoice: !words.isEmpty)
        }
        // The wearer may already be saying the next thing.
        startRound()
    }

    // MARK: - While the app speaks

    /// It has something to say, and its sound is being made.
    func appWillSpeak() {
        queue.async { [self] in
            if app == .quiet { app = .preparing }
            flow.withLockUnchecked { $0.gate.appWillSpeak() }
        }
    }

    /// - Parameter length: How long it takes, if that is known.
    func appSays(_ text: String, length: TimeInterval?) {
        queue.async { [self] in
            app = .speaking
            script.add(text, length: length)
            flow.withLockUnchecked { $0.gate.appSpeaks() }
        }
    }

    /// It stopped in the middle because of `voice` or `hearing`.
    func appHolds() {
        queue.async { [self] in
            guard app == .speaking else { return }
            app = .held
            script.hold()
            flow.withLockUnchecked { $0.gate.appHolds() }
        }
    }

    func appCarriesOn() {
        queue.async { [self] in
            guard app == .held else { return }
            app = .speaking
            script.carryOn()
            flow.withLockUnchecked { $0.gate.appCarriesOn() }
        }
    }

    func appIsQuiet() {
        queue.async { [self] in
            if app == .speaking {
                appEnded = .now
                dropEcho(of: round)
            }
            app = .quiet
            flow.withLockUnchecked { $0.gate.appIsQuiet() }
        }
    }

    /// The end of what the app said must not become the beginning of the next question.
    private func dropEcho(of id: Int) {
        queue.asyncAfter(deadline: .now() + 2 * Self.echoFades) { [weak self] in
            guard let self, round == id, isListening, app == .quiet, reported.isEmpty, noticed == nil, !isEnding,
                  ContinuousClock.now - lastVoice > .seconds(2 * Self.echoFades) else { return }
            // The wearer may be about to begin.
            var last = flow.withLockUnchecked { $0.recent }
            last.keep(Self.echoFades)
            startRound(repeating: last)
        }
    }

    /// Someone speaks over the app.
    private func noticeVoice() {
        guard isListening, app != .quiet, noticed == nil, reported.isEmpty else { return }
        let now = ContinuousClock.now
        noticed = now
        report(.voice)
        // The recogniser may be in the middle of an echo. It understands the wearer better when it
        // begins with them.
        var (voice, age) = flow.withLockUnchecked { ($0.recent, (now - $0.voiceBegan).seconds) }
        voice.keep(age + Self.lead)
        voice.hush(before: age + Self.onset)
        voice.voiceBegan = now
        startRound(repeating: voice)
        waitForWords(since: now)
    }

    /// Once there are words, the end of the sentence decides what happens. This is for a voice
    /// without any.
    private func waitForWords(since start: ContinuousClock.Instant) {
        queue.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, noticed == start, reported.isEmpty else { return }
            let now = ContinuousClock.now
            let isOver = words.isEmpty && !isEnding && now - max(lastVoice, start) >= .seconds(Self.doubt)
            guard isOver || now - start >= .seconds(Self.longestDoubt) else { return waitForWords(since: start) }
            letTheAppGoOn(afterVoice: false)
            // Words that are still on their way count, but those that were no reason to stop do not.
            if !latest.isEmpty { startRound() }
        }
    }

    /// It was nothing, or only "okay".
    private func letTheAppGoOn(afterVoice: Bool) {
        if !afterVoice {
            flow.withLockUnchecked { flow in
                flow.gate.wasWrong()
                // The words that come next are not from this voice.
                flow.lastVoice = .now - .seconds(2 * Self.delay)
            }
        }
        noticed = nil
        reported = ""
        report(.hearing(""))
    }

    #if DEBUG
    /// Hears this in place of the real microphone. Call it before `open`.
    func pretend(with microphone: PretendMicrophone) {
        isRehearsing.withLock { $0 = true }
        talk.heardAgain = { microphone.hearAgain($0) }
        microphone.start { [weak self] in self?.take($0) }
    }

    /// For tests, without the phone's audio.
    func openWithoutSound() { queue.async { [self] in isOpen = true } }

    /// The check needs a moment until it can tell a voice from a noise.
    var tellsVoices: Bool { check.isVoice != nil }

    /// While true the real microphone is ignored.
    private let isRehearsing = Mutex(false)
    #endif
}
