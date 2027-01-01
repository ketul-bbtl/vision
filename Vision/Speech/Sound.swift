import AVFoundation

/// Speech made by the natural voice, ready to play.
nonisolated struct Sound: Sendable {
    let samples: [Float]
    let rate: Int
    /// When each word begins, in seconds.
    var words: [TimeInterval] = []

    var length: TimeInterval { Double(samples.count) / Double(max(rate, 1)) }

    /// False for silence or noise from a model that has gone wrong. The iPhone's voice speaks then.
    var isUsable: Bool {
        guard rate > 0, length > 0.1 else { return false }
        var peak: Float = 0
        for sample in samples {
            guard sample.isFinite else { return false }
            peak = max(peak, abs(sample))
        }
        return peak > 0.01
    }

    /// As a WAV file, which the iPhone's audio player takes as it is.
    var wav: Data {
        let size = UInt32(samples.count * 2)
        var data = Data(capacity: 44 + Int(size))
        func add(_ number: some FixedWidthInteger) { withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: "RIFF".utf8)
        add(36 + size)
        data.append(contentsOf: "WAVEfmt ".utf8)
        add(UInt32(16))
        add(UInt16(1)) // PCM
        add(UInt16(1)) // Mono
        add(UInt32(rate))
        add(UInt32(rate * 2))
        add(UInt16(2))
        add(UInt16(16))
        data.append(contentsOf: "data".utf8)
        add(size)
        for sample in samples { add(Int16(min(max(sample, -1), 1) * 32767)) }
        return data
    }

    /// For playing through an engine, which takes one format only.
    func buffer(in format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard rate > 0, !samples.isEmpty,
              let own = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1),
              let source = AVAudioPCMBuffer(pcmFormat: own, frameCapacity: AVAudioFrameCount(samples.count)) else { return nil }
        source.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source.floatChannelData?[0].update(from: $0.baseAddress!, count: samples.count) }
        guard own != format else { return source }
        return AVAudioConverter(from: own, to: format)?.convert(source, isLast: true)
    }

    /// The iPhone's voice does not say when each word begins. A long word takes longer than a short one.
    func withGuessedWords(of text: String) -> Sound {
        var result = self
        var letters = 0
        let all = max(text.count, 1)
        result.words = text.split(separator: " ", omittingEmptySubsequences: false).map { word in
            defer { letters += word.count + 1 }
            return length * Double(letters) / Double(all)
        }
        return result
    }
}

nonisolated extension AVAudioConverter {
    /// - Parameter isLast: False when more sound follows, so that there is no click in between.
    func convert(_ buffer: AVAudioPCMBuffer, isLast: Bool) -> AVAudioPCMBuffer? {
        let size = AVAudioFrameCount(Double(buffer.frameLength) * outputFormat.sampleRate / buffer.format.sampleRate) + 64
        guard let result = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: size) else { return nil }
        // `convert` calls this before it returns, never later.
        nonisolated(unsafe) var next: AVAudioPCMBuffer? = buffer
        let status = convert(to: result, error: nil) { _, state in
            defer { next = nil }
            state.pointee = next != nil ? .haveData : isLast ? .endOfStream : .noDataNow
            return next
        }
        return status == .error || result.frameLength == 0 ? nil : result
    }
}
