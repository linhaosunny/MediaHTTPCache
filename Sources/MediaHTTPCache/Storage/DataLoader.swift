//
//  DataLoader.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCDataLoader: drains a DataReader to preload content.
//

import Foundation

/// Drives a `DataReader` to completion without consuming the bytes - used to
/// preload media into the cache (e.g. the next songs in a playlist).
///
/// HLS (m3u8) content is not supported by the loader; preload the playlist
/// URL through a plain request instead.
public final class DataLoader {

    /// Callbacks, delivered on the reader's internal callback queue.
    public var onFinish: ((DataLoader) -> Void)?
    public var onFailed: ((DataLoader, NSError) -> Void)?
    public var onProgressChanged: ((DataLoader, Double) -> Void)?

    /// Free slot for consumers to attach context (e.g. a model object).
    public var object: Any?

    public let request: DataRequest

    public var response: DataResponse? { reader.response }
    public var error: NSError? { reader.error }
    public var isFinished: Bool { reader.isFinished }
    public var isClosed: Bool { reader.isClosed }

    public private(set) var loadedLength: Int64 = 0
    public private(set) var progress: Double = 0

    private let reader: DataReader

    init(request: DataRequest) {
        self.reader = DataReader(request: request)
        self.request = request
        reader.onPrepared = { [weak self] _ in self?.drainReader() }
        reader.onAvailableData = { [weak self] _ in self?.drainReader() }
        reader.onFailed = { [weak self] _, error in
            guard let self else { return }
            self.onFailed?(self, error)
        }
        Log.shared.log(.dataLoader, "Create loader\nrequest : \(request.url)")
    }

    deinit {
        close()
    }

    // MARK: - Control

    public func prepare() {
        reader.prepare()
    }

    public func close() {
        reader.close()
    }

    // MARK: - Draining

    private func drainReader() {
        while true {
            let data = reader.read(1024 * 1024)
            if reader.isFinished {
                loadedLength = reader.readedLength
                progress = 1.0
                onProgressChanged?(self, progress)
                Log.shared.log(.dataLoader, "Loader finished : \(request.url)")
                onFinish?(self)
                return
            }
            if data.isEmpty {
                return
            }
            loadedLength = reader.readedLength
            if let response = reader.response, response.contentLength > 0 {
                progress = Double(reader.readedLength) / Double(response.contentLength)
            }
            onProgressChanged?(self, progress)
        }
    }
}
