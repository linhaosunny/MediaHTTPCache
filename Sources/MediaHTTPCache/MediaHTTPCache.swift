//
//  MediaHTTPCache.swift
//  MediaHTTPCache
//
//  Swift rewrite of the KTVHTTPCache facade: smart media cache framework on
//  top of a SwiftNIO local proxy server and an LRU cache storage kernel.
//

import Foundation

/// MediaHTTPCache is a smart media cache framework.
///
///     try MediaHTTPCache.proxyStart()
///     let url = MediaHTTPCache.proxyURL(for: originalURL)
///     player.replaceCurrentItem(with: AVPlayerItem(url: url))
public enum MediaHTTPCache {

    // MARK: - Proxy

    /// Starts the local proxy server asynchronously. Never blocks the calling
    /// thread (safe on the main thread during app launch); the NIO bind runs
    /// on an internal queue and the outcome is reported via `completion`.
    /// Returns `false` when the server is already running.
    @discardableResult
    public static func proxyStart(completion: ((Error?) -> Void)? = nil) -> Bool {
        ProxyServer.shared.start(completion: completion)
    }

    /// Stops the local proxy server.
    public static func proxyStop() {
        ProxyServer.shared.stop()
    }

    /// Sets the port the proxy server runs on (0 = any free port).
    /// Takes effect on the next start.
    public static func proxySetPort(_ port: UInt16) {
        ProxyServer.shared.setPort(port)
    }

    /// Whether the proxy service is running.
    public static var proxyIsRunning: Bool {
        ProxyServer.shared.isRunning
    }

    /// Converts a URL into a proxy URL. File URLs and non-running servers
    /// return the URL untouched.
    public static func proxyURL(for url: URL) -> URL {
        ProxyServer.shared.proxyURL(for: url)
    }

    /// Converts a URL into a proxy URL.
    /// - Parameter bindToLocalhost: pass `false` to expose the proxy on the
    ///   LAN, e.g. for AirPlay.
    public static func proxyURL(for url: URL, bindToLocalhost: Bool) -> URL {
        ProxyServer.shared.proxyURL(for: url, bindToLocalhost: bindToLocalhost)
    }

    // MARK: - Cache

    /// File URL when the content of the URL is fully cached, otherwise nil.
    public static func cacheCompleteFileURL(for url: URL) -> URL? {
        CacheStorage.completeFileURL(for: url)
    }

    /// Creates a data reader for the request.
    public static func cacheReader(for request: DataRequest) -> DataReader? {
        CacheStorage.reader(for: request)
    }

    /// Creates a data loader (preload) for the request.
    public static func cacheLoader(for request: DataRequest) -> DataLoader? {
        CacheStorage.loader(for: request)
    }

    /// Maximum cache length in bytes (default 500 MB). Least recently used
    /// units are evicted when the limit is exceeded.
    public static func cacheSetMaxCacheLength(_ maxCacheLength: Int64) {
        CacheStorage.maxCacheLength = maxCacheLength
    }

    /// Current maximum cache length in bytes.
    public static var cacheMaxCacheLength: Int64 {
        CacheStorage.maxCacheLength
    }

    /// Current cached length in bytes.
    public static var cacheTotalCacheLength: Int64 {
        CacheStorage.totalCacheLength
    }

    /// Snapshot of what is cached for the URL.
    public static func cacheItem(for url: URL) -> CacheItem? {
        CacheStorage.cacheItem(for: url)
    }

    /// Snapshots of all cached URLs.
    public static func cacheAllCacheItems() -> [CacheItem] {
        CacheStorage.allCacheItems()
    }

    /// Deletes the cache of the URL.
    public static func cacheDeleteCache(for url: URL) {
        CacheStorage.deleteCache(for: url)
    }

    /// Deletes all caches.
    public static func cacheDeleteAllCaches() {
        CacheStorage.deleteAllCaches()
    }

    // MARK: - Encode

    /// Sets the URL converter, applied before cache keys are derived. Use it
    /// to strip authentication parameters so unstable URLs share one entry.
    /// High frequency call - keep it cheap.
    public static func encodeSetURLConverter(_ converter: ((URL) -> URL)?) {
        URLKeyCoder.shared.urlConverter = converter
    }

    // MARK: - Download

    /// HTTP timeout interval of origin requests (default 30s).
    public static func downloadSetTimeoutInterval(_ interval: TimeInterval) {
        Downloader.shared.timeoutInterval = interval
    }

    /// Current HTTP timeout interval.
    public static var downloadTimeoutInterval: TimeInterval {
        Downloader.shared.timeoutInterval
    }

    /// Extra header keys allowed to pass from player requests to origin
    /// servers. Default pass-through keys: User-Agent, Connection, Accept,
    /// Accept-Encoding, Accept-Language, Range.
    public static func downloadSetWhitelistHeaderKeys(_ keys: [String]) {
        Downloader.shared.whitelistHeaderKeys = keys
    }

    /// Current extra whitelist header keys.
    public static var downloadWhitelistHeaderKeys: [String] {
        Downloader.shared.whitelistHeaderKeys
    }

    /// Additional headers added to every origin request.
    public static func downloadSetAdditionalHeaders(_ headers: [String: String]) {
        Downloader.shared.additionalHeaders = headers
    }

    /// Current additional headers.
    public static var downloadAdditionalHeaders: [String: String] {
        Downloader.shared.additionalHeaders
    }

    /// Acceptable Content-Type prefixes/values (defaults cover media and
    /// playlist types, see `README.md`).
    public static func downloadSetAcceptableContentTypes(_ contentTypes: [String]) {
        Downloader.shared.acceptableContentTypes = contentTypes
    }

    /// Current acceptable content types.
    public static var downloadAcceptableContentTypes: [String] {
        Downloader.shared.acceptableContentTypes
    }

    /// Sets the handler invoked when a response Content-Type is not
    /// acceptable. Return `true` to accept it anyway.
    public static func downloadSetUnacceptableContentTypeHandler(_ handler: ((URL, String) -> Bool)?) {
        Downloader.shared.unacceptableContentTypeHandler = handler
    }

    // MARK: - Log

    /// Adds an external log line.
    public static func logAdd(_ message: String) {
        Log.shared.addLog(message)
    }

    /// Enables console logs (default off).
    public static func logSetConsoleEnabled(_ enabled: Bool) {
        Log.shared.consoleEnabled = enabled
    }

    /// Whether console logs are enabled.
    public static var logConsoleEnabled: Bool {
        Log.shared.consoleEnabled
    }

    /// Enables the on-disk record log (default off).
    public static func logSetRecordEnabled(_ enabled: Bool) {
        Log.shared.recordEnabled = enabled
    }

    /// Whether the record log is enabled.
    public static var logRecordEnabled: Bool {
        Log.shared.recordEnabled
    }

    /// URL of the record log file.
    public static var logRecordLogFileURL: URL {
        Log.shared.recordLogFileURL
    }

    /// Deletes the record log file.
    public static func logDeleteRecordLogFile() {
        Log.shared.deleteRecordLogFile()
    }

    /// All recorded errors keyed by URL.
    public static func logErrors() -> [URL: NSError] {
        Log.shared.errors
    }

    /// The latest error recorded for the URL.
    public static func logError(for url: URL) -> NSError? {
        Log.shared.error(for: url)
    }

    /// Removes the recorded error of the URL.
    public static func logCleanError(for url: URL) {
        Log.shared.cleanError(for: url)
    }
}
