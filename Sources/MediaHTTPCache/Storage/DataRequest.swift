//
//  DataRequest.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCDataRequest as an immutable value type.
//

import Foundation

/// An immutable data request: a URL plus header fields, with the `Range`
/// header as the single source of truth for the wanted byte range.
public struct DataRequest: Sendable {

    public let url: URL
    public let headers: [String: String]

    /// Range parsed from the `Range` header (`.full` when absent).
    public var range: ByteRange { ByteRange.parse(requestHeaderValue: headerValue(named: "Range")) }

    public init(url: URL, headers: [String: String] = [:]) {
        self.url = url
        // Always carry an explicit Range so downstream logic sees a full request.
        self.headers = ByteRange.full.filledIntoRequestHeadersIfNeeded(headers)
        Log.shared.log(.dataRequest, "Create request\nURL : \(url)\nheaders : \(self.headers)")
    }

    /// Returns a derived request whose Range header is replaced.
    public func withRange(_ range: ByteRange) -> DataRequest {
        DataRequest(url: url, headers: range.filledIntoRequestHeaders(headers))
    }

    /// Returns a derived request whose open end is clipped to the total length.
    public func withTotalLength(_ totalLength: Int64) -> DataRequest {
        withRange(range.ensuringLength(totalLength))
    }

    func headerValue(named name: String) -> String? {
        for (key, value) in headers where key.caseInsensitiveCompare(name) == .orderedSame {
            return value
        }
        return nil
    }
}
