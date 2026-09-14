//
//  PathStore.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCPathTool.
//

import Foundation

/// File system layout of the cache, rooted at `Documents/MediaHTTPCache`.
///
///     MediaHTTPCache/
///       ├── MediaHTTPCache.json    metadata of every unit
///       ├── MediaHTTPCache.log     record log
///       └── <md5-of-URL>/          one directory per cached URL
///           ├── <md5>_<offset>_<n> cached segments
///           └── <md5>.<ext>        merged complete file
public enum PathStore {

    /// Creates the root directory on first access.
    public static var rootDirectoryPath: String {
        let path = "MediaHTTPCache"
        createDirectory(atPath: path)
        return absolutePath(path)
    }

    public static var logFilePath: String {
        absolutePath(rootDirectoryPath + "/MediaHTTPCache.log")
    }

    public static var archiveFilePath: String {
        absolutePath(rootDirectoryPath + "/MediaHTTPCache.json")
    }

    static var basePath: String {
        NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true).last ?? NSTemporaryDirectory()
    }

    /// Content directory for the URL, created on access.
    static func contentDirectoryPath(for url: URL) -> String {
        let name = URLKeyCoder.shared.key(for: url)
        let path = rootDirectoryPath + "/" + name
        createDirectory(atPath: path)
        return absolutePath(path)
    }

    /// Path of the merged complete file for the URL.
    static func completeFilePath(for url: URL) -> String {
        let key = URLKeyCoder.shared.key(for: url)
        var fileName = key
        if !url.pathExtension.isEmpty {
            fileName += "." + url.pathExtension
        }
        return absolutePath(contentDirectoryPath(for: url) + "/" + fileName)
    }

    /// Reserves a not yet existing segment file path for the URL at `offset`.
    static func segmentFilePath(for url: URL, offset: Int64) -> String {
        let baseName = URLKeyCoder.shared.key(for: url)
        let directoryPath = contentDirectoryPath(for: url)
        var number = 0
        while true {
            let fileName = "\(baseName)_\(offset)_\(number)"
            let path = directoryPath + "/" + fileName
            if !FileManager.default.fileExists(atPath: path) {
                FileManager.default.createFile(atPath: path, contents: nil)
                return absolutePath(path)
            }
            number += 1
        }
    }

    // MARK: - Relative / Absolute

    static func isRelativePath(_ path: String) -> Bool {
        !path.hasPrefix(basePath)
    }

    static func isAbsolutePath(_ path: String) -> Bool {
        path.hasPrefix(basePath)
    }

    /// Paths are normalized so `absolutePath(relativePath(p)) == p` for every
    /// stored path - segment and merged-file paths must compare equal.
    static func relativePath(_ path: String) -> String {
        guard isAbsolutePath(path) else { return path }
        var remainder = String(path.dropFirst(basePath.count))
        while remainder.hasPrefix("/") { remainder.removeFirst() }
        return remainder
    }

    static func absolutePath(_ path: String) -> String {
        guard isRelativePath(path) else { return path }
        let base = basePath.hasSuffix("/") ? String(basePath.dropLast()) : basePath
        var remainder = path
        while remainder.hasPrefix("/") { remainder.removeFirst() }
        return base + "/" + remainder
    }

    // MARK: - File Operations

    static func createFile(atPath path: String) {
        guard !path.isEmpty else { return }
        let path = absolutePath(path)
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
        if !exists || isDirectory.boolValue {
            FileManager.default.createFile(atPath: path, contents: nil)
        }
    }

    static func createDirectory(atPath path: String) {
        guard !path.isEmpty else { return }
        let path = absolutePath(path)
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
        if !exists || !isDirectory.boolValue {
            try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        }
    }

    @discardableResult
    static func deleteFile(atPath path: String) -> Error? {
        guard !path.isEmpty else { return nil }
        let path = absolutePath(path)
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
        if exists && !isDirectory.boolValue {
            do {
                try FileManager.default.removeItem(atPath: path)
                return nil
            } catch {
                return error
            }
        }
        return nil
    }

    @discardableResult
    static func deleteDirectory(atPath path: String) -> Error? {
        guard !path.isEmpty else { return nil }
        let path = absolutePath(path)
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
        if exists && isDirectory.boolValue {
            do {
                try FileManager.default.removeItem(atPath: path)
                return nil
            } catch {
                return error
            }
        }
        return nil
    }

    static func size(atPath path: String) -> Int64 {
        guard !path.isEmpty else { return 0 }
        let path = absolutePath(path)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attributes[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }
}
