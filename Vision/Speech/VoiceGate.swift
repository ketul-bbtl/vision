import AVFoundation
import SoundAnalysis
import Synchronization

/// Notices that someone speaks over the app, before the recogniser has any words.
///
/// Loudness tells the wearer from what is left of the app's own voice: while the app speaks, this
/// learns how loud that is. `VoiceCheck` tells a voice from a machine.
nonisolated struct VoiceGate {
    /// How loud a wearer usually is at most, in decibels.
    private static let usual = -18.0
    /// What is this much quieter than the wearer is someone else, or nobody.
    private static let range = 24.0
    /// The same while the app is quiet, when there is no hurry.
    private static let shortRange = 18.0
    /// How much louder the wearer has to be than the app's own voice, and than the room at its quietest.
    private static let margin = 5.0
    /// The same while the app is quiet, when nothing tells a voice from a machine.
    private static let quietMargin = 7.0
    /// How long. "Stop" is not loud for longer, and most knocks are shorter.
    private static let needed: TimeInterval = 0.15
    /// The same when only the loudness is known.
    private static let neededWithoutCheck: TimeInterval = 0.5
    /// A short word is over before the check has heard all of it. This is how long its answer counts.
    private static let lateness: TimeInterval = 0.5
    /// What is still no voice after this long is a noise.
    private static let noise: TimeInterval = 1
    /// The echo cancelling needs a moment to find its way, most of all the first time. Until then
    /// only words count.
    private static let warmUp: TimeInterval = 0.3
    private static let firstWarmUp: TimeInterval = 0.8
    /// How fast the learned loudness fades, in decibels a second, and the same in that first moment.
    private static let fading = 1.5
    private static let firstFading = 20.0
    /// What gets louder may be the beginning of someone's voice. So it is only learned this much
    /// later, when nobody was noticed.
    private static let caution: TimeInterval = 0.3
    /// People talking nearby may stop the app once, but not again and again. This is how much quieter
    /// than the wearer they are at least, and how fast they are forgotten.
    private static let nearby = 14.0
    private static let forgetting = 0.5
    /// How fast it gets used to a noise that does not stop. A voice has gaps, a machine does not.
    private static let rising = 4.0
    /// Sound comes in pieces of any length. Loudness is only steady over this long.
    private static let step: TimeInterval = 0.04

    /// How long the app's last word can still come back after its end.
    private static let echoFades: TimeInterval = 0.5

    private enum App {
        case quiet(for: TimeInterval)
        /// Its sound is being made. Nothing of it can be heard yet.
        case aboutToSpeak
        case speaking(for: TimeInterval)
        /// Quiet in the middle of a sentence, because someone else speaks.
        case held
    }

    /// Something louder than the room and the app, which may just have stopped.
    private struct Burst {
        var age: TimeInterval = 0
        /// How much of it was loud. Gaps are taken off again.
        var loudFor: TimeInterval = 0
        var longest: TimeInterval = 0
        var quietFor: TimeInterval = 0
        var loudest = -90.0

        var isOver: Bool { quietFor > lateness || loudFor == 0 && longest < needed }

        mutating func add(_ level: Double, for length: TimeInterval, isLoud: Bool) {
            age += length
            quietFor = isLoud ? 0 : quietFor + length
            loudFor = isLoud ? loudFor + length : max(loudFor - length, 0)
            longest = max(longest, loudFor)
            if isLoud { loudest = max(loudest, level) }
        }
    }

    private var app = App.quiet(for: Self.echoFades)
    /// How loud the wearer is, going by the questions so far. Some microphones are quieter than others.
    private var wearer = Self.usual
    /// The loudest of this round while the app was quiet.
    private var peak = -90.0
    /// How loud the app's own voice is in the microphone.
    private var echo = -90.0
    /// What was heard just now, and is not part of that yet.
    private var unlearned: [(level: Double, length: TimeInterval)] = []
    /// How loud it was when the app stopped for nothing.
    private var disturbance = -90.0
    /// Long enough for the echo cancelling to have found its way.
    private var hasSpoken = false
    /// The quietest of the last seconds, which is the room without anyone speaking.
    private var room: Double?
    private var power = 0.0
    private var collected: TimeInterval = 0
    private var burst: Burst?
    /// How loud the voice was that was noticed last.
    private var noticed = -90.0
    /// Someone was noticed. Nothing more is reported until the app speaks again or goes on.
    private(set) var hasNoticed = false

    /// The app speaks or is about to, so someone can speak over it.
    var isGuarding: Bool { if case .quiet = app { false } else { true } }

    /// Someone is speaking right now, and it is not the app.
    private(set) var isVoice = false

    /// How long ago that voice began.
    var age: TimeInterval { burst?.age ?? 0 }

    /// From here on it is louder than the room and the app's own voice.
    private var threshold: Double {
        let room = room ?? -90
        return switch app {
        case .quiet(let time): max(wearer - Self.shortRange, room + Self.quietMargin, time < Self.echoFades ? echo + Self.margin : -90)
        case .held: max(wearer - Self.range, room + Self.margin)
        case .aboutToSpeak, .speaking: max(wearer - Self.range, max(room, echo, disturbance) + Self.margin)
        }
    }

    mutating func appWillSpeak() {
        guard case .quiet = app else { return }
        app = .aboutToSpeak
        hasNoticed = false
    }

    /// Its first sound begins now.
    mutating func appSpeaks() {
        if case .speaking = app { return }
        app = .speaking(for: 0)
        unlearned = []
        hasNoticed = false
    }

    mutating func appIsQuiet() {
        if case .quiet = app { return }
        app = .quiet(for: 0)
        hasNoticed = false
    }

    mutating func appHolds() {
        if case .speaking = app { app = .held }
    }

    mutating func appCarriesOn() {
        if case .held = app { app = .speaking(for: Self.firstWarmUp) }
        burst = nil
        hasNoticed = false
    }

    /// It was nothing. The same must not stop the app again.
    mutating func wasWrong() {
        echo = max(echo, noticed)
        disturb(noticed)
        burst = nil
        hasNoticed = false
    }

    /// Never so loud that the wearer cannot be heard over it.
    private mutating func disturb(_ level: Double) { disturbance = max(disturbance, min(level, wearer - Self.nearby)) }

    /// The sound goes another way now, so the echo is a different one, and perhaps the microphone.
    mutating func routeHasChanged() {
        echo = -90
        disturbance = -90
        hasSpoken = false
        wearer = Self.usual
    }

    mutating func beginRound() { peak = -90 }

    /// The words of this round were the wearer's, and the app was quiet all the time.
    mutating func wearerHasSpoken() { wearer = min((wearer + peak) / 2, Self.usual) }

    /// - Parameter canBeVoice: Whether it sounds like a voice. `nil` when that is not known.
    /// - Returns: True once, when someone speaks over the app.
    mutating func add(_ level: Double, for length: TimeInterval, canBeVoice: Bool?) -> Bool {
        power += pow(10, level / 10) * length
        collected += length
        guard collected >= Self.step else { return false }
        let level = 10 * log10(max(power / collected, 1e-9)), length = collected
        (power, collected) = (0, 0)
        room = min(level, (room ?? level) + Self.rising * length)
        disturbance -= Self.forgetting * length
        let isLoud = level > threshold
        if isWarmingUp(length) {
            // Someone who began at the same moment must not be taken for the echo.
            if !hasSpoken || !isLoud { echo = max(level, echo - (hasSpoken ? Self.fading : Self.firstFading) * length) }
            burst = nil
            isVoice = false
            return false
        }

        if isLoud || burst != nil {
            var new = burst ?? Burst()
            new.add(level, for: length, isLoud: isLoud)
            burst = new
            unlearned = []
        }
        let isVoice = isLoud && canBeVoice != false && (burst?.loudFor ?? 0) >= Self.needed
        switch app {
        case .quiet, .held:
            if case .quiet(let time) = app {
                app = .quiet(for: time + length)
                if time >= Self.echoFades { peak = max(peak, level) }
            }
            self.isVoice = isVoice
            if burst?.isOver == true { burst = nil }
            return false
        case .aboutToSpeak, .speaking:
            let isNew = !hasNoticed && notice(level, length, canBeVoice)
            self.isVoice = isVoice && hasNoticed
            return isNew
        }
    }

    private mutating func isWarmingUp(_ length: TimeInterval) -> Bool {
        guard case .speaking(let time) = app else { return false }
        app = .speaking(for: time + length)
        if time < (hasSpoken ? Self.warmUp : Self.firstWarmUp) { return true }
        hasSpoken = true
        return false
    }

    private mutating func notice(_ level: Double, _ length: TimeInterval, _ canBeVoice: Bool?) -> Bool {
        guard let burst else {
            learn(level, length)
            return false
        }
        if burst.longest >= (canBeVoice == nil ? Self.neededWithoutCheck : Self.needed), canBeVoice != false {
            hasNoticed = true
            noticed = burst.loudest
            return true
        }
        // It was the app itself, or a machine.
        if burst.isOver || burst.loudFor >= Self.noise && canBeVoice == false {
            echo = max(echo, burst.loudest)
            self.burst = nil
        }
        return false
    }

    private mutating func learn(_ level: Double, _ length: TimeInterval) {
        guard case .speaking = app else { return }
        echo -= Self.fading * length
        unlearned.append((level, length))
        while let first = unlearned.first, unlearned.reduce(0, { $0 + $1.length }) - first.length >= Self.caution {
            echo = max(echo, first.level)
            // Whoever goes on talking nearby is not forgotten.
            if first.level < disturbance + Self.margin { disturb(first.level) }
            unlearned.removeFirst()
        }
    }
}

