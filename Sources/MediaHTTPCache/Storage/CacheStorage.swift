//
//  CacheStorage.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCDataStorage: static facade over the cache unit pool.
//

import Foundation

/// Static entry into the cache kernel.
public enum CacheStorage {

    /// Maximum cache length in bytes, default 500 MB. When exceeded, the
    /// least recently used units are deleted first.
    public static var maxCacheLength: Int64 {
        get { CacheUnitPool.shared.maxCacheLength }
        set { CacheUnitPool.shared.maxCacheLength = newValue }
    }

    /// Current cached length in bytes.
    public static var totalCacheLength: Int64 {
        CacheUnitPool.shared.totalCacheLength
    }

    /// File URL when the whole content of the URL is cached, otherwise nil.
    public static func completeFileURL(for url: URL) -> URL? {
        guard let unit = CacheUnitPool.shared.unit(for: url) else { return nil }
        let completeURL = unit.completeURL
        unit.workingRelease()
        return completeURL
    }

    /// Creates a reader for the request, nil when the request is invalid.
    public static func reader(for request: DataRequest) -> DataReader? {
        guard !request.url.absoluteString.isEmpty else {
            Log.shared.log(.storage, "Invalid reader request : \(request.url)")
            return nil
        }
        return DataReader(request: request)
    }

    /// Creates a loader for the request, nil when the request is invalid.
    public static func loader(for request: DataRequest) -> DataLoader? {
        guard !request.url.absoluteString.isEmpty else {
            Log.shared.log(.storage, "Invalid loader request : \(request.url)")
            return nil
        }
        return DataLoader(request: request)
    }

    /// Snapshot of what is cached for the URL.
    public static func cacheItem(for url: URL) -> CacheItem? {
        CacheUnitPool.shared.cacheItem(for: url)
    }

    /// Snapshots of every cached URL.
    public static func allCacheItems() -> [CacheItem] {
        CacheUnitPool.shared.allCacheItems()
    }

    /// Deletes the cache of the URL (ignored while being read/written).
    public static func deleteCache(for url: URL) {
        CacheUnitPool.shared.deleteUnit(for: url)
    }

    /// Deletes every idle cache.
    public static func deleteAllCaches() {
        CacheUnitPool.shared.deleteAllUnits()
    }
}
