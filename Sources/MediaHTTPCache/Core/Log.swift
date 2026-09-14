//
//  Log.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCLog (macros replaced by a category based logger).
//

import Foundation

/// Central logger: console output, on-disk record file and per-URL error tracking.
/// All state is guarded by an internal lock, safe to call from any thread.
public final class Log {

    /// Sub systems that emit log lines, mirrors the OC macro categories.
    public enum Category: String, CaseIterable, Sendable {
        case common            = "Common"
        case server            = "Server"
        case connection        = "Connection"
        case streamResponse    = "StreamResponse"
        case hlsResponse       = "HLSResponse"
        case storage           = "Storage"
        case dataRequest       = "DataRequest"
        case dataResponse      = "DataResponse"
        case dataReader        = "DataReader"
        case dataLoader        = "DataLoader"
        case unit              = "Unit"
        case unitItem          = "UnitItem"
        case unitPool          = "UnitPool"
        case unitStore         = "UnitStore"
        case sourceManager     = "SourceManager"
        case fileSource        = "FileSource"
        case networkSource     = "NetworkSource"
        case download          = "Download"
        case alloc             = "Alloc"
        case dealloc           = "Dealloc"
    }

    // MARK: - Shared

    public static let shared = Log()

    private let lock = NSLock()
    private let recordQueue = DispatchQueue(label: "MediaHTTPCache.log.record")

    private var consoleEnabledValue = false
    private var recordEnabledValue = false
    private var errorTable: [String: NSError] = [:]

    private init() {}

    // MARK: - Switches

    /// Print log lines with `print`. Default `false`.
    public var consoleEnabled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return consoleEnabledValue }
        set { lock.lock(); defer { lock.unlock() }; consoleEnabledValue = newValue }
    }

    /// Append log lines to the record file. Default `false`.
    public var recordEnabled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return recordEnabledValue }
        set { lock.lock(); defer { lock.unlock() }; recordEnabledValue = newValue }
    }

    // MARK: - Emit

    /// Logs a message for the given category.
    public func log(_ category: Category, _ message: @autoclosure () -> String) {
        let wantsConsole: Bool
        let wantsRecord: Bool
        lock.lock()
        wantsConsole = consoleEnabledValue
        wantsRecord = recordEnabledValue
        lock.unlock()
        guard wantsConsole || wantsRecord else { return }
        let line = "MediaHTTPCache.\(category.rawValue.padding(toLength: 16, withPad: " ", startingAt: 0)): \(message())"
        if wantsConsole {
            print(line)
        }
        if wantsRecord {
            recordQueue.async { [fileURL = URL(fileURLWithPath: PathStore.logFilePath)] in
                let stamp = Log.timestampFormatter.string(from: Date())
                let text = "\(stamp)  \(line)\n"
                let data = Data(text.utf8)
                if let handle = FileHandle(forWritingAtPath: fileURL.path) {
                    defer { handle.synchronizeAndClose() }
                    handle.seekToEndCompat()
                    try? handle.writeData(data)
                } else {
                    try? data.write(to: fileURL)
                }
            }
        }
    }

    /// Adds an external log line under the common category.
    public func addLog(_ message: String) {
        guard !message.isEmpty else { return }
        log(.common, message)
    }

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    // MARK: - Record File

    public var recordLogFileURL: URL { URL(fileURLWithPath: PathStore.logFilePath) }

    public func deleteRecordLogFile() {
        try? FileManager.default.removeItem(at: recordLogFileURL)
    }

    // MARK: - Errors

    /// Records the latest error for the URL.
    public func addError(_ error: NSError, for url: URL) {
        lock.lock()
        defer { lock.unlock() }
        errorTable[url.absoluteString] = error
    }

    /// All recorded errors keyed by URL.
    public var errors: [URL: NSError] {
        lock.lock()
        defer { lock.unlock() }
        var result: [URL: NSError] = [:]
        for (key, value) in errorTable {
            if let url = URL(string: key) { result[url] = value }
        }
        return result
    }

    public func error(for url: URL) -> NSError? {
        lock.lock()
        defer { lock.unlock() }
        return errorTable[url.absoluteString]
    }

    public func cleanError(for url: URL) {
        lock.lock()
        defer { lock.unlock() }
        errorTable.removeValue(forKey: url.absoluteString)
    }
}
