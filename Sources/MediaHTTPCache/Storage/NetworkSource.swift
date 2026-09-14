//
//  NetworkSource.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCDataNetworkSource: downloads an uncached byte range,
//  appends it to a cache segment file and serves the bytes while downloading.
//

import Foundation

/// Downloads one uncached byte interval, mirrors it into a `CacheUnitItem`
/// file and serves already downloaded bytes to the reader concurrently.
final class NetworkSource: DataSource {

    let range: ByteRange
    let request: DataRequest

    private let lock = NSLock()
    private var downloadTask: URLSessionDataTask?
    private var unitItem: CacheUnitItem?
    private var writingHandle: FileHandle?
    private var readingHandle: FileHandle?
    private var internalResponse: DataResponse?

    private var downloadLength: Int64 = 0
    private var downloadDidComplete = false
    private var hasPendingRead = false
    private var calledPrepare = false

    private(set) var isPrepared = false
    private(set) var isFinished = false
    private(set) var isClosed = false
    private(set) var error: NSError?
    private(set) var readedLength: Int64 = 0

    var onEvent: ((DataSourceEvent) -> Void)?
    var eventQueue = DispatchQueue(label: "MediaHTTPCache.networkSource.events")

    /// The response of the underlying download, valid after `.prepared`.
    var response: DataResponse? {
        lock.lock()
        defer { lock.unlock() }
        return internalResponse
    }

    init(request: DataRequest) {
        self.request = request
        self.range = request.range
        Log.shared.log(.networkSource, "Create network source\nrequest : \(request.url)\nrange : \(range)")
    }

    deinit {
        close()
    }

    // MARK: - DataSource

    func prepare() {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed, !calledPrepare else { return }
        calledPrepare = true
        downloadTask = Downloader.shared.download(
            request: request,
            onResponse: { [weak self] response in
                self?.handleResponse(response)
            },
            onData: { [weak self] data in
                self?.handleData(data)
            },
            onComplete: { [weak self] error in
                self?.handleComplete(error: error)
            })
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else { return }
        isClosed = true
        if !downloadDidComplete {
            downloadTask?.cancel()
            downloadTask = nil
        }
        closeReadingHandle()
        closeWritingHandle()
    }

    func read(_ length: Int) -> Data {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed, !isFinished, error == nil else { return Data() }

        if readedLength >= downloadLength {
            if downloadDidComplete {
                // Download shorter than the announced range - give up silently.
                closeReadingHandle()
                isFinished = true
            } else {
                // Nothing buffered yet - ask for a callback when data lands.
                hasPendingRead = true
            }
            return Data()
        }

        do {
            let limit = Int(min(downloadLength - readedLength, Int64(length)))
            guard limit > 0, let handle = readingHandle else { return Data() }
            let data = try handle.readUpTo(limit)
            readedLength += Int64(data.count)
            if let response = internalResponse, readedLength >= response.contentRange.length {
                isFinished = true
                closeReadingHandle()
            }
            return data
        } catch {
            emitOnQueue(.failed(CacheError.exceptionError("read failed: \(error.localizedDescription)")))
            return Data()
        }
    }

    // MARK: - Download Events

    /// Runs on the URLSession delegate queue.
    private func handleResponse(_ response: DataResponse) {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed, error == nil else { return }
        internalResponse = response

        let path = PathStore.segmentFilePath(for: request.url, offset: request.range.start)
        let item = CacheUnitItem(path: path, offset: request.range.start)
        unitItem = item
        if let unit = CacheUnitPool.shared.unit(for: request.url) {
            unit.insertUnitItem(item)
            unit.workingRelease()
        }
        writingHandle = FileHandle(forWritingAtPath: item.absolutePath)
        readingHandle = FileHandle(forReadingAtPath: item.absolutePath)

        guard !isPrepared else { return }
        isPrepared = true
        emitOnQueue(.prepared(response))
    }

    private func handleData(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed, error == nil else { return }
        do {
            guard let writingHandle else { return }
            try writingHandle.writeData(data)
            downloadLength += Int64(data.count)
            unitItem?.updateLength(downloadLength)
            if hasPendingRead {
                hasPendingRead = false
                emitOnQueue(.availableData)
            }
        } catch {
            emitOnQueue(.failed(CacheError.exceptionError("write failed: \(error.localizedDescription)")))
            if !downloadDidComplete {
                downloadTask?.cancel()
                downloadTask = nil
            }
        }
    }

    private func handleComplete(error: NSError?) {
        lock.lock()
        defer { lock.unlock() }
        downloadDidComplete = true
        closeWritingHandle()
        if isClosed {
            Log.shared.log(.networkSource, "Complete but closed")
        } else if self.error != nil {
            Log.shared.log(.networkSource, "Complete but failed")
        } else if let error, error.code != NSURLErrorCancelled {
            callbackForFailed(error)
        } else if let response = internalResponse, downloadLength >= response.contentRange.length {
            Log.shared.log(.networkSource, "Download finished : \(request.url)")
            emitOnQueue(.finishedDownload)
        } else {
            Log.shared.log(.networkSource, "Complete but unfinished, downloaded : \(downloadLength)")
        }
    }

    // MARK: - Private

    private func callbackForFailed(_ error: NSError) {
        guard self.error == nil else { return }
        self.error = error
        emitOnQueue(.failed(error))
    }

    private func closeReadingHandle() {
        try? readingHandle?.close()
        readingHandle = nil
    }

    private func closeWritingHandle() {
        if let writingHandle {
            writingHandle.synchronizeAndClose()
        }
        writingHandle = nil
    }

    private func emitOnQueue(_ event: DataSourceEvent) {
        let onEvent = self.onEvent
        eventQueue.async {
            onEvent?(event)
            Log.shared.log(.networkSource, "Event : \(event)")
        }
    }
}
