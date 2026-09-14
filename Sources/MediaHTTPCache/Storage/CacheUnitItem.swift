//
//  CacheUnitItem.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCDataUnitItem: one contiguously cached file segment.
//

import Foundation

/// A cached byte segment of a `CacheUnit`, backed by a single file on disk.
/// Reference type: the writing `NetworkSource` mutates `length` while the
/// owning `CacheUnit` snapshots it.
public final class CacheUnitItem {

    public let relativePath: String
    public let createTimeInterval: TimeInterval
    public let offset: Int64

    public var absolutePath: String { PathStore.absolutePath(relativePath) }
    public private(set) var length: Int64

    private let lock = NSLock()

    init(path: String, offset: Int64) {
        self.createTimeInterval = Date().timeIntervalSince1970
        self.relativePath = PathStore.relativePath(path)
        self.offset = offset
        self.length = PathStore.size(atPath: PathStore.absolutePath(relativePath))
        Log.shared.log(.unitItem, "Create unit item\npath : \(path)\noffset : \(offset)\nlength : \(length)")
    }

    /// Refreshes the cached length after new bytes were appended to the file.
    func updateLength(_ length: Int64) {
        lock.lock()
        defer { lock.unlock() }
        self.length = length
        Log.shared.log(.unitItem, "Set length : \(length)")
    }

    /// Immutable snapshot of the item.
    func snapshot() -> CacheUnitItemSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return CacheUnitItemSnapshot(relativePath: relativePath,
                                     createTimeInterval: createTimeInterval,
                                     offset: offset,
                                     length: length)
    }
}

/// Codable snapshot of `CacheUnitItem`, persisted with the unit metadata.
struct CacheUnitItemSnapshot: Codable {

    var relativePath: String
    var createTimeInterval: TimeInterval
    var offset: Int64
    var length: Int64

    var absolutePath: String { PathStore.absolutePath(relativePath) }

    var item: CacheUnitItem {
        CacheUnitItem(path: PathStore.absolutePath(relativePath), offset: offset)
    }
}
