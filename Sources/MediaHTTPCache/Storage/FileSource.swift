//
//  FileSource.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCDataFileSource: reads an already cached segment.
//

import Foundation

/// Serves bytes of one cached segment file; `range` describes the segment
/// inside the whole content, `readRange` the actually requested window.
final class FileSource: DataSource {

    let range: ByteRange
    let readRange: ByteRange

    private let lock = NSLock()
    private let path: String
    private var readingHandle: FileHandle?

    private(set) var isPrepared = false
    private(set) var isFinished = false
    private(set) var isClosed = false
    private(set) var error: NSError?
    private(set) var readedLength: Int64 = 0

    var onEvent: ((DataSourceEvent) -> Void)?
    var eventQueue = DispatchQueue(label: "MediaHTTPCache.fileSource.events")

    init(path: String, range: ByteRange, readRange: ByteRange) {
        self.path = path
        self.range = range
        self.readRange = readRange
        Log.shared.log(.fileSource, "Create file source\npath : \(path)\nrange : \(range)\nreadRange : \(readRange)")
    }

    deinit {
        closeReadingHandle()
    }

    func prepare() {
        lock.lock()
        defer { lock.unlock() }
        guard !isPrepared else { return }
        do {
            let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
            try handle.seek(toOffset: UInt64(max(readRange.start, 0)))
            readingHandle = handle
            isPrepared = true
            emitOnQueue(.prepared(nil))
        } catch {
            emitOnQueue(.failed(CacheError.exceptionError("open/seek failed: \(error.localizedDescription)")))
        }
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else { return }
        isClosed = true
        closeReadingHandle()
    }

    func read(_ length: Int) -> Data {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed, !isFinished, error == nil else { return Data() }
        do {
            let wantedLength = readRange.length - readedLength
            let limit = Int(min(wantedLength, Int64(length)))
            guard limit > 0, let handle = readingHandle else { return Data() }
            let data = try handle.readUpTo(limit)
            readedLength += Int64(data.count)
            if readedLength >= readRange.length {
                closeReadingHandle()
                isFinished = true
            }
            return data
        } catch {
            emitOnQueue(.failed(CacheError.exceptionError("read failed: \(error.localizedDescription)")))
            return Data()
        }
    }

    private func closeReadingHandle() {
        try? readingHandle?.close()
        readingHandle = nil
    }

    private func emitOnQueue(_ event: DataSourceEvent) {
        let onEvent = self.onEvent
        eventQueue.async {
            onEvent?(event)
            Log.shared.log(.fileSource, "Event : \(event)")
        }
    }
}