/// Apple's sound classifier, asked only whether there is a voice. It runs on the iPhone, all the
/// time while the microphone is on.
nonisolated final class VoiceCheck: NSObject, SNResultsObserving, @unchecked Sendable {
    /// Surely a voice, so the app stops for it.
    private static let sure = 0.5
    /// Perhaps one, in noise or in a word as short as "okay". Enough to believe words that were heard.
    private static let likely = 0.3

    private struct Findings {
        var latest: (isVoice: Bool, time: ContinuousClock.Instant)?
        /// When there was last perhaps a voice.
        var lastVoice: ContinuousClock.Instant?
        /// The first answer since it began to listen without a break.
        var first: ContinuousClock.Instant?
    }

    private let queue = DispatchQueue(label: "vision.voicecheck", qos: .userInitiated)
    private let findings = Mutex(Findings())

    // Only touched on `queue`.
    private var analyzer: SNAudioStreamAnalyzer?
    private var request: SNClassifySoundRequest?
    private var format: AVAudioFormat?
    private var position: AVAudioFramePosition = 0
    private var began = ContinuousClock.now

    /// `nil` when it has not heard enough yet, or does not work here.
    var isVoice: Bool? {
        findings.withLock { findings in
            guard let latest = findings.latest, ContinuousClock.now - latest.time < .milliseconds(600) else { return nil }
            return latest.isVoice
        }
    }

    /// Whether there was perhaps a voice at some moment since then. `nil` when it has not listened
    /// all that time, or does not work here.
    func heardVoice(since time: ContinuousClock.Instant) -> Bool? {
        findings.withLock { findings in
            if let voice = findings.lastVoice, voice >= time { return true }
            guard let latest = findings.latest, ContinuousClock.now - latest.time < .seconds(1),
                  let first = findings.first, first <= time + .seconds(1) else { return nil }
            return false
        }
    }

    /// Loading it takes a moment.
    func warmUp() {
        queue.async { [self] in _ = ready() }
    }

    /// - Parameter time: When the sound ended, if that is not just now.
    func add(_ buffer: AVAudioPCMBuffer, from time: ContinuousClock.Instant = .now) {
        let now = ContinuousClock.now
        // The buffer is only read from here on.
        nonisolated(unsafe) let buffer = buffer
        queue.async { [self] in
            // A busy phone can fall behind, and what is over does not matter any more.
            guard ContinuousClock.now - now < .milliseconds(400) else { return analyzer = nil }
            // The glasses have changed their Bluetooth mode.
            if format != buffer.format { analyzer = nil }
            if analyzer == nil {
                guard let request = ready() else { return }
                let new = SNAudioStreamAnalyzer(format: buffer.format)
                guard (try? new.add(request, withObserver: self)) != nil else { return }
                analyzer = new
                format = buffer.format
                position = 0
                findings.withLock { $0.first = nil }
            }
            // Reckoned anew each time. The sound can stop for a while, such as for a call, and its
            // clock is not quite this one.
            began = time - .seconds(Double(position) / buffer.format.sampleRate + buffer.length)
            analyzer?.analyze(buffer, atAudioFramePosition: position)
            position += AVAudioFramePosition(buffer.frameLength)
        }
    }

    /// Forgets what it has heard. Call when the microphone is turned off.
    func startOver() {
        queue.async { [self] in
            analyzer = nil
            findings.withLock { $0 = Findings() }
        }
    }

    private func ready() -> SNClassifySoundRequest? {
        if let request { return request }
        guard let new = try? SNClassifySoundRequest(classifierIdentifier: .version1) else { return nil }
        // Long enough to be sure, and asked five times a second.
        new.windowDuration = CMTime(value: 975, timescale: 1000)
        new.overlapFactor = 0.8
        request = new
        return new
    }

    func request(_: any SNRequest, didProduce result: any SNResult) {
        guard let result = result as? SNClassificationResult else { return }
        let confidence = result.classification(forIdentifier: "speech")?.confidence ?? 0
        // Called while it analyses, so on `queue`.
        let time = began + .seconds(result.timeRange.end.seconds)
        findings.withLock { findings in
            findings.latest = (confidence > Self.sure, time)
            if confidence > Self.likely { findings.lastVoice = time }
            findings.first = findings.first ?? time
        }
    }
}

