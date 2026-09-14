//
//  Downloader.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCDownload: shared URLSession pipeline with response
//  validation (class / status / content type / length) and disk quota checks.
//

import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Shared URLSession based downloader used by `NetworkSource` and the HLS proxy.
final class Downloader: NSObject {

    static let shared = Downloader()

    /// Header keys forwarded from proxy requests to origin servers by default.
    static let defaultAvailableHeaderKeys = ["User-Agent",
                                             "Connection",
                                             "Accept",
                                             "Accept-Encoding",
                                             "Accept-Language",
                                             "Range"]

    static let defaultAcceptableContentTypes = ["text/",
                                                "video/",
                                                "audio/",
                                                "vnd.apple.mpegURL",
                                                "application/x-mpegURL",
                                                "application/mp4",
                                                "application/octet-stream",
                                                "binary/octet-stream"]

    // MARK: - Configuration

    /// HTTP timeout interval, applied per request. Default 30s.
    var timeoutInterval: TimeInterval = 30.0

    /// Extra header keys allowed to pass through to origin servers.
    var whitelistHeaderKeys: [String] = []

    /// Extra headers added to every origin request.
    var additionalHeaders: [String: String] = [:]

    /// Acceptable `Content-Type` prefixes/values.
    var acceptableContentTypes: [String] = Downloader.defaultAcceptableContentTypes

    /// Called when the response Content-Type is not acceptable.
    /// Return `true` to accept it anyway, `false` (default) to reject the task.
    var unacceptableContentTypeHandler: ((URL, String) -> Bool)?

    // MARK: - State

    private let lock = NSLock()
    private var session: URLSession!
    private var requestByTask: [ObjectIdentifier: DataRequest] = [:]
    private var onResponseByTask: [ObjectIdentifier: (DataResponse) -> Void] = [:]
    private var onDataByTask: [ObjectIdentifier: (Data) -> Void] = [:]
    private var onCompleteByTask: [ObjectIdentifier: (NSError?) -> Void] = [:]
    private var errorByTask: [ObjectIdentifier: NSError] = [:]
    #if canImport(UIKit)
    private var backgroundTaskIdentifier = UIBackgroundTaskIdentifier.invalid
    #endif

    override private init() {
        super.init()
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30.0
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let delegateQueue = OperationQueue()
        delegateQueue.qualityOfService = .userInteractive
        self.session = URLSession(configuration: configuration, delegate: self, delegateQueue: delegateQueue)
        #if canImport(UIKit)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(applicationDidEnterBackground),
                           name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(applicationWillEnterForeground),
                           name: UIApplication.willEnterForegroundNotification, object: nil)
        #endif
    }

    deinit {
        #if canImport(UIKit)
        NotificationCenter.default.removeObserver(self)
        #endif
    }

    // MARK: - Request Building

    /// Builds the origin `URLRequest` from a data request, filtering headers.
    func urlRequest(with request: DataRequest) -> URLRequest {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.timeoutInterval = timeoutInterval
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        let availableKeys = Set(Self.defaultAvailableHeaderKeys).union(whitelistHeaderKeys)
        for (key, value) in request.headers where availableKeys.contains(key) {
            urlRequest.setValue(value, forHTTPHeaderField: key)
        }
        for (key, value) in additionalHeaders {
            urlRequest.setValue(value, forHTTPHeaderField: key)
        }
        return urlRequest
    }

    // MARK: - Download

    /// Starts a data task and routes events to the given closures
    /// (invoked on the session delegate queue).
    @discardableResult
    func download(request: DataRequest,
                  onResponse: @escaping (DataResponse) -> Void,
                  onData: @escaping (Data) -> Void,
                  onComplete: @escaping (NSError?) -> Void) -> URLSessionDataTask {
        let task = session.dataTask(with: urlRequest(with: request))
        lock.lock()
        defer { lock.unlock() }
        let id = ObjectIdentifier(task)
        requestByTask[id] = request
        onResponseByTask[id] = onResponse
        onDataByTask[id] = onData
        onCompleteByTask[id] = onComplete
        task.priority = 1.0
        task.resume()
        Log.shared.log(.download, "Start task : \(request.url)")
        beginBackgroundTaskIfNeeded()
        return task
    }

    private func cleanup(task: URLSessionTask) {
        let id = ObjectIdentifier(task)
        _ = requestByTask.removeValue(forKey: id)
        _ = onResponseByTask.removeValue(forKey: id)
        _ = onDataByTask.removeValue(forKey: id)
        _ = onCompleteByTask.removeValue(forKey: id)
        _ = errorByTask.removeValue(forKey: id)
        if onCompleteByTask.isEmpty {
            endBackgroundTaskIfNeeded(force: false)
        }
    }
}

// MARK: - URLSessionDataDelegate

extension Downloader: URLSessionDataDelegate {

