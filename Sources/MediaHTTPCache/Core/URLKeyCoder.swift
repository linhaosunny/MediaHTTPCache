//
//  URLKeyCoder.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCURLTool: MD5 cache keys (CryptoKit) plus URL escaping.
//

import Foundation
import CryptoKit

/// Produces stable cache keys for URLs and percent encodes/decodes proxy path segments.
public final class URLKeyCoder {

    public static let shared = URLKeyCoder()

    /// Optional sanitizer applied before key generation, e.g. to strip
    /// authentication parameters so unstable URLs share one cache entry.
    /// High frequency call - keep it cheap.
    public var urlConverter: ((URL) -> URL)?

    private let lock = NSLock()
    private var cachedKeys: [String: String] = [:]

    private init() {}

    /// MD5 digest of the (converted) URL string.
    public func key(for url: URL) -> String {
        var url = url
        if let converter = urlConverter, !url.absoluteString.isEmpty {
            let converted = converter(url)
            if !converted.absoluteString.isEmpty {
                url = converted
            }
        }
        return md5(url.absoluteString)
    }

    private func md5(_ string: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cachedKeys[string], !cached.isEmpty {
            return cached
        }
        let digest = Insecure.MD5.hash(data: Data(string.utf8))
        let value = digest.map { String(format: "%02x", $0) }.joined()
        cachedKeys[string] = value
        return value
    }

    // MARK: - Escaping

    private static let urlAllowedCharacters = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")

    public func urlEncode(_ string: String) -> String {
        string.addingPercentEncoding(withAllowedCharacters: Self.urlAllowedCharacters) ?? string
    }

    public func urlDecode(_ string: String) -> String {
        string.removingPercentEncoding ?? string
    }
}
