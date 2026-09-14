//
//  ProxyHTTPHandler.swift
//  MediaHTTPCache
//
//  Swift rewrite of KTVHCHTTPConnection: routes proxied requests, restores
//  the original URL from the proxy path and answers with either a streamed
//  cache response (regular media) or a rewritten playlist (HLS).
//

import Foundation
import NIOCore
import NIOHTTP1

/// Channel handler serving one HTTP connection. All mutable state is touched
/// on the channel's event loop only; reader callbacks hop over explicitly.
final class ProxyHTTPHandler: ChannelInboundHandler {

    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    /// Streaming state of the response being served, nil while idle.
    private var stream: ActiveStream?
    /// Pending HLS playlist task, nil while idle.
    private var hlsTask: HLSProxyTask?

    private var sentResponse = false

    // MARK: - ChannelInboundHandler

    func channelRegistered(context: ChannelHandlerContext) {
        Log.shared.log(.connection, "Connection open : \(String(describing: context.channel.remoteAddress))")
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let part = unwrapInboundIn(data)
        switch part {
        case .head(let head):
            handleHead(context: context, head: head)
        case .body:
            // Media proxying only serves GET requests - no body of interest.
            break
        case .end:
            // Headers/data are pushed reactively; nothing to trigger here.
            break
        }
    }

    func channelUnregistered(context: ChannelHandlerContext) {
        Log.shared.log(.connection, "Connection closed")
        abortActiveResponses()
        context.fireChannelUnregistered()
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        Log.shared.log(.connection, "Error : \(error.localizedDescription)")
        abortActiveResponses()
        let _ = context.channel.close()
    }

    func handlerRemoved(context: ChannelHandlerContext) {
        abortActiveResponses()
    }

    // MARK: - Routing

    private func handleHead(context: ChannelHandlerContext, head: HTTPRequestHead) {
        guard stream == nil, hlsTask == nil, !sentResponse else {
            // pipelined follow-up request on a busy connection is dropped.
            respond(context: context, status: .serviceUnavailable)
            return
        }
        Log.shared.log(.connection, "Receive request\nmethod : \(head.method)\nURI : \(head.uri)")

        if head.uri.contains(ProxyServer.uriTokenPing) {
            respond(context: context, status: .ok, contentType: "text/plain", body: Data("ping".utf8))
            return
        }
        guard let url = Self.originalURL(fromProxyPath: head.uri) else {
            Log.shared.log(.connection, "Unrecognized path : \(head.uri)")
            respond(context: context, status: .notFound)
            return
        }
        var headers: [String: String] = [:]
        for (name, value) in head.headers {
            headers[name] = value
        }
        let request = DataRequest(url: url, headers: headers)

        if url.absoluteString.contains(".m3u") {
            let task = HLSProxyTask(request: request) { [weak self] result in
                guard let self else { return }
                self.onEventLoop(context: context) {
                    self.hlsTask = nil
                    switch result {
                    case .success(let data, let headers):
                        self.respond(context: context, status: .ok,
                                     contentType: headers["Content-Type"], body: data)
                    case .failure:
                        self.respond(context: context, status: .badGateway)
                    }
                }
            }
            hlsTask = task
            task.start()
            return
        }

        guard let reader = CacheStorage.reader(for: request) else {
            respond(context: context, status: .badRequest)
            return
        }
        startStream(context: context, reader: reader)
    }

    /// Restores the original URL from the proxy path, equivalent to the
    /// Objective-C `httpResponseForMethod:URI:` logic (including redirect
    /// requests resolved by players against playlist rewrites).
    static func originalURL(fromProxyPath path: String) -> URL? {
        var components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard components.count >= 3 else { return nil }
        var urlString = URLKeyCoder.shared.urlDecode(components[1])
        guard urlString.hasPrefix("http") else { return nil }

        if path.contains(ProxyServer.uriTokenLastPathComponent) {
            return URL(string: urlString)
        }

        components.removeFirst(2)
        urlString = (urlString as NSString).deletingLastPathComponent
        if path.contains(ProxyServer.uriTokenPlaceHolder) {
            components.removeFirst()
        } else {
            urlString = (urlString as NSString).deletingLastPathComponent
        }
        let lastPathComponent = components.joined(separator: "/")
        if lastPathComponent.hasPrefix("http") {
            urlString = lastPathComponent
        } else {
            urlString = (urlString as NSString).appendingPathComponent(lastPathComponent)
        }
        Log.shared.log(.connection, "Restored URL : \(urlString)")
        return URL(string: urlString)
    }

    // MARK: - Streaming Response

    private func startStream(context: ChannelHandlerContext, reader: DataReader) {
        let stream = ActiveStream(reader: reader)
        self.stream = stream

        reader.onPrepared = { [weak self] _ in
            guard let self else { return }
            self.onEventLoop(context: context) {
                self.sendStreamHead(context: context, stream: stream)
                self.pumpStream(context: context, stream: stream)
            }
        }
        reader.onAvailableData = { [weak self] _ in
            guard let self else { return }
            self.onEventLoop(context: context) {
                self.pumpStream(context: context, stream: stream)
            }
        }
        reader.onFailed = { [weak self] _, error in
            Log.shared.log(.streamResponse, "Reader failed : \(error.localizedDescription)")
            guard let self else { return }
            self.onEventLoop(context: context) {
                self.abortActiveResponses()
                self.respond(context: context, status: .badGateway)
            }
        }
        reader.prepare()
        // Cached content may already be readable.
        sendStreamHead(context: context, stream: stream)
        pumpStream(context: context, stream: stream)
    }

