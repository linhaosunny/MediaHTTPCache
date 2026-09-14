//
//  DataResponse.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCDataResponse as an immutable value type.
//

import Foundation

/// An immutable data response parsed from header fields.
public struct DataResponse: Sendable {

    public let url: URL
    public let headers: [String: String]

    public let contentType: String?
    public let contentRangeString: String?
    /// Length announced by `Content-Length`.
    public let contentLength: Int64
    /// Range announced by `Content-Range`.
    public let contentRange: ByteRange
    /// Total body length announced by `Content-Range`.
    public let totalLength: Int64

    init(url: URL, headers: [String: String]) {
        self.url = url
        self.headers = headers
        self.contentType = headers.first { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame }?.value
        self.contentRangeString = headers.first { $0.key.caseInsensitiveCompare("Content-Range") == .orderedSame }?.value
        let lengthString = headers.first { $0.key.caseInsensitiveCompare("Content-Length") == .orderedSame }?.value
        self.contentLength = lengthString.flatMap(Int64.init) ?? 0
        let parsed = ByteRange.parse(responseHeaderValue: contentRangeString)
        self.contentRange = parsed.range
        self.totalLength = parsed.totalLength
        Log.shared.log(.dataResponse,
                       "Create response\nURL : \(url)\ncontentType : \(contentType ?? "-")\ntotalLength : \(totalLength)\ncontentLength : \(contentLength)")
    }
}
