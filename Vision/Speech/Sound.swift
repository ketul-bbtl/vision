import Foundation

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
}
