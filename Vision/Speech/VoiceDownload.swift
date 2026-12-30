import CryptoKit
import Foundation

/// The file with the natural voice. It is too large to put in the app.
nonisolated struct VoiceFile: Sendable {
    let source: URL
    let size: Int64
    let sha256: String
    let folder: URL

    /// The model looks at the name, so it stays as Google gave it.
    var place: URL { folder.appending(path: source.lastPathComponent) }

    /// Google's own copy of Kokoro-82M, at one fixed version. If the file ever changes, the
    /// checksum refuses it.
    static let heart = VoiceFile(
        source: URL(string: "https://huggingface.co/litert-community/Kokoro-82M/resolve/d59e0ad77eca53c26b9e493ddec7de7af481952c/kokoro_int8_gpu_fp16.litertlm")!,
        size: 294_750_530,
        sha256: "1ef178b127ec48c737daf17eabb4cea5f6b3ffbc510aced270fe5c267bbeac52",
        folder: .applicationSupportDirectory.appending(path: "Voice", directoryHint: .isDirectory)
    )

    var isHere: Bool {
        (try? FileManager.default.attributesOfItem(atPath: place.path)[.size] as? Int64) == size
    }

    /// Checks a finished download and puts it in its place.
    func take(_ download: URL) throws {
        defer { try? FileManager.default.removeItem(at: download) }
        guard try Self.checksum(of: download) == sha256 else { throw ConnectionProblem("The download was damaged. Try again.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: place)
        try FileManager.default.moveItem(at: download, to: place)
        // It can be downloaded again, so it does not belong in the user's backup.
        var place = place
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try place.setResourceValues(values)
    }

    func remove() {
        try? FileManager.default.removeItem(at: folder)
    }

    private static func checksum(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let part = try autoreleasepool(invoking: { try handle.read(upToCount: 4 << 20) }), !part.isEmpty { hash.update(data: part) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Fetches one file over Wi-Fi, and carries on where it stopped when the connection drops.
nonisolated final class VoiceDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    enum Step: Sendable, Equatable {
        case waitingForWiFi
        /// 0 to 1.
        case loading(Double)
        case checking
        case done
    }

    private let file: VoiceFile
    private let steps: AsyncThrowingStream<Step, any Error>.Continuation
    private var retries = 0

    private init(_ file: VoiceFile, steps: AsyncThrowingStream<Step, any Error>.Continuation) {
        self.file = file
        self.steps = steps
    }

    /// Ending the task that reads the steps also ends the download.
    static func start(_ file: VoiceFile) -> AsyncThrowingStream<Step, any Error> {
        AsyncThrowingStream { steps in
            let setup = URLSessionConfiguration.ephemeral
            setup.waitsForConnectivity = true
            // 295 MB is too much for a mobile plan.
            setup.allowsExpensiveNetworkAccess = false
            setup.allowsConstrainedNetworkAccess = false
            let session = URLSession(configuration: setup, delegate: VoiceDownload(file, steps: steps), delegateQueue: nil)
            steps.onTermination = { _ in session.invalidateAndCancel() }
            session.downloadTask(with: file.source).resume()
        }
    }

    func urlSession(_: URLSession, taskIsWaitingForConnectivity _: URLSessionTask) {
        steps.yield(.waitingForWiFi)
    }

    func urlSession(_: URLSession, downloadTask _: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten written: Int64, totalBytesExpectedToWrite _: Int64) {
        steps.yield(.loading(min(Double(written) / Double(file.size), 1)))
    }

    func urlSession(_: URLSession, downloadTask task: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let answer = task.response as? HTTPURLResponse, answer.statusCode >= 400 {
            return steps.finish(throwing: ConnectionProblem("The voice is not available right now. Try again later."))
        }
        steps.yield(.checking)
        do {
            // The system deletes its own copy as soon as this returns.
            let copy = URL.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.moveItem(at: location, to: copy)
            try file.take(copy)
            steps.yield(.done)
            steps.finish()
        } catch {
            steps.finish(throwing: Self.explained(error))
        }
    }

    func urlSession(_ session: URLSession, task _: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let error else { return }
        // Leaving the app for a while ends the connection.
        if retries < 5, let rest = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            retries += 1
            return session.downloadTask(withResumeData: rest).resume()
        }
        steps.finish(throwing: Self.explained(error))
    }

    private static func explained(_ error: any Error) -> any Error {
        switch error {
        case is ConnectionProblem: error
        case CocoaError.fileWriteOutOfSpace, URLError.cannotWriteToFile: ConnectionProblem("There is not enough free space on this iPhone.")
        default: ConnectionProblem("The download stopped. Check the Wi-Fi and try again.")
        }
    }
}
