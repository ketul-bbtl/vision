import Foundation
import Observation

/// Which voice speaks, and the download of the natural one.
@Observable final class VoiceChoice {
    enum Download: Equatable {
        case none
        case running(VoiceDownload.Step)
        case here
    }

    private(set) var download: Download
    /// Why the last download failed.
    private(set) var problem: String?
    private(set) var status = NaturalVoice.Status.off
    /// Why the last answer came in the iPhone's voice, although Heart is chosen.
    private(set) var excuse: NaturalVoice.Excuse?
    /// The wearer can go back to the iPhone's voice without losing the download.
    private(set) var isNatural: Bool

    let file: VoiceFile
    let isSupported: Bool
    @ObservationIgnored let natural: NaturalVoice
    @ObservationIgnored private let settings: UserDefaults
    @ObservationIgnored private var task: Task<Void, Never>?

    private static let key = "natural voice"

    init(
        file: VoiceFile = .heart,
        isSupported: Bool = Heart.isSupported,
        settings: UserDefaults = .standard,
        loader: @escaping @Sendable (URL) throws -> any SpeechMaker = Heart.load
    ) {
        self.file = file
        self.isSupported = isSupported
        self.settings = settings
        download = isSupported && file.isHere ? .here : .none
        isNatural = settings.object(forKey: Self.key) as? Bool ?? true
        let (news, feed) = AsyncStream.makeStream(of: NaturalVoice.News.self)
        natural = NaturalVoice(loader: loader, settings: settings) { feed.yield($0) }
        Task { [weak self] in
            for await item in news {
                switch item {
                case .status(let status): self?.status = status
                case .excuse(let excuse): self?.excuse = excuse
                }
            }
        }
    }

    /// True while answers are, or soon will be, spoken by Heart.
    var isHeartOn: Bool { download == .here && isNatural }

    /// Loads the voice if the wearer has chosen it. Call before the first answer is needed.
    func warmUp() {
        if isHeartOn { natural.load(file.place) }
    }

    func useHeart() {
        choose(natural: true)
        natural.load(file.place, again: true)
    }

    func useThePhonesVoice() {
        choose(natural: false)
        natural.unload()
    }

    private func choose(natural: Bool) {
        isNatural = natural
        settings.set(natural, forKey: Self.key)
    }

    func startDownload() {
        guard isSupported, download == .none else { return }
        problem = nil
        download = .running(.loading(0))
        task = Task {
            do {
                for try await step in VoiceDownload.start(file) where step != .done { download = .running(step) }
                guard !Task.isCancelled else { return }
                download = .here
                useHeart()
            } catch {
                guard !Task.isCancelled else { return }
                download = .none
                problem = error.localizedDescription
            }
        }
    }

    func stopDownload() {
        task?.cancel()
        download = .none
    }

    func removeDownload() {
        natural.unload()
        file.remove()
        download = .none
    }
}