    func urlSession(_ session: URLSession,
                    dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        let id = ObjectIdentifier(dataTask)
        let originURL = dataTask.currentRequest?.url

        var validationError: NSError?
        var dataResponse: DataResponse?

        if let http = response as? HTTPURLResponse {
            if http.statusCode > 400 {
                validationError = CacheError.responseStatusCodeError(url: originURL,
                                                                     request: dataTask.currentRequest,
                                                                     response: response)
            } else if let dataRequest = requestByTask[id] {
                let headers = HTTPHeaderNormalizer.normalize(http.allHeaderFields)
                dataResponse = DataResponse(url: dataRequest.url, headers: headers)
            } else {
                validationError = CacheError.responseClassError(url: originURL,
                                                                request: dataTask.currentRequest,
                                                                response: response)
            }
        } else {
            validationError = CacheError.responseClassError(url: originURL,
                                                            request: dataTask.currentRequest,
                                                            response: response)
        }

        // Content-Type validation.
        if validationError == nil, let checked = dataResponse {
            if let contentType = checked.contentType, !contentType.isEmpty {
                let lowered = contentType.lowercased()
                let acceptable = acceptableContentTypes.contains { lowered.contains($0.lowercased()) }
                if !acceptable {
                    var allowed = false
                    if let handler = unacceptableContentTypeHandler {
                        allowed = handler(checked.url, contentType)
                    }
                    if !allowed {
                        validationError = CacheError.responseContentTypeError(url: originURL,
                                                                              request: dataTask.currentRequest,
                                                                              response: response)
                    }
                }
            }
        }

        // Content-Length / range validation.
        if validationError == nil, let checked = dataResponse {
            let range = ByteRange.parse(requestHeaderValue: dataTask.currentRequest?.value(forHTTPHeaderField: "Range"))
            if checked.contentLength <= 0 ||
                (!range.isFull && range.end < checked.totalLength && checked.contentLength != range.length) {
                validationError = CacheError.responseContentLengthError(url: originURL,
                                                                        request: dataTask.currentRequest,
                                                                        response: response)
            }
        }

        // Disk quota validation and eviction.
        if validationError == nil, let checked = dataResponse {
            func deletionLength(_ desireLength: Int64) -> Int64 {
                desireLength + CacheUnitPool.shared.totalCacheLength - CacheStorage.maxCacheLength
            }
            var length = deletionLength(checked.contentLength)
            if length > 0 {
                CacheUnitPool.shared.deleteUnits(length: length)
                length = deletionLength(checked.contentLength)
                if length > 0 {
                    validationError = CacheError.notEnoughDiskSpace(totalContentLength: checked.totalLength,
                                                                   requestContentLength: checked.contentLength,
                                                                   totalCacheLength: CacheUnitPool.shared.totalCacheLength,
                                                                   maxCacheLength: CacheStorage.maxCacheLength)
                }
            }
        }

        if let validationError {
            Log.shared.log(.download, "Invalid response : \(validationError.localizedDescription)")
            errorByTask[id] = validationError
            completionHandler(.cancel)
        } else {
            let checked = dataResponse!
            Log.shared.log(.download, "Receive response : \(checked.url)")
            onResponseByTask[id]?(checked)
            completionHandler(.allow)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        defer { lock.unlock() }
        let id = ObjectIdentifier(task)
        let completionError = errorByTask[id] ?? error.map { $0 as NSError }
        onCompleteByTask[id]?(completionError)
        cleanup(task: task)
        Log.shared.log(.download,
                       "Complete : \(task.currentRequest?.url?.absoluteString ?? "-"), error : \(String(describing: completionError))")
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        defer { lock.unlock() }
        onDataByTask[ObjectIdentifier(dataTask)]?(data)
    }
}

// MARK: - Background Task

extension Downloader {

    @objc private func applicationDidEnterBackground() {
        beginBackgroundTaskIfNeeded()
    }

    @objc private func applicationWillEnterForeground() {
        endBackgroundTaskIfNeeded(force: true)
    }

    private func beginBackgroundTaskIfNeeded() {
        #if canImport(UIKit)
        guard backgroundTaskIdentifier == .invalid, !onCompleteByTask.isEmpty else { return }
        backgroundTaskIdentifier = UIApplication.shared.beginBackgroundTask {
            self.endBackgroundTaskIfNeeded(force: true)
        }
        #endif
    }

    private func endBackgroundTaskIfNeeded(force: Bool) {
        #if canImport(UIKit)
        guard force || onCompleteByTask.isEmpty else { return }
        guard backgroundTaskIdentifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskIdentifier)
        backgroundTaskIdentifier = .invalid
        #endif
    }
}

/// Bridges `allHeaderFields` (AnyHashable keyed) into a plain string dictionary.
enum HTTPHeaderNormalizer {

    static func normalize(_ fields: [AnyHashable: Any]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in fields {
            if let key = key as? String, let value = value as? String {
                result[key] = value
            } else {
                result[String(describing: key)] = String(describing: value)
            }
        }
        return result
    }
}
