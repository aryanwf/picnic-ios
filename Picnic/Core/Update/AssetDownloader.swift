import Foundation

/// One file download through a delegate-based `URLSession`, so it can report progress and strip the
/// `Authorization` header on redirect. Cancels with the calling task.
final class AssetDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    typealias Progress = @Sendable (_ written: Int64, _ expected: Int64) -> Void

    private let lock = NSLock()
    private let destination: URL
    private let onProgress: Progress
    private var continuation: CheckedContinuation<URL, Error>?
    private var task: URLSessionDownloadTask?
    private var pendingError: UpdateError?
    private var finishedFile: URL?
    private var isCancelled = false

    init(destination: URL, onProgress: @escaping Progress) {
        self.destination = destination
        self.onProgress = onProgress
    }

    func download(_ request: URLRequest) async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                let configuration = URLSessionConfiguration.ephemeral
                configuration.timeoutIntervalForRequest = 60
                configuration.timeoutIntervalForResource = 60 * 30
                configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
                configuration.urlCache = nil
                let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
                let task = session.downloadTask(with: request)
                let cancelledEarly: Bool = lock.withLock {
                    self.continuation = continuation
                    self.task = task
                    return self.isCancelled
                }
                task.resume()
                if cancelledEarly {
                    task.cancel()
                }
                session.finishTasksAndInvalidate()
            }
        } onCancel: {
            self.cancel()
        }
    }

    func cancel() {
        let task: URLSessionDownloadTask? = lock.withLock {
            isCancelled = true
            return self.task
        }
        task?.cancel()
    }

    @objc(URLSession:task:willPerformHTTPRedirection:newRequest:completionHandler:)
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(GitHubClient.strippingAuthorizationIfNeeded(request))
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        onProgress(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        if let error = GitHubClient.error(forStatus: status, context: UpdateConfig.ipaAssetName) {
            lock.withLock { pendingError = error }
            return
        }
        // The temporary file is deleted when this method returns, so move it now.
        let fileManager = FileManager.default
        do {
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.moveItem(at: location, to: destination)
            lock.withLock { finishedFile = destination }
        } catch {
            lock.withLock { pendingError = .fileSystem("Couldn't keep the downloaded file: \(error.localizedDescription)") }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let state: (CheckedContinuation<URL, Error>?, UpdateError?, URL?, Bool) = lock.withLock {
            let pending = continuation
            continuation = nil
            return (pending, pendingError, finishedFile, isCancelled)
        }
        guard let continuation = state.0 else { return }
        if let error {
            if state.3 || (error as? URLError)?.code == .cancelled {
                continuation.resume(throwing: UpdateError.cancelled)
            } else {
                continuation.resume(throwing: UpdateError.wrap(error))
            }
            return
        }
        if let pendingError = state.1 {
            continuation.resume(throwing: pendingError)
            return
        }
        if let file = state.2 {
            continuation.resume(returning: file)
        } else {
            continuation.resume(throwing: UpdateError.network("The download finished without a file."))
        }
    }
}
