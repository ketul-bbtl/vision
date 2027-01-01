import AVFoundation
import Foundation
import Testing
@testable import VisionApp

/// Noticing a voice over the app's own, from loudness alone. Times are in the sound, not on the clock.
@Suite struct VoiceGateTests {
    /// Plays one loudness after another to the gate, 20 ms at a time.
    private struct Player {
        var gate = VoiceGate()
        var time: TimeInterval = 0
        /// When someone was noticed.
        var noticed: [TimeInterval] = []

        /// A voice goes up and down between words, so this does too.
        mutating func play(_ level: Double, for length: TimeInterval, isVoice: Bool?) {
            for index in 0..<Int((length / 0.02).rounded()) {
                time += 0.02
                let isGap = index % 25 > 20
                if gate.add(isGap ? level - 25 : level, for: 0.02, canBeVoice: isVoice) { noticed.append(time) }
            }
        }

        /// Without any gaps, such as a machine.
        mutating func hum(_ level: Double, for length: TimeInterval, isVoice: Bool?) {
            for _ in 0..<Int((length / 0.02).rounded()) {
                time += 0.02
                if gate.add(level, for: 0.02, canBeVoice: isVoice) { noticed.append(time) }
            }
        }

        /// The app speaks, and has for a while.
        static func speaking(echo: Double, room: Double = -65) -> Player {
            var player = Player()
            player.play(room, for: 1, isVoice: nil)
            player.gate.appWillSpeak()
            player.gate.appSpeaks()
            player.play(echo, for: 3, isVoice: true)
            player.time = 0
            return player
        }
    }

    @Test(arguments: [-65.0, -50, -40])
    func aVoiceOverTheAppIsNoticedAtOnce(echo: Double) throws {
        var player = Player.speaking(echo: echo)
        player.play(-24, for: 0.9, isVoice: true)
        #expect(player.noticed.count == 1)
        #expect(try #require(player.noticed.first) < 0.25)
        #expect(player.gate.isVoice)
    }

    /// In a noisy room a voice gets louder in small steps. None of them may be taken for the app's.
    @Test(arguments: [-45.0, -38, -33])
    func aVoiceThatGetsLouderStepByStepIsNoticed(noise: Double) throws {
        var player = Player()
        player.hum(noise, for: 1, isVoice: nil)
        player.gate.appWillSpeak()
        player.gate.appSpeaks()
        player.hum(noise, for: 3, isVoice: false)
        player.time = 0
        for level in Swift.stride(from: noise, to: -22, by: 3) { player.hum(level, for: 0.04, isVoice: true) }
        player.hum(-22, for: 0.4, isVoice: true)
        #expect(player.noticed.count == 1)
        #expect(try #require(player.noticed.first) < 0.5)
    }

    /// Two people at the next desk may stop the app once.
    @Test func othersWhoTalkNearbyDoNotStopItAgainAndAgain() {
        var player = Player.speaking(echo: -55)
        for _ in 0..<6 {
            player.play(-36, for: 1, isVoice: true)
            if player.gate.hasNoticed {
                player.gate.appHolds()
                player.gate.wasWrong()
                player.gate.appCarriesOn()
            }
            player.play(-60, for: 4, isVoice: true)
        }
        #expect(player.noticed.count == 1)
        // The wearer is still heard over them.
        player.play(-24, for: 0.9, isVoice: true)
        #expect(player.noticed.count == 2)
    }

    @Test func theAppsLastWordIsNotAVoice() {
        var player = Player.speaking(echo: -32)
        player.gate.appIsQuiet()
        player.play(-32, for: 0.3, isVoice: nil)
        #expect(!player.gate.isVoice)
        player.play(-20, for: 0.3, isVoice: nil)
        #expect(player.gate.isVoice)
    }

    @Test(arguments: [-60.0, -45, -35, -28])
    func theAppDoesNotNoticeItself(echo: Double) {
        #expect(Player.speaking(echo: echo).noticed.isEmpty)
    }

    /// "Stop" is over before the sound check has made up its mind.
    @Test func aShortWordCountsALittleLater() throws {
        var player = Player.speaking(echo: -50)
        player.play(-22, for: 0.2, isVoice: false)
        player.play(-60, for: 0.3, isVoice: false)
        #expect(player.noticed.isEmpty)
        player.play(-60, for: 0.1, isVoice: true)
        #expect(player.noticed.count == 1)
    }

    @Test func aKnockOrAMachineIsNoVoice() {
        var player = Player.speaking(echo: -50)
        player.play(-15, for: 0.08, isVoice: true)
        player.play(-60, for: 1, isVoice: true)
        #expect(player.noticed.isEmpty)
        player.play(-25, for: 3, isVoice: false)
        #expect(player.noticed.isEmpty)
    }

