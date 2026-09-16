# MediaHTTPCache

智能媒体缓存框架 —— [KTVHTTPCache](https://github.com/SingleTiger/KTVHTTPCache)（Objective-C）的 Swift 重写版。

- 最低支持 **Swift 5**（swift-tools 5.9，语言模式 v5，Swift 5.9 ~ 6.x 均可编译）
- 本地 HTTP 代理服务基于 **SwiftNIO**（替代 CocoaHTTPServer / CocoaAsyncSocket）
- iOS 13+ / macOS 10.15+ / tvOS 13+
- 持久化使用 JSON `Codable`（替代 NSKeyedArchiver），MD5 Key 使用 CryptoKit

## 集成

### Swift Package Manager

```swift
dependencies: [
    .package(path: "../MediaHTTPCache"),   // 或仓库 URL
]
```

### 快速上手

```swift
import MediaHTTPCache

// 启动本地代理（建议在 AppDelegate 中）。异步绑定端口，不阻塞主线程；
// 如需感知启动结果可传入 completion。
MediaHTTPCache.proxyStart()

// 播放器改用代理 URL，自动边播边缓存
let url = MediaHTTPCache.proxyURL(for: originalURL)
let item = AVPlayerItem(url: url)

// AirPlay 等局域网场景
let lanURL = MediaHTTPCache.proxyURL(for: originalURL, bindToLocalhost: false)
```

## API 一览（与 OC 版对照）

| KTVHTTPCache (OC) | MediaHTTPCache (Swift) |
|---|---|
| `proxyStart:` / `proxyStop` | `proxyStart(completion:)`（异步，不阻塞主线程）/ `proxyStop()` |
| `proxySetPort:` / `proxyIsRunning` | `proxySetPort(_:)` / `proxyIsRunning` |
| `proxyURLWithOriginalURL:` | `proxyURL(for:)` / `proxyURL(for:bindToLocalhost:)` |
| `cacheCompleteFileURLWithURL:` | `cacheCompleteFileURL(for:)` |
| `cacheReaderWithRequest:` | `cacheReader(for:)` → `DataReader` |
| `cacheLoaderWithRequest:` | `cacheLoader(for:)` → `DataLoader` |
| `cacheSetMaxCacheLength:` | `cacheSetMaxCacheLength(_:)`（默认 500MB） |
| `cacheTotalCacheLength` | `cacheTotalCacheLength` |
| `cacheCacheItemWithURL:` / `cacheAllCacheItems` | `cacheItem(for:)` / `cacheAllCacheItems()` |
| `cacheDeleteCacheWithURL:` / `cacheDeleteAllCaches` | `cacheDeleteCache(for:)` / `cacheDeleteAllCaches()` |
| `encodeSetURLConverter:` | `encodeSetURLConverter(_:)` |
| `downloadSetTimeoutInterval:` 等 | `downloadSetTimeoutInterval(_:)` 等（见 `MediaHTTPCache.swift`） |
| `logSetConsoleLogEnable:` 等 | `logSetConsoleEnabled(_:)` 等 |

### 预加载（DataLoader）

```swift
let request = DataRequest(url: url, headers: [:])   // 可加 "Range": "bytes=0-1023"
if let loader = MediaHTTPCache.cacheLoader(for: request) {
    loader.onProgressChanged = { loader, progress in
        print("preload \(loader.request.url) : \(progress)")
    }
    loader.onFinish = { loader in print("preload finished") }
    loader.onFailed = { loader, error in print("preload failed : \(error)") }
    loader.prepare()
}
```

> HLS（m3u8）主播放列表不走 DataLoader 预加载，请通过代理 URL 播放时自动缓存。

### 读取缓存（DataReader）

```swift
let request = DataRequest(url: url, headers: ["Range": "bytes=100-999"])
let reader = MediaHTTPCache.cacheReader(for: request)
reader?.onPrepared = { reader in /* reader.response 可用 */ }
reader?.onAvailableData = { reader in
    let data = reader.read(1024 * 1024)
}
reader?.prepare()
```

## 模块结构

```
Sources/MediaHTTPCache/
├── MediaHTTPCache.swift    门面：proxy / cache / encode / download / log
├── Core/                   ByteRange、CacheError、Log、PathStore、URLKeyCoder
├── Storage/                缓存内核：Unit/UnitItem/Pool/Store、Reader/Loader、
│                           FileSource/NetworkSource/DataSourceManager
├── Download/Downloader.swift   URLSession 下载管线（响应校验 + 磁盘配额）
└── Server/                 ProxyServer(SwiftNIO)、ProxyHTTPHandler、HLSProxyTask
```

工作原理：播放器请求 `http://127.0.0.1:port/<encodedURL>/...` → SwiftNIO 解析原始 URL →
`DataReader` 用已缓存分段（FileSource）+ 未缓存分段（NetworkSource）按序供数 →
边下载边落盘边回写播放器 → 引用归零后合并分段为完整文件 → JSON 持久化元数据。

## Demo

| 目录 | 内容 | 运行 |
|---|---|---|
| `Demo/MediaHTTPCacheDemo` | iOS UIKit Demo：媒体播放（含 AirPlay）、缓存列表（zones 可视化/删除）、预加载 | Xcode 16 打开 `MediaHTTPCacheDemo.xcodeproj`，⌘R |
| `Demo/ConsoleDemo` | macOS 控制台：启动代理 → 代理 URL 下载 → 校验缓存命中 | `cd Demo/ConsoleDemo && swift run` |

## License

沿用原框架 MIT License。
