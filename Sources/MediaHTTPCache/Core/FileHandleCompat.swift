//
//  FileHandleCompat.swift
//  MediaHTTPCache
//
//  Thin wrappers around FileHandle APIs that only exist from
//  macOS 10.15.4 / iOS 13.4, keeping the package floor at 10.15 / 13.0.
//

import Foundation

extension FileHandle {

    /// `read(upToCount:)` with a fallback for older runtimes.
    func readUpTo(_ count: Int) throws -> Data {
        if #available(macOS 10.15.4, iOS 13.4, tvOS 13.4, *) {
            return try read(upToCount: count) ?? Data()
        } else {
            return readData(ofLength: count)
        }
    }

    /// `write(contentsOf:)` with a fallback for older runtimes.
    func writeData(_ data: Data) throws {
        if #available(macOS 10.15.4, iOS 13.4, tvOS 13.4, *) {
            try write(contentsOf: data)
        } else {
            write(data)
        }
    }

    /// `synchronize()` + `close()` with fallbacks for older runtimes.
    func synchronizeAndClose() {
        if #available(macOS 10.15.4, iOS 13.4, tvOS 13.4, *) {
            try? synchronize()
            try? close()
        } else {
            synchronizeFile()
            closeFile()
        }
    }

    /// Moves to the end of the file for appending.
    func seekToEndCompat() {
        if #available(macOS 10.15.4, iOS 13.4, tvOS 13.4, *) {
            _ = try? seekToEnd()
        } else {
            seekToEndOfFile()
        }
    }
}
