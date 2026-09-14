//
//  CacheError.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCError.
//

import Foundation

/// Errors produced by MediaHTTPCache, code compatible with the Objective-C version.
public enum CacheError: Int {

    case exception             = -192700
    case notEnoughDiskSpace    = -192701
    case responseClass         = -192702
    case responseStatusCode    = -192703
    case responseContentType   = -192704
    case responseContentLength = -192705
}

extension CacheError {

    /// Keys used inside the `userInfo` dictionary of the exported `NSError`.
    public static let userInfoKeyURL = "MediaHTTPCacheErrorUserInfoKeyURL"
    public static let userInfoKeyRequest = "MediaHTTPCacheErrorUserInfoKeyRequest"
    public static let userInfoKeyResponse = "MediaHTTPCacheErrorUserInfoKeyResponse"

    static let domain = "MediaHTTPCache error"

    var nsError: NSError {
        let userInfo: [String: Any]
        switch self {
        case .exception:
            userInfo = [:]
        case .notEnoughDiskSpace:
            userInfo = [:]
        default:
            userInfo = [:]
        }
        return NSError(domain: Self.domain, code: rawValue, userInfo: userInfo.isEmpty ? nil : userInfo)
    }
}

extension CacheError {

    /// An unexpected runtime failure (file handle exceptions and the like).
    public static func exceptionError(_ reason: String) -> NSError {
        NSError(domain: domain, code: CacheError.exception.rawValue, userInfo: [NSLocalizedDescriptionKey: reason])
    }

    /// The cache limit cannot fit the incoming content.
    public static func notEnoughDiskSpace(totalContentLength: Int64,
                                          requestContentLength: Int64,
                                          totalCacheLength: Int64,
                                          maxCacheLength: Int64) -> NSError {
        NSError(domain: domain,
                code: CacheError.notEnoughDiskSpace.rawValue,
                userInfo: ["totalContentLength": totalContentLength,
                           "requestContentLength": requestContentLength,
                           "totalCacheLength": totalCacheLength,
                           "maxCacheLength": maxCacheLength])
    }

    /// The response is not a HTTP response.
    public static func responseClassError(url: URL?, request: URLRequest?, response: URLResponse?) -> NSError {
        responseError(.responseClass, url: url, request: request, response: response)
    }

    /// The response status code is 4xx/5xx.
    public static func responseStatusCodeError(url: URL?, request: URLRequest?, response: URLResponse?) -> NSError {
        responseError(.responseStatusCode, url: url, request: request, response: response)
    }

    /// The response Content-Type is not acceptable.
    public static func responseContentTypeError(url: URL?, request: URLRequest?, response: URLResponse?) -> NSError {
        responseError(.responseContentType, url: url, request: request, response: response)
    }

    /// The response Content-Length disagrees with the requested range.
    public static func responseContentLengthError(url: URL?, request: URLRequest?, response: URLResponse?) -> NSError {
        responseError(.responseContentLength, url: url, request: request, response: response)
    }

    private static func responseError(_ code: CacheError,
                                      url: URL?,
                                      request: URLRequest?,
                                      response: URLResponse?) -> NSError {
        var userInfo: [String: Any] = [:]
        if let url { userInfo[userInfoKeyURL] = url }
        if let request { userInfo[userInfoKeyRequest] = request }
        if let response { userInfo[userInfoKeyResponse] = response }
        return NSError(domain: domain, code: code.rawValue, userInfo: userInfo)
    }
}
