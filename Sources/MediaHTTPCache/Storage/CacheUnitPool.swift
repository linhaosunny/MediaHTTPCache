//
//  CacheUnitPool.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCDataUnitPool: unit registry, LRU eviction, archiving.
//

import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Central registry of `CacheUnit`s. Holds the working count protocol used by
/// readers/loaders, evicts least recently used units when the cache limit is
/// exceeded and debounces metadata archiving.
final class CacheUnitPool {

    static let shared = CacheUnitPool()

    private let lock = NSRecursiveLock()
    private let store: CacheUnitStore
    private let archiveQueue = DispatchQueue(label: "MediaHTTPCache.archiveQueue")
    private var expectArchiveIndex: Int64 = 0
    private var actualArchiveIndex: Int64 = 0

    /// Maximum cache length in bytes, default 500 MB.
    var maxCacheLength: Int64 = 500 * 1024 * 1024 {
        didSet { setNeedsArchive() }
    }

    private init() {
        self.store = CacheUnitStore(path: PathStore.archiveFilePath)
        for unit in store.allUnits {
            unit.delegate = self
        }
        #if canImport(UIKit)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(handleLifecycleNotification),
                           name: UIApplication.willTerminateNotification, object: nil)
        center.addObserver(self, selector: #selector(handleLifecycleNotification),
                           name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(handleLifecycleNotification),
                           name: UIApplication.willResignActiveNotification, object: nil)
        #endif
        Log.shared.log(.unitPool, "Create pool, units : \(store.allUnits.count)")
    }

    deinit {
        #if canImport(UIKit)
        NotificationCenter.default.removeObserver(self)
        #endif
    }

    // MARK: - Unit Access

    /// Returns the unit for the URL, creating it when necessary.
    /// The caller becomes a working holder and must balance with `workingRelease()`.
    func unit(for url: URL) -> CacheUnit? {
        guard !url.absoluteString.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let key = URLKeyCoder.shared.key(for: url)
        var unit = store.unit(withKey: key)
        if unit == nil {
            let newUnit = CacheUnit(url: url)
            newUnit.delegate = self
            store.put(newUnit)
            setNeedsArchive()
            unit = newUnit
            Log.shared.log(.unitPool, "Insert unit : \(url)")
        }
        unit!.workingRetain()
        return unit
    }

    var totalCacheLength: Int64 {
        lock.lock()
        defer { lock.unlock() }
        return store.allUnits.reduce(0) { $0 + $1.cacheLength }
    }

    // MARK: - Cache Items

    func cacheItem(for url: URL) -> CacheItem? {
        guard !url.absoluteString.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let unit = store.unit(withKey: URLKeyCoder.shared.key(for: url)) else { return nil }
        let zones = unit.unitItems().map { CacheZone(offset: $0.offset, length: $0.length) }
        return CacheItem(url: unit.url,
                         zones: zones,
                         totalLength: unit.totalLength,
                         cacheLength: unit.cacheLength,
                         validLength: unit.validLength)
    }

    func allCacheItems() -> [CacheItem] {
        lock.lock()
        defer { lock.unlock() }
        return store.allUnits.compactMap { cacheItem(for: $0.url) }
    }

    // MARK: - Deletion

    func deleteUnit(for url: URL) {
        guard !url.absoluteString.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        guard let unit = store.unit(withKey: URLKeyCoder.shared.key(for: url)),
              unit.workingCount <= 0 else { return }
        unit.deleteFiles()
        store.pop(unit)
        setNeedsArchive()
    }

    /// Deletes least recently used units until `length` bytes are freed.
    func deleteUnits(length: Int64) {
        guard length > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        var needArchive = false
        var currentLength: Int64 = 0
        let units = store.allUnits.sorted {
            if $0.lastItemCreateInterval != $1.lastItemCreateInterval {
                return $0.lastItemCreateInterval < $1.lastItemCreateInterval
            }
            return $0.createTimeInterval < $1.createTimeInterval
        }
        for unit in units {
            if unit.workingCount <= 0 {
                currentLength += unit.cacheLength
                unit.deleteFiles()
                store.pop(unit)
                needArchive = true
            }
            if currentLength >= length { break }
        }
        if needArchive {
            setNeedsArchive()
        }
    }

    func deleteAllUnits() {
        lock.lock()
        defer { lock.unlock() }
        var needArchive = false
        for unit in store.allUnits where unit.workingCount <= 0 {
            unit.deleteFiles()
            store.pop(unit)
            needArchive = true
        }
        if needArchive {
            setNeedsArchive()
        }
    }

    // MARK: - Archiving

    private func setNeedsArchive() {
        expectArchiveIndex += 1
        let index = expectArchiveIndex
        archiveQueue.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            defer { self.lock.unlock() }
            if self.expectArchiveIndex == index {
                self.archiveIfNeeded()
            }
        }
    }

    @objc private func handleLifecycleNotification() {
        lock.lock()
        defer { lock.unlock() }
        archiveIfNeeded()
    }

    private func archiveIfNeeded() {
        if actualArchiveIndex != expectArchiveIndex {
            actualArchiveIndex = expectArchiveIndex
            store.archive()
        }
    }
}

extension CacheUnitPool: CacheUnitDelegate {

    func unitDidChangeMetadata(_ unit: CacheUnit) {
        lock.lock()
        defer { lock.unlock() }
        setNeedsArchive()
    }
}