nonisolated extension AVAudioPCMBuffer {
    var length: TimeInterval { Double(frameLength) / format.sampleRate }

    /// A copy whose first part is nearly silent.
    func hushed(for length: TimeInterval) -> AVAudioPCMBuffer {
        guard let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(frameLength, 1)), let from = floatChannelData, let to = copy.floatChannelData else { return self }
        copy.frameLength = frameLength
        let quiet = Int(length * format.sampleRate)
        for channel in 0..<Int(format.channelCount) {
            for index in 0..<Int(frameLength) { to[channel][index * stride] = from[channel][index * stride] * (index < quiet ? 0.03 : 1) }
        }
        return copy
    }

    /// How loud it is: 0 is the most, -90 is silence.
    var decibels: Double { decibels(of: 0..<Int(frameLength)) }

    /// The same for each short piece. The iPhone's microphone gives a tenth of a second at a time,
    /// and that is long for a word.
    func pieces(of length: TimeInterval) -> [(level: Double, length: TimeInterval)] {
        let size = max(Int(length * format.sampleRate), 1), all = Int(frameLength)
        return Swift.stride(from: 0, to: all, by: size).map { start in
            let piece = start..<min(start + size, all)
            return (decibels(of: piece), Double(piece.count) / format.sampleRate)
        }
    }

    private func decibels(of piece: Range<Int>) -> Double {
        guard !piece.isEmpty else { return -90 }
        var sum: Float = 0
        if let samples = floatChannelData?[0] {
            for index in piece { sum += samples[index * stride] * samples[index * stride] }
        } else if let samples = int16ChannelData?[0] {
            // LiveKit's sound comes in whole numbers.
            for index in piece {
                let sample = Float(samples[index * stride]) / 32768
                sum += sample * sample
            }
        }
        return Double(10 * log10(max(sum / Float(piece.count), 1e-9)))
    }
}