    @Test func withoutTheSoundCheckItWaitsALittleLonger() throws {
        var player = Player.speaking(echo: -50)
        player.play(-24, for: 1, isVoice: nil)
        let noticed = try #require(player.noticed.first)
        #expect(noticed > 0.45 && noticed < 0.8)
    }

    @Test func theSameNoiseDoesNotStopTheAppTwice() {
        var player = Player.speaking(echo: -50)
        player.play(-30, for: 0.5, isVoice: true)
        #expect(player.noticed.count == 1)
        player.gate.appHolds()
        player.play(-60, for: 2, isVoice: true)
        player.gate.wasWrong()
        player.gate.appCarriesOn()
        player.play(-30, for: 0.5, isVoice: true)
        #expect(player.noticed.count == 1)
        // The wearer is louder than that.
        player.play(-20, for: 0.5, isVoice: true)
        #expect(player.noticed.count == 2)
    }

    @Test func whoBeginsAtTheSameMomentIsHeardToo() throws {
        var player = Player.speaking(echo: -50)
        player.gate.appIsQuiet()
        player.play(-65, for: 2, isVoice: nil)
        player.gate.appWillSpeak()
        player.gate.appSpeaks()
        player.time = 0
        player.play(-24, for: 1.5, isVoice: true)
        #expect(try #require(player.noticed.first) < 0.6)
    }

    @Test func aVoiceBeforeTheFirstSoundOfTheAppIsNoticed() {
        var player = Player()
        player.play(-60, for: 1, isVoice: nil)
        player.play(-24, for: 0.9, isVoice: nil)
        // While the app is quiet there is nothing to stop.
        #expect(player.noticed.isEmpty && player.gate.isVoice)
        player.play(-60, for: 1, isVoice: nil)
        player.gate.appWillSpeak()
        player.play(-24, for: 0.5, isVoice: true)
        #expect(player.noticed.count == 1)
    }

    @Test func hushesWhatCameBefore() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 1000, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1000))
        buffer.frameLength = 1000
        for channel in 0..<2 { for index in 0..<1000 { buffer.floatChannelData?[channel][index] = 0.5 } }
        let hushed = buffer.hushed(for: 0.3)
        for channel in 0..<2 {
            let samples = try #require(hushed.floatChannelData?[channel])
            #expect(samples[299] < 0.02 && samples[300] == 0.5 && samples[999] == 0.5)
        }
        #expect(hushed.frameLength == 1000 && buffer.floatChannelData?[0][0] == 0.5)
    }

    @Test func cutsALongBufferIntoPieces() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
        buffer.frameLength = 4800
        let samples = try #require(buffer.floatChannelData?[0])
        for index in 0..<4800 { samples[index] = index < 2400 ? 0 : (index % 2 == 0 ? 0.1 : -0.1) }
        let pieces = buffer.pieces(of: 0.02)
        #expect(pieces.count == 5)
        #expect(pieces[0].level == -90 && abs(pieces[4].level + 20) < 0.1)
        #expect(abs(pieces.reduce(0) { $0 + $1.length } - buffer.length) < 0.001)
    }
}

/// Apple's sound check with a real voice, made by the iPhone itself.
@Suite struct VoiceCheckTests {
    @Test func tellsAVoiceFromAMachine() async throws {
        let voice = try await Task.detached { try PhoneVoice().sound(of: "What is yesterday's sales?") }.value
        let machine = Sound(samples: (0..<36000).map { Float(sin(Double($0) * 0.05)) * 0.1 + .random(in: -0.05...0.05) }, rate: 24000)
        #expect(await check(voice))
        #expect(await !check(machine))
    }

    private func check(_ sound: Sound) async -> Bool {
        let check = VoiceCheck()
        guard let all = sound.buffer(in: TalkAudio.format) else { return false }
        // From the middle, where all of the last second is the sound itself.
        let samples = all.mono, needed = 24000 * 5 / 4
        let middle = Array(samples[max((samples.count - needed) / 2, 0)...].prefix(needed))
        guard let buffer = Sound(samples: middle, rate: 24000).buffer(in: TalkAudio.format) else { return false }
        let end = ContinuousClock.now + .seconds(20)
        while ContinuousClock.now < end {
            // Loading it takes longer than an answer counts.
            check.startOver()
            check.add(buffer)
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(20))
                if let isVoice = check.isVoice { return isVoice }
            }
        }
        Issue.record("The sound check gave no answer")
        return false
    }
}