    private func sendStreamHead(context: ChannelHandlerContext, stream: ActiveStream) {
        guard !stream.sentHead, stream.reader.isPrepared, let response = stream.reader.response else { return }
        stream.sentHead = true

        let request = stream.reader.request
        var headers = HTTPHeaders()
        for (name, value) in response.headers {
            // Length and range framing are owned by this response.
            if name.caseInsensitiveCompare("Content-Length") == .orderedSame ||
                name.caseInsensitiveCompare("Content-Range") == .orderedSame ||
                name.caseInsensitiveCompare("Connection") == .orderedSame ||
                name.caseInsensitiveCompare("Transfer-Encoding") == .orderedSame {
                continue
            }
            headers.replaceOrAdd(name: name, value: value)
        }
        headers.replaceOrAdd(name: "Content-Length", value: String(response.contentLength))
        if !request.range.isFull {
            headers.replaceOrAdd(name: "Content-Range",
                                 value: request.range.responseHeaderValue(totalLength: response.totalLength))
        }

        let status: HTTPResponseStatus = request.range.isFull ? .ok : .partialContent
        let head = HTTPResponseHead(version: .init(major: 1, minor: 1), status: status, headers: headers)
        Log.shared.log(.streamResponse, "Send head : \(status.code), length : \(response.contentLength)")
        context.writeAndFlush(wrapOutboundOut(.head(head)), promise: nil)
        sentResponse = true
    }

    /// Pulls one chunk from the reader, writes it and schedules itself from
    /// the write completion - a simple back-pressure friendly loop.
    private func pumpStream(context: ChannelHandlerContext, stream: ActiveStream) {
        Log.shared.log(.streamResponse,
                       "Pump enter sentHead=\(stream.sentHead) writing=\(stream.isWriting) done=\(stream.isDone) active=\(context.channel.isActive) writable=\(context.channel.isWritable)")
        guard stream.sentHead, !stream.isWriting, !stream.isDone else { return }
        guard context.channel.isActive, !context.channel.isWritable else {
            // Socket buffer full - resume once the peer drained it.
            if !context.channel.isWritable {
                stream.waitingForDrain = true
            }
            return
        }
        let data = stream.reader.read(1024 * 1024)
        Log.shared.log(.streamResponse, "Pump read \(data.count) bytes, readerFinished=\(stream.reader.isFinished)")
        if data.isEmpty {
            if stream.reader.isFinished {
                finishStream(context: context, stream: stream)
            }
            return
        }

        var buffer = context.channel.allocator.buffer(capacity: data.count)
        buffer.writeBytes(data)
        stream.isWriting = true
        context.writeAndFlush(wrapOutboundOut(.body(.byteBuffer(buffer)))).whenComplete { _ in
            context.eventLoop.execute {
                stream.isWriting = false
                if stream.reader.isFinished {
                    self.finishStream(context: context, stream: stream)
                } else {
                    self.pumpStream(context: context, stream: stream)
                }
            }
        }
    }

    /// Writability restored - continue a paused stream.
    public func channelWritabilityChanged(context: ChannelHandlerContext) {
        if context.channel.isWritable, let stream, stream.waitingForDrain {
            stream.waitingForDrain = false
            pumpStream(context: context, stream: stream)
        }
        context.fireChannelWritabilityChanged()
    }

    private func finishStream(context: ChannelHandlerContext, stream: ActiveStream) {
        guard !stream.isDone else { return }
        stream.isDone = true
        Log.shared.log(.streamResponse, "Stream finished")
        stream.reader.close()
        if self.stream === stream {
            self.stream = nil
        }
        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
    }

    // MARK: - Simple Responses

    private func respond(context: ChannelHandlerContext,
                         status: HTTPResponseStatus,
                         contentType: String? = nil,
                         body: Data = Data()) {
        sentResponse = true
        var headers = HTTPHeaders()
        headers.replaceOrAdd(name: "Content-Length", value: String(body.count))
        if let contentType {
            headers.replaceOrAdd(name: "Content-Type", value: contentType)
        }
        let head = HTTPResponseHead(version: .init(major: 1, minor: 1), status: status, headers: headers)
        context.write(wrapOutboundOut(.head(head)), promise: nil)
        if !body.isEmpty {
            var buffer = context.channel.allocator.buffer(capacity: body.count)
            buffer.writeBytes(body)
            context.write(wrapOutboundOut(.body(.byteBuffer(buffer))), promise: nil)
        }
        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
    }

    // MARK: - Utilities

    private func onEventLoop(context: ChannelHandlerContext, _ work: @escaping () -> Void) {
        if context.eventLoop.inEventLoop {
            work()
        } else {
            context.eventLoop.execute(work)
        }
    }

    private func abortActiveResponses() {
        stream?.reader.close()
        stream = nil
        hlsTask?.cancel()
        hlsTask = nil
    }
}

/// Streaming state for one served response.
private final class ActiveStream {
    let reader: DataReader
    var sentHead = false
    var isWriting = false
    var isDone = false
    var waitingForDrain = false

    init(reader: DataReader) {
        self.reader = reader
    }
}
