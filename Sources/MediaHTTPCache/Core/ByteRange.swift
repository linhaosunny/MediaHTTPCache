//
//  ByteRange.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCRange.
//

import Foundation

/// A byte range within a HTTP body, mirroring the semantics of a `Range` header.
///
/// `ByteRange.notFound` in `end` means "open ended" (`500-`),
/// a fully `notFound` range means "invalid" (could not be parsed).
public struct ByteRange: Equatable, Sendable {

    /// Sentinel that marks a missing bound, equals `Int64.max`.
    public static let notFound: Int64 = .max

    public var start: Int64
    public var end: Int64

    // MARK: - Well Known Ranges

    /// `0-0`, a single byte.
    public static let zero = ByteRange(start: 0, end: 0)

    /// `0-`, the whole content.
    public static let full = ByteRange(start: 0, end: ByteRange.notFound)

    /// Unparsable range.
    public static let invalid = ByteRange(start: ByteRange.notFound, end: ByteRange.notFound)

    public init(start: Int64, end: Int64) {
        self.start = start
        self.end = end
    }

    // MARK: - Inspection

    /// `end - start + 1`, or `notFound` when either bound is missing.
    public var length: Int64 {
        if start == Self.notFound || end == Self.notFound { return Self.notFound }
        return end - start + 1
    }

    public var isFull: Bool { self == .full }

    public var isValid: Bool { !isInvalid }

    public var isInvalid: Bool { self == .invalid }

    // MARK: - Transform

    /// Clips `end` to `ensureLength - 1` when the total length is finally known.
    public func ensuringLength(_ ensureLength: Int64) -> ByteRange {
        if ensureLength > 0 && (end == Self.notFound || end >= ensureLength) {
            return ByteRange(start: start, end: ensureLength - 1)
        }
        return self
    }

    // MARK: - Header Values

    /// The `Range` request header value, e.g. `bytes=0-1023`.
    public var requestHeaderValue: String {
        var value = "bytes="
        if start != Self.notFound { value += String(start) }
        value += "-"
        if end != Self.notFound { value += String(end) }
        return value
    }

    /// The `Content-Range` response header value, e.g. `bytes 0-1023/2048`.
    public func responseHeaderValue(totalLength: Int64) -> String {
        "bytes \(start)-\(end)/\(totalLength)"
    }

    /// Returns `headers` plus a `Range` field for this range.
    public func filledIntoRequestHeaders(_ headers: [String: String]) -> [String: String] {
        var headers = headers
        headers["Range"] = requestHeaderValue
        return headers
    }

    /// Returns `headers` plus a `Range` field only when none is present.
    public func filledIntoRequestHeadersIfNeeded(_ headers: [String: String]) -> [String: String] {
        if headers.keys.contains(where: { $0.caseInsensitiveCompare("Range") == .orderedSame }) {
            return headers
        }
        return filledIntoRequestHeaders(headers)
    }

    /// Returns `headers` plus `Content-Length` / `Content-Range` fields describing this range.
    public func filledIntoResponseHeaders(_ headers: [String: String], totalLength: Int64) -> [String: String] {
        var headers = headers
        headers["Content-Length"] = String(length)
        headers["Content-Range"] = responseHeaderValue(totalLength: totalLength)
        return headers
    }
}

extension ByteRange: CustomStringConvertible {

    public var description: String { "Range : {\(start), \(end)}" }
}

extension ByteRange {

    /// Parses the payload of a `Range` header such as `500-999`, `9500-` or `-500`.
    /// A comma separated list only uses its first element.
    public static func parse(separateValue value: String) -> ByteRange {
        var range = ByteRange.invalid
        guard !value.isEmpty else { return range }
        let components = value.split(separator: ",", omittingEmptySubsequences: false)
        guard components.count == 1 else { return range }
        let parts = components[0].split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return range }
        let startString = parts[0]
        let endString = parts[1]
        let startValue = Int64(startString)
        let endValue = Int64(endString)
        if !startString.isEmpty, let start = startValue, start >= 0,
           !endString.isEmpty, let end = endValue, end >= start {
            // The second 500 bytes: "500-999".
            range.start = start
            range.end = end
        } else if !startString.isEmpty, let start = startValue, start >= 0 {
            // The bytes after 9500 bytes: "9500-".
            range.start = start
            range.end = ByteRange.notFound
        } else if !endString.isEmpty, let end = endValue, end > 0 {
            // The final 500 bytes: "-500".
            range.start = ByteRange.notFound
            range.end = end
        }
        return range
    }

    /// Parses a `Range` request header value, e.g. `bytes=0-1023`.
    public static func parse(requestHeaderValue value: String?) -> ByteRange {
        guard let value, value.lowercased().hasPrefix("bytes=") else { return .invalid }
        return parse(separateValue: String(value.dropFirst(6)))
    }

    /// Parses a `Content-Range` response header value, e.g. `bytes 0-1023/2048`,
    /// also returning the total content length carried in the suffix.
    public static func parse(responseHeaderValue value: String?) -> (range: ByteRange, totalLength: Int64) {
        guard let value, value.lowercased().hasPrefix("bytes ") else { return (.invalid, 0) }
        let payload = value.dropFirst(6)
        guard let slash = payload.firstIndex(of: "/") else { return (.invalid, 0) }
        let rangePart = String(payload[..<slash])
        let totalPart = String(payload[payload.index(after: slash)...])
        let totalLength = Int64(totalPart) ?? 0
        return (parse(separateValue: rangePart), totalLength)
    }
}
