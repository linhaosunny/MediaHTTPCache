//
//  CacheUnit.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCDataUnit: metadata + segment items of one cached URL.
//

import Foundation

/// Receives metadata changes of a `CacheUnit`.
protocol CacheUnitDelegate: AnyObject {
    func unitDidChangeMetadata(_ unit: CacheUnit)
}

/// Aggregates all cached segments of a single URL. Thread safe via an
/// internal recursive lock; persists itself through `CacheUnitSnapshot` (JSON).
public final class CacheUnit {

    /// Header keys kept from the origin response.
    private static let responseHeaderWhitelist = ["Accept-Ranges", "Connection", "Content-Type", "Server"]

    public let url: URL
    public let key: String
    public private(set) var createTimeInterval: TimeInterval
    public private(set) var responseHeaders: [String: String] = [:]
    public private(set) var totalLength: Int64 = 0
    public private(set) var workingCount = 0
    public private(set) var error: NSError?

    weak var delegate: CacheUnitDelegate?

    private let lock = NSRecursiveLock()
    private var items: [CacheUnitItem] = []

    // MARK: - Lifecycle

    init(url: URL) {
        self.url = url
        self.key = URLKeyCoder.shared.key(for: url)
        self.createTimeInterval = Date().timeIntervalSince1970
        Log.shared.log(.unit, "Create unit\nURL : \(url)\nkey : \(key)")
    }

    /// Restores a unit from persisted metadata, dropping empty segments.
    init(snapshot: CacheUnitSnapshot) {
        self.url = snapshot.url
        self.key = snapshot.key
        self.createTimeInterval = snapshot.createTimeInterval
        self.responseHeaders = snapshot.responseHeaders
        self.totalLength = snapshot.totalLength
        self.items = snapshot.items.map { $0.item }
        // Remove segment files that carry no data anymore.
        let empties = items.filter { $0.length == 0 }
        for item in empties {
            PathStore.deleteFile(atPath: item.absolutePath)
        }
        items.removeAll { $0.length == 0 }
        sortItems()
        Log.shared.log(.unit, "Restore unit\nURL : \(url)\nkey : \(key)\ntotalLength : \(totalLength)\nitems : \(items.count)")
    }

