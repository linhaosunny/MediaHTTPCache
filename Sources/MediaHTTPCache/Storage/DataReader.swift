//
//  DataReader.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCDataReader: serves a byte range from cache first,
//  falling back to network downloads for the uncached gaps.
//

import Foundation

/// Reads a requested byte range of a URL, combining cached segments
/// (`FileSource`) with live downloads (`NetworkSource`).
///
/// Usage: set the callbacks, call `prepare()`, then pull data with `read(_:)`
/// whenever `onAvailableData` fires. Thread safe.
public final class DataReader {

    /// Callbacks, delivered asynchronously on `callbackQueue`.
    public var onPrepared: ((DataReader) -> Void)?
    public var onAvailableData: ((DataReader) -> Void)?
    public var onFailed: ((DataReader, NSError) -> Void)?

    /// Free slot for consumers to attach context (e.g. a model object).
    public var object: Any?

    public let request: DataRequest

    public private(set) var response: DataResponse?
    public private(set) var error: NSError?

    public private(set) var isPrepared = false
    public private(set) var isFinished = false
    public private(set) var isClosed = false

    /// Bytes handed out through `read(_:)` so far.
    public private(set) var readedLength: Int64 = 0

    /// `readedLength / contentLength` while the length is known.
    public var progress: Double {
        guard let response = response, response.contentLength > 0 else { return 0 }
        return Double(readedLength) / Double(response.contentLength)
    }

    let callbackQueue = DispatchQueue(label: "MediaHTTPCache.dataReader.callbacks")

    private let lock = NSRecursiveLock()
    private var unit: CacheUnit?
    private var sourceManager: DataSourceManager?
    private var calledPrepare = false

    init(request: DataRequest) {
        // The working count on the unit is balanced in close()/deinit.
        let unit = CacheUnitPool.shared.unit(for: request.url)
        self.unit = unit
        // Clip the request to the known total length (no-op when unknown).
        self.request = request.withTotalLength(unit?.totalLength ?? 0)
        Log.shared.log(.dataReader, "Create reader\noriginal : \(request.url)\nfinal : \(self.request)")
    }

    deinit {
        close()
    }

    // MARK: - Control

    public func prepare() {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed, !calledPrepare else { return }
        calledPrepare = true
        prepareSourceManager()
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else { return }
        isClosed = true
        sourceManager?.close()
        sourceManager = nil
        unit?.workingRelease()
        unit = nil
    }

    // MARK: - Reading

    /// Reads up to `length` bytes; empty data means "wait for onAvailableData".
    /// Must be called after `prepare()`.
    public func read(_ length: Int) -> Data {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed, !isFinished, error == nil else { return Data() }
        let data = sourceManager?.read(length) ?? Data()
        if !data.isEmpty {
            readedLength += Int64(data.count)
        }
        if sourceManager?.isFinished == true {
            isFinished = true
            close()
        }
        return data
    }

    // MARK: - Source Assembly

    private func prepareSourceManager() {
        guard let unit else { return }
        var fileSources: [FileSource] = []
        var networkSources: [NetworkSource] = []

        var min = request.range.start
        let max = request.range.end
        for item in unit.unitItems() {
            var itemMin = item.offset
            var itemMax = item.offset + item.length - 1
            if itemMax < min || itemMin > max { continue }
            if min > itemMin { itemMin = min }
            if max < itemMax { itemMax = max }
            min = itemMax + 1
            let range = ByteRange(start: item.offset, end: item.offset + item.length - 1)
            let readRange = ByteRange(start: itemMin - item.offset, end: itemMax - item.offset)
            fileSources.append(FileSource(path: item.absolutePath, range: range, readRange: readRange))
        }
        fileSources.sort { $0.range.start < $1.range.start }

        var offset = request.range.start
        var length = request.range.length
        for source in fileSources {
            let delta = source.range.start + source.readRange.start - offset
            if delta > 0 {
                networkSources.append(NetworkSource(request: request.withRange(
                    ByteRange(start: offset, end: offset + delta - 1))))
                offset += delta
                length -= delta
            }
            offset += source.readRange.length
            length -= source.readRange.length
        }
        if length > 0 {
            networkSources.append(NetworkSource(request: request.withRange(
                ByteRange(start: offset, end: request.range.end))))
        }

        let manager = DataSourceManager(sources: fileSources + networkSources)
        manager.onPrepared = { [weak self] in self?.handlePrepared() }
        manager.onReceiveResponse = { [weak self] response in
            self?.handleReceiveResponse(response)
        }
        manager.onAvailableData = { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let closed = self.isClosed
            let handler = self.onAvailableData
            self.lock.unlock()
            guard !closed else { return }
            // Async delivery lets consumers call read(_:) inside the callback.
            self.callbackQueue.async { [weak self] in
                guard let self else { return }
                handler?(self)
            }
        }
        manager.onFailed = { [weak self] error in
            self?.handleFailed(error)
        }
        sourceManager = manager
        manager.prepare()
    }

    // MARK: - Manager Events

    private func handlePrepared() {
        lock.lock()
        defer { lock.unlock() }
        callbackForPrepared()
    }

    private func handleReceiveResponse(_ response: DataResponse) {
        lock.lock()
        defer { lock.unlock() }
        unit?.updateResponseHeaders(response.headers, totalLength: response.totalLength)
        callbackForPrepared()
    }

    private func handleFailed(_ error: NSError) {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed, self.error == nil else { return }
        self.error = error
        let request = self.request
        Log.shared.addError(error, for: request.url)
        close()
        // Async delivery lets consumers inspect state safely in the callback.
        callbackQueue.async { [weak self] in
            guard let self else { return }
            self.onFailed?(self, error)
        }
    }

    private func callbackForPrepared() {
        guard !isClosed, !isPrepared else { return }
        guard let unit, unit.totalLength > 0 else { return }
        guard sourceManager?.isPrepared == true else { return }

        let totalLength = unit.totalLength
        let range = request.range.ensuringLength(totalLength)
        let headers = range.filledIntoResponseHeaders(unit.responseHeaders, totalLength: totalLength)
        response = DataResponse(url: request.url, headers: headers)
        isPrepared = true
        callbackQueue.async { [weak self] in
            guard let self else { return }
            self.onPrepared?(self)
        }
    }
}
