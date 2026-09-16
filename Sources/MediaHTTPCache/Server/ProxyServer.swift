//
//  ProxyServer.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCHTTPServer on top of SwiftNIO, replacing
//  CocoaHTTPServer + CocoaAsyncSocket entirely.
//

import Foundation
import NIOCore
import NIOPosix
import NIOHTTP1
#if canImport(UIKit)
import UIKit
#endif

/// The local HTTP proxy server. Binds `0.0.0.0` (so AirPlay and other LAN
/// features can opt in via `proxyURL(for:bindToLocalhost:)`) and assigns a
/// free port automatically unless `setPort(_:)` was called.
final class ProxyServer {

    static let shared = ProxyServer()

    // MARK: - URI Tokens

    /// Path segment answering health-check pings.
    static let uriTokenPing = "MediaHTTPCachePing"
    /// Placeholder path segment of proxied URLs.
    static let uriTokenPlaceHolder = "MediaHTTPCachePlaceHolder"
    /// Trailer path segment of proxied URLs.
    static let uriTokenLastPathComponent = "MediaHTTPCacheLastPathComponent"

    // MARK: - State

    private let stateLock = NSLock()
    private let startQueue = DispatchQueue(label: "MediaHTTPCache.server.start")
    private var wantsRunning = false
    private var desiredPort: UInt16 = 0
    private var group: MultiThreadedEventLoopGroup?
    private var serverChannel: Channel?

    private init() {
        #if canImport(UIKit)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(applicationWillEnterForeground),
                                               name: UIApplication.willEnterForegroundNotification,
                                               object: nil)
        #endif
    }

    // MARK: - Running

    /// Sets the port for the next start; ignored while running.
    @discardableResult
    func setPort(_ port: UInt16) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard serverChannel == nil else { return false }
        desiredPort = port
        return true
    }

    var isRunning: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return serverChannel?.isActive ?? false
    }

    /// The actually bound port, 0 when not running.
    var listeningPort: UInt16 {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard let localAddress = serverChannel?.localAddress else { return 0 }
        return UInt16(localAddress.port ?? 0)
    }

    /// Starts the proxy server. The NIO bind runs on an internal queue so the
    /// calling thread (typically the main thread during app launch) never
    /// blocks; the outcome is reported through `completion`.
    /// Returns `false` when the server is already running.
    @discardableResult
    func start(completion: ((Error?) -> Void)? = nil) -> Bool {
        stateLock.lock()
        guard serverChannel == nil else {
            stateLock.unlock()
            completion?(nil)
            return false
        }
        wantsRunning = true
        stateLock.unlock()
        startQueue.async { [weak self] in
            guard let self else { return }
            do {
                try self.startInternal()
                completion?(nil)
            } catch {
                completion?(error)
            }
        }
        return true
    }

    /// Stops the proxy server. Call `start()` to bring it back.
    func stop() {
        stateLock.lock()
        wantsRunning = false
        stateLock.unlock()
        stopInternal()
    }

    private func startInternal() throws {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard serverChannel == nil else { return }

        let group = MultiThreadedEventLoopGroup(numberOfThreads: max(System.coreCount, 2))
        self.group = group
        let bootstrap = ServerBootstrap(group: group)
            // Report bind/connect errors to the client channel.
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { channel in
                channel.pipeline.configureHTTPServerPipeline().flatMap {
                    channel.pipeline.addHandler(ProxyHTTPHandler())
                }
            }
            .childChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(ChannelOptions.maxMessagesPerRead, value: 16)

        do {
            let channel = try bootstrap.bind(host: "0.0.0.0", port: Int(desiredPort)).wait()
            serverChannel = channel
            Log.shared.log(.server, "Start success, port : \(channel.localAddress?.port ?? 0)")
        } catch {
            group.shutdownGracefully { _ in }
            self.group = nil
            Log.shared.log(.server, "Start failed : \(error.localizedDescription)")
            throw error
        }
    }

    private func stopInternal() {
        stateLock.lock()
        let channel = serverChannel
        let group = self.group
        serverChannel = nil
        self.group = nil
        stateLock.unlock()
        channel?.close(promise: nil)
        group?.shutdownGracefully { _ in
            Log.shared.log(.server, "Stopped")
        }
    }

    // MARK: - Proxy URLs

    /// Converts a URL into a proxy URL served by this server.
    /// File URLs and non-running states return the URL untouched.
    func proxyURL(for originalURL: URL, bindToLocalhost: Bool = true) -> URL {
        guard !originalURL.isFileURL, !originalURL.absoluteString.isEmpty, isRunning else {
            return originalURL
        }
        let host = bindToLocalhost ? "localhost" : Self.primaryIPAddress
        let encoded = URLKeyCoder.shared.urlEncode(originalURL.absoluteString)
        var last = Self.uriTokenLastPathComponent
        if !originalURL.pathExtension.isEmpty {
            last += "." + originalURL.pathExtension
        }
        let string = "http://\(host):\(listeningPort)/\(encoded)/\(Self.uriTokenPlaceHolder)/\(last)"
        let url = URL(string: string) ?? originalURL
        Log.shared.log(.server, "Proxy URL : \(url)")
        return url
    }

    // MARK: - Health Check

    /// Pings the local server and restarts it when the socket died
    /// (happens after background suspensions on iOS).
    @objc private func applicationWillEnterForeground() {
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRunningWanted() else { return }
            self.ping { alive in
                if alive { return }
                Log.shared.log(.server, "Ping failed, restarting")
                self.stopInternal()
                try? self.startInternal()
            }
        }
        DispatchQueue(label: "MediaHTTPCache.server.ping").async(execute: work)
    }

    private func isRunningWanted() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return wantsRunning
    }

    private func ping(_ completion: @escaping (Bool) -> Void) {
        guard let url = URL(string: "http://localhost:\(listeningPort)/\(Self.uriTokenPing)") else {
            completion(false)
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        URLSession.shared.dataTask(with: request) { data, response, error in
            completion(error == nil && (data?.isEmpty == false))
        }.resume()
    }

    // MARK: - LAN Address

    /// IPv4 address of the primary interface (en0), "localhost" as fallback.
    static var primaryIPAddress: String {
        var address = "localhost"
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return address }
        defer { freeifaddrs(ifaddr) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let ifap = pointer {
            defer { pointer = ifap.pointee.ifa_next }
            guard strcmp(ifap.pointee.ifa_name, "en0") == 0 else { continue }
            guard (ifap.pointee.ifa_flags & UInt32(IFF_UP)) != 0,
                  let sockaddr = ifap.pointee.ifa_addr,
                  sockaddr.pointee.sa_family == UInt8(AF_INET) else { continue }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            sockaddr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin in
                var addressValue = sin.pointee.sin_addr
                _ = inet_ntop(AF_INET, &addressValue, &buffer, socklen_t(INET_ADDRSTRLEN))
            }
            address = String(cString: buffer)
            break
        }
        return address
    }
}