    var snapshot: CacheUnitSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return CacheUnitSnapshot(url: url,
                                 key: key,
                                 createTimeInterval: createTimeInterval,
                                 responseHeaders: responseHeaders,
                                 totalLength: totalLength,
                                 items: items.map { $0.snapshot() })
    }

    // MARK: - Items

    /// Immutable snapshots of the current segments, sorted by offset.
    func unitItems() -> [CacheUnitItemSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        return items.map { $0.snapshot() }
    }

    func insertUnitItem(_ item: CacheUnitItem) {
        lock.lock()
        items.append(item)
        sortItems()
        lock.unlock()
        delegate?.unitDidChangeMetadata(self)
    }

    private func sortItems() {
        items.sort {
            if $0.offset != $1.offset { return $0.offset < $1.offset }
            return $0.length > $1.length
        }
    }

    // MARK: - Metadata

    func updateResponseHeaders(_ headers: [String: String], totalLength: Int64) {
        var needs = false
        lock.lock()
        var filtered: [String: String] = [:]
        for key in Self.responseHeaderWhitelist {
            if let value = headers[key] { filtered[key] = value }
        }
        if self.totalLength != totalLength || self.responseHeaders != filtered {
            self.responseHeaders = filtered
            self.totalLength = totalLength
            needs = true
        }
        lock.unlock()
        if needs {
            delegate?.unitDidChangeMetadata(self)
        }
    }

    /// File URL of the merged complete file, when every byte is cached.
    public var completeURL: URL? {
        lock.lock()
        defer { lock.unlock() }
        guard let first = items.first,
              first.offset == 0, first.length > 0, first.length == totalLength else { return nil }
        return URL(fileURLWithPath: first.absolutePath)
    }

    /// Sum of all segment lengths (overlaps counted twice).
    public var cacheLength: Int64 {
        lock.lock()
        defer { lock.unlock() }
        return items.reduce(0) { $0 + $1.length }
    }

    /// Cached length ignoring overlaps between segments.
    public var validLength: Int64 {
        lock.lock()
        defer { lock.unlock() }
        var offset: Int64 = 0
        var length: Int64 = 0
        for item in items {
            let invalidLength = max(offset - item.offset, 0)
            let valid = max(item.length - invalidLength, 0)
            offset = max(offset, item.offset + item.length)
            length += valid
        }
        return length
    }

    var lastItemCreateInterval: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return items.map(\.createTimeInterval).max() ?? createTimeInterval
    }

    // MARK: - Working Count

    func workingRetain() {
        lock.lock()
        defer { lock.unlock() }
        workingCount += 1
        Log.shared.log(.unit, "Working retain  : \(workingCount)")
    }

    /// Releases a working holder and merges segments once nobody is working.
    func workingRelease() {
        var needs = false
        lock.lock()
        workingCount -= 1
        Log.shared.log(.unit, "Working release : \(workingCount)")
        needs = mergeFilesIfNeeded()
        lock.unlock()
        if needs {
            delegate?.unitDidChangeMetadata(self)
        }
    }

    // MARK: - File Control

    func deleteFiles() {
        lock.lock()
        defer { lock.unlock() }
        guard url.absoluteString.isEmpty == false else { return }
        PathStore.deleteDirectory(atPath: PathStore.contentDirectoryPath(for: url))
        Log.shared.log(.unit, "Delete files")
    }

    /// Merges all segments into the complete file when the whole content is cached.
    private func mergeFilesIfNeeded() -> Bool {
        if workingCount > 0 || totalLength == 0 || items.isEmpty { return false }
        let completePath = PathStore.completeFilePath(for: url)
        if items.first!.absolutePath == completePath { return false }
        if totalLength != validLength { return false }

        Log.shared.log(.unit, "Merge begin, total : \(totalLength)")
        var failure: Error?
        var offset: Int64 = 0
        PathStore.deleteFile(atPath: completePath)
        PathStore.createFile(atPath: completePath)
        guard let writingHandle = FileHandle(forWritingAtPath: completePath) else { return false }

        for item in items {
            if failure != nil { break }
            assert(offset >= item.offset, "invalid unit item.")
            if offset >= item.offset + item.length {
                Log.shared.log(.unit, "Merge skip item")
                continue
            }
            guard let readingHandle = FileHandle(forReadingAtPath: item.absolutePath) else {
                failure = CacheError.exceptionError("open segment failed: \(item.absolutePath)")
                break
            }
            do {
                try readingHandle.seek(toOffset: UInt64(max(offset - item.offset, 0)))
                while failure == nil {
                    let data = try readingHandle.readUpTo(1024 * 1024)
                    if data.isEmpty { break }
                    do {
                        try writingHandle.writeData(data)
                    } catch {
                        failure = error
                    }
                }
            } catch {
                failure = error
            }
            try? readingHandle.close()
            offset = item.offset + item.length
        }
        writingHandle.synchronizeAndClose()

        if failure != nil || PathStore.size(atPath: completePath) != totalLength {
            Log.shared.log(.unit, "Merge failed : \(String(describing: failure))")
            PathStore.deleteFile(atPath: completePath)
            return false
        }
        Log.shared.log(.unit, "Merge finished : \(completePath)")
        let merged = CacheUnitItem(path: completePath, offset: 0)
        merged.updateLength(totalLength)
        for item in items {
            PathStore.deleteFile(atPath: item.absolutePath)
        }
        items.removeAll()
        items.append(merged)
        return true
    }
}

/// Codable snapshot of `CacheUnit`.
struct CacheUnitSnapshot: Codable {

    var url: URL
    var key: String
    var createTimeInterval: TimeInterval
    var responseHeaders: [String: String]
    var totalLength: Int64
    var items: [CacheUnitItemSnapshot]
}
