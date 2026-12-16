import Foundation

public struct DownloadProgress: Sendable {
    public let fractionCompleted: Double
    public let downloadedBytes: Int64
    public let totalBytes: Int64
}

public final class ModelDownloader: NSObject, URLSessionDownloadDelegate {
    private var session: URLSession?
    private var activeTask: URLSessionDownloadTask?
    private var destinationURL: URL?
    private var progressHandler: ((DownloadProgress) -> Void)?
    private var continuation: CheckedContinuation<URL, Error>?
    private var lastProgressEmitTime: CFAbsoluteTime = 0
    private let lock = NSLock()

    public func download(
        from remoteURL: URL,
        to destinationURL: URL,
        onProgress: @escaping (DownloadProgress) -> Void
    ) async throws -> URL {
        try EccoPaths.ensureDirectories()
        return try await withCheckedThrowingContinuation { cont in
            lock.lock()
            self.destinationURL = destinationURL
            self.progressHandler = onProgress
            self.continuation = cont
            self.lastProgressEmitTime = 0
            let config = URLSessionConfiguration.default
            let sess = URLSession(configuration: config, delegate: self, delegateQueue: nil)
            self.session = sess
            let task = sess.downloadTask(with: remoteURL)
            self.activeTask = task
            lock.unlock()
            task.resume()
        }
    }

    public func cancel() {
        lock.lock()
        let task = activeTask
        lock.unlock()
        task?.cancel()
    }

    private func resumeOnce(with result: Result<URL, Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        let sess = session
        session = nil
        activeTask = nil
        progressHandler = nil
        lock.unlock()
        sess?.invalidateAndCancel()
        switch result {
        case .success(let url):
            cont?.resume(returning: url)
        case .failure(let err):
            cont?.resume(throwing: err)
        }
    }

    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let now = CFAbsoluteTimeGetCurrent()
        let isFinalChunk = totalBytesExpectedToWrite > 0 && totalBytesWritten >= totalBytesExpectedToWrite
        lock.lock()
        let shouldEmit = isFinalChunk || (now - lastProgressEmitTime >= 0.12)
        if shouldEmit {
            lastProgressEmitTime = now
        }
        let handler = shouldEmit ? progressHandler : nil
        lock.unlock()
        guard let handler else { return }
        let fraction = totalBytesExpectedToWrite > 0
            ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
            : 0.0
        handler(DownloadProgress(
            fractionCompleted: min(max(fraction, 0.0), 1.0),
            downloadedBytes: totalBytesWritten,
            totalBytes: totalBytesExpectedToWrite
        ))
    }

    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        lock.lock()
        let dest = destinationURL
        lock.unlock()

        guard let dest else {
            resumeOnce(with: .failure(NSError(domain: "EccoDownloader", code: -1, userInfo: [NSLocalizedDescriptionKey: "Missing download destination."])))
            return
        }

        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            resumeOnce(with: .failure(NSError(domain: "EccoDownloader", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "Download failed with HTTP status \(http.statusCode)."])))
            return
        }

        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.moveItem(at: location, to: dest)
            resumeOnce(with: .success(dest))
        } catch {
            resumeOnce(with: .failure(error))
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            resumeOnce(with: .failure(error))
        }
    }
}
