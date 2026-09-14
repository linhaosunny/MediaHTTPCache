//
//  DataSourceManager.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCDataSourceManager: sequences file/network sources
//  covering the requested byte range and preloads the next network segment.
//

import Foundation

/// Coordinates an ordered list of sources: reads from the current source,
/// switches to the next one when exhausted and always keeps one network
/// source downloading ahead ("预取下一段").
final class DataSourceManager {

    /// Consumer callbacks, delivered on `callbackQueue`.
    var onPrepared: (() -> Void)?
    var onReceiveResponse: ((DataResponse) -> Void)?
    var onAvailableData: (() -> Void)?
    var onFailed: ((NSError) -> Void)?

    let callbackQueue = DispatchQueue(label: "MediaHTTPCache.sourceManager.callbacks")

    private let lock = NSLock()
    private var sources: [DataSource] = []
    private var currentIndex = 0
    private var currentNetworkIndex = -1
    private var calledReceiveResponse = false
    private var calledPrepare = false

    private(set) var isPrepared = false
    private(set) var isFinished = false
    private(set) var isClosed = false
    private(set) var error: NSError?
    private(set) var readedLength: Int64 = 0

    init(sources: [DataSource]) {
        self.sources = sources
        for source in sources {
            if let fileSource = source as? FileSource {
                fileSource.onEvent = { [weak self] event in self?.handle(event: event, from: fileSource) }
                fileSource.eventQueue = callbackQueue
            } else if let networkSource = source as? NetworkSource {
                networkSource.onEvent = { [weak self] event in self?.handle(event: event, from: networkSource) }
                networkSource.eventQueue = callbackQueue
            }
        }
        Log.shared.log(.sourceManager, "Create manager, sources : \(sources.count)")
    }

    deinit {
        close()
    }

    // MARK: - Control

    func prepare() {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed, !calledPrepare else { return }
        calledPrepare = true
        sources.sort { $0.range.start < $1.range.start }
        currentIndex = 0
        currentNetworkIndex = sources.firstIndex { $0 is NetworkSource } ?? -1
        Log.shared.log(.sourceManager,
                       "Prepare, current : \(String(describing: sources.indices.contains(currentIndex) ? sources[currentIndex] : nil)), network : \(currentNetworkIndex)")
        // Download ahead: the network source after the current position starts
        // even while the reader consumes file sources.
        if currentNetworkIndex >= 0 {
            sources[currentNetworkIndex].prepare()
        }
        if currentIndex < sources.count {
            let current = sources[currentIndex]
            if current is FileSource {
                current.prepare()
            } else if currentNetworkIndex != currentIndex {
                current.prepare()
            }
        }
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else { return }
        isClosed = true
        for source in sources {
            source.close()
        }
    }

    // MARK: - Reading

    func read(_ length: Int) -> Data {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed, !isFinished, error == nil, currentIndex < sources.count else { return Data() }
        let data = sources[currentIndex].read(length)
        readedLength += Int64(data.count)
        if sources[currentIndex].isFinished {
            currentIndex += 1
            if currentIndex < sources.count {
                Log.shared.log(.sourceManager, "Switch to next source : \(currentIndex)")
                let next = sources[currentIndex]
                if next is FileSource {
                    next.prepare()
                }
            } else {
                Log.shared.log(.sourceManager, "All sources finished")
                isFinished = true
            }
        }
        return data
    }

    // MARK: - Source Events (on callbackQueue)

    /// Events are re-dispatched asynchronously onto `callbackQueue` so that
    /// consumers may call `read(_:)` from inside a callback without
    /// dead-locking on the manager lock (the lock is not recursive).
    private func handle(event: DataSourceEvent, from source: DataSource) {
        callbackQueue.async { [weak self] in
            guard let self else { return }
            self.handleAsync(event)
        }
    }

    private func handleAsync(_ event: DataSourceEvent) {
        switch event {
        case .prepared(let response):
            var shouldPrepare = false
            var shouldRespond = false
            lock.lock()
            if !isClosed {
                if !isPrepared {
                    isPrepared = true
                    shouldPrepare = true
                }
                if response != nil, !calledReceiveResponse {
                    calledReceiveResponse = true
                    shouldRespond = true
                }
            }
            let preparedHandler = onPrepared
            let responseHandler = onReceiveResponse
            lock.unlock()
            // Callbacks run outside the lock: consumers are free to call
            // read(_:) without dead-locking on this manager's lock.
            if shouldPrepare { preparedHandler?() }
            if shouldRespond, let response { responseHandler?(response) }
        case .availableData:
            lock.lock()
            let closed = isClosed
            let handler = onAvailableData
            lock.unlock()
            guard !closed else { return }
            handler?()
        case .finishedDownload:
            lock.lock()
            var nextToPrepare: NetworkSource?
            if !isClosed,
               let nextIndex = sources.indices.first(where: { $0 > currentNetworkIndex && sources[$0] is NetworkSource }) {
                currentNetworkIndex = nextIndex
                nextToPrepare = sources[nextIndex] as? NetworkSource
            }
            lock.unlock()
            if let nextToPrepare {
                nextToPrepare.prepare()
                Log.shared.log(.sourceManager, "Prefetch next network source")
            }
        case .failed(let error):
            lock.lock()
            var handler: ((NSError) -> Void)?
            if !isClosed, self.error == nil {
                self.error = error
                handler = onFailed
                Log.shared.log(.sourceManager, "Failure : \(error.code)")
            }
            lock.unlock()
            handler?(error)
        }
    }
}
