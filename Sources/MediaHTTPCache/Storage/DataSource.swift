//
//  DataSource.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCDataSource: a byte provider over a given range.
//

import Foundation

/// Events emitted by a data source, delivered on the coordinator's queue.
enum DataSourceEvent {

    /// The source is ready; network sources also carry their response.
    case prepared(DataResponse?)

    /// New bytes may be readable.
    case availableData

    /// A network source finished downloading its whole segment.
    case finishedDownload

    /// The source failed terminally.
    case failed(NSError)
}

/// A synchronous byte provider over `range`, consumed by `DataSourceManager`.
protocol DataSource: AnyObject {

    /// Byte range of the whole segment this source covers.
    var range: ByteRange { get }

    var isPrepared: Bool { get }
    var isFinished: Bool { get }
    var isClosed: Bool { get }
    var error: NSError? { get }

    var readedLength: Int64 { get }

    func prepare()
    func close()

    /// Reads up to `length` bytes, empty data when nothing is available yet.
    func read(_ length: Int) -> Data
}
