//
//  CacheItem.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCDataCacheItem(+Zone) as value types.
//

import Foundation

/// One cached byte interval `[offset, offset + length)` of a `CacheItem`.
public struct CacheZone: Equatable, Sendable {

    public let offset: Int64
    public let length: Int64

    init(offset: Int64, length: Int64) {
        self.offset = offset
        self.length = length
    }
}

/// Read-only snapshot of everything cached for one URL.
public struct CacheItem: Sendable {

    public let url: URL
    public let zones: [CacheZone]

    public let totalLength: Int64
    public let cacheLength: Int64
    public let validLength: Int64

    init(url: URL, zones: [CacheZone], totalLength: Int64, cacheLength: Int64, validLength: Int64) {
        self.url = url
        self.zones = zones
        self.totalLength = totalLength
        self.cacheLength = cacheLength
        self.validLength = validLength
    }
}
