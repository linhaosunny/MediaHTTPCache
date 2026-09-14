//
//  HLSProxyTask.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCHTTPHLSResponse: fetches an m3u8 playlist (or serves
//  it from cache), rewrites absolute segment URLs to stay behind the proxy
//  and stores the playlist as one cached unit item.
//

import Foundation

/// One HLS playlist request in flight.
final class HLSProxyTask {

    enum Result {
        case success(Data, [String: String])
        case failure
    }

    private let request: DataRequest
    private let completion: (Result) -> Void
    private let unit: CacheUnit?

    private let lock = NSRecursiveLock()
    private var downloadTask: URLSessionDataTask?
    private var cancelled = false
    private var finishedWorking = false

    init(request: DataRequest, completion: @escaping (Result) -> Void) {
        self.request = request
        self.completion = completion
        self.unit = CacheUnitPool.shared.unit(for: request.url)
        Log.shared.log(.hlsResponse, "Create HLS task : \(request.url)")
    }

    deinit {
        finishWorking()
    }

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { return }

        if let unit, unit.totalLength > 0, let completeURL = unit.completeURL {
            if let data = try? Data(contentsOf: completeURL) {
                Log.shared.log(.hlsResponse, "Serve playlist from cache")
                finishWorking()
                completion(.success(data, unit.responseHeaders))
                return
            }
        }

        var received = Data()
        var contentType: String?
        downloadTask = Downloader.shared.download(
            request: request,
            onResponse: { [weak self] response in
                guard let self else { return }
                self.lock.lock()
                contentType = response.contentType
                self.lock.unlock()
            },
            onData: { [weak self] data in
                guard let self else { return }
                self.lock.lock()
                received.append(data)
                self.lock.unlock()
            },
            onComplete: { [weak self] error in
                self?.handleComplete(error: error, received: received, contentType: contentType)
            })
    }

    func cancel() {
        lock.lock()
        cancelled = true
        downloadTask?.cancel()
        downloadTask = nil
        lock.unlock()
        finishWorking()
    }

    // MARK: - Private

    private func handleComplete(error: NSError?, received: Data, contentType: String?) {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { return }
        if error != nil || received.isEmpty {
            Log.shared.log(.hlsResponse, "Playlist fetch failed : \(String(describing: error))")
            finishWorking()
            completion(.failure)
            return
        }

        let rewritten = Self.rewriteAbsoluteURLs(in: received)
        var responseHeaders: [String: String] = [:]
        if let contentType {
            responseHeaders["Content-Type"] = contentType
        }

        if let unit {
            let path = PathStore.segmentFilePath(for: request.url, offset: 0)
            if (try? rewritten.write(to: URL(fileURLWithPath: path), options: .atomic)) != nil {
                let item = CacheUnitItem(path: path, offset: 0)
                item.updateLength(Int64(rewritten.count))
                unit.insertUnitItem(item)
                unit.updateResponseHeaders(responseHeaders, totalLength: Int64(rewritten.count))
            }
        }
        finishWorking()
        completion(.success(rewritten, responseHeaders))
    }

    /// Prefixes every absolute http(s) playlist entry with "./" so players
    /// resolve segments through the proxy.
    static func rewriteAbsoluteURLs(in data: Data) -> Data {
        guard let playlist = String(data: data, encoding: .utf8),
              playlist.contains("\nhttp") else { return data }
        var lines: [String] = []
        for line in playlist.components(separatedBy: "\n") {
            if line.hasPrefix("http") {
                lines.append("./" + line)
            } else {
                lines.append(line)
            }
        }
        let joined = lines.joined(separator: "\n")
        Log.shared.log(.hlsResponse, "Playlist rewritten")
        return Data(joined.utf8)
    }

    private func finishWorking() {
        lock.lock()
        defer { lock.unlock() }
        guard !finishedWorking else { return }
        finishedWorking = true
        unit?.workingRelease()
    }
}
