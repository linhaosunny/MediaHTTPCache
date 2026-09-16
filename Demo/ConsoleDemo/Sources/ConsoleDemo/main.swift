//
//  main.swift
//  ConsoleDemo
//
//  End-to-end preview of MediaHTTPCache on macOS:
//  proxy start → download through proxy URL → cache hit check → preload demo.
//

import Foundation
import MediaHTTPCache

// Standalone storage-layer smoke test: `ConsoleDemo storage-test`
if CommandLine.arguments.contains("storage-test") {
    let testURL = URL(string: "https://media.w3.org/2010/05/sintel/trailer.mp4")!
    let semaphore = DispatchSemaphore(value: 0)
    let request = DataRequest(url: testURL, headers: ["Range": "bytes=0-1023"])
    guard let reader = MediaHTTPCache.cacheReader(for: request) else {
        print("reader nil"); exit(1)
    }
    print("reader created")
    reader.onPrepared = { reader in
        print("prepared, contentLength=\(reader.response?.contentLength ?? -1)")
        let data = reader.read(1024 * 1024)
        print("read \(data.count) bytes")
        print("finished=\(reader.isFinished)")
        semaphore.signal()
    }
    reader.onFailed = { _, error in
        print("failed: \(error)")
        semaphore.signal()
    }
    reader.prepare()
    _ = semaphore.wait(timeout: .now() + 120)
    print("storage-test done")
    exit(0)
}

/// Small media used by the demo, override with the first plain CLI argument.
let defaultURL = URL(string: "https://media.w3.org/2010/05/sintel/trailer.mp4")!
let preloadURL = URL(string: "https://test-videos.co.uk/vids/bigbuckbunny/mp4/h264/360/Big_Buck_Bunny_360_10s_1MB.mp4")!
let flags = ["storage-test", "verbose"]
let mediaArgument = CommandLine.arguments.dropFirst().first { !flags.contains($0) }
let mediaURL = URL(string: mediaArgument ?? defaultURL.absoluteString)!

func line(_ text: String = "") {
    print(text)
    fflush(stdout)
}

func fetch(_ url: URL, range: String? = nil) -> (data: Data, status: Int, response: URLResponse?) {
    var request = URLRequest(url: url)
    if let range { request.setValue(range, forHTTPHeaderField: "Range") }
    let semaphore = DispatchSemaphore(value: 0)
    var payload = Data()
    var response: URLResponse?
    var status = 0
    URLSession.shared.dataTask(with: request) { data, resp, _ in
        payload = data ?? Data()
        response = resp
        status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        semaphore.signal()
    }.resume()
    semaphore.wait()
    return (payload, status, response)
}

// MARK: 1. Start Proxy

line("=== MediaHTTPCache Console Demo ===")
line()
// Pass "verbose" to see the framework log stream.
let verbose = CommandLine.arguments.contains("verbose")
MediaHTTPCache.logSetConsoleEnabled(verbose)
var startError: Error?
MediaHTTPCache.proxyStart { error in startError = error }
var waited = 0.0
while !MediaHTTPCache.proxyIsRunning && startError == nil && waited < 10.0 {
    usleep(100_000)
    waited += 0.1
}
if let startError {
    line("[1] proxy start failed : \(startError)")
    exit(1)
}
line("[1] proxy started : \(MediaHTTPCache.proxyIsRunning)")
let proxyURL = MediaHTTPCache.proxyURL(for: mediaURL)
line("    original : \(mediaURL)")
line("    proxy    : \(proxyURL)")
line()

// MARK: 2. Range request through the proxy (partial cache fill)

line("[2] range request bytes=0-1023 ...")
let rangeResult = fetch(proxyURL, range: "bytes=0-1023")
line("    status=\(rangeResult.status), bytes=\(rangeResult.data.count)")
if let item = MediaHTTPCache.cacheItem(for: mediaURL) {
    line("    cache zones : \(item.zones.map { "[\($0.offset), \($0.offset + $0.length))" }.joined(separator: " "))")
} else {
    line("    cache item : nil")
}
line()

// MARK: 3. Full download through the proxy

line("[3] full download through proxy ...")
let started = Date()
let full = fetch(proxyURL)
let elapsed = Date().timeIntervalSince(started)
line("    status=\(full.status), bytes=\(full.data.count), \(String(format: "%.2f", elapsed))s")
line("    Content-Type : \((full.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? "-")")
line()

// MARK: 4. Cache verification

line("[4] cache verification ...")
let items = MediaHTTPCache.cacheAllCacheItems()
for item in items {
    line("    item : \(item.url)")
    line("      total=\(item.totalLength) cache=\(item.cacheLength) valid=\(item.validLength) zones=\(item.zones.count)")
}
if let complete = MediaHTTPCache.cacheCompleteFileURL(for: mediaURL) {
    let attributes = try? FileManager.default.attributesOfItem(atPath: complete.path)
    let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    line("    complete file : \(complete.path) (\(size) bytes)")
} else {
    line("    complete file : nil (still incomplete)")
}
line("    total cache length : \(MediaHTTPCache.cacheTotalCacheLength) bytes")
line()

// MARK: 5. Second pass should be served from cache

line("[5] second pass (cache hit) ...")
let started2 = Date()
let second = fetch(proxyURL)
let elapsed2 = Date().timeIntervalSince(started2)
line("    status=\(second.status), bytes=\(second.data.count), \(String(format: "%.2f", elapsed2))s")
line("    identical payload : \(second.data == full.data)")
line()

// MARK: 6. Preload with DataLoader

line("[6] preload demo with DataLoader ...")
let semaphore = DispatchSemaphore(value: 0)
let request = DataRequest(url: preloadURL, headers: [:])
if let loader = MediaHTTPCache.cacheLoader(for: request) {
    loader.onProgressChanged = { _, progress in
        line("    progress : \(String(format: "%.1f%%", progress * 100))")
    }
    loader.onFinish = { _ in
        line("    preload finished")
        semaphore.signal()
    }
    loader.onFailed = { _, error in
        line("    preload failed : \(error.localizedDescription)")
        semaphore.signal()
    }
    loader.prepare()
    _ = semaphore.wait(timeout: .now() + 60)
} else {
    line("    loader unavailable")
}
line()

// MARK: 7. Shutdown

line("[7] all cache items : \(MediaHTTPCache.cacheAllCacheItems().count)")
MediaHTTPCache.proxyStop()
line("    proxy stopped : \(!MediaHTTPCache.proxyIsRunning)")
line()
line("=== Demo finished ===")
