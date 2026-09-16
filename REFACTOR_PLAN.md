# MediaHTTPCache 重构计划（OC → Swift）

将 `KTVHTTPCache`（Objective-C 媒体缓存框架）重构为 Swift 版本 `MediaHTTPCache`。
**不改动 `KTVHTTPCache` 目录下任何文件**，全部新代码放入同级 `MediaHTTPCache/` 目录。

---

## 1. 需求映射

| # | 需求 | 方案 |
|---|------|------|
| 1 | 最低支持 Swift 5 | Swift Package，`swift-tools-version:5.9`，语言模式锁定 `.v5`（Swift 5.9 ~ 6.x 工具链均可编译） |
| 2 | 用 Swift 新语法重写 OC 模块 | 值类型（struct/enum）、`Codable` 替代 `NSKeyedArchiver`、CryptoKit 替代 CommonCrypto、枚举错误 + `Error`、caseIterable/计算属性/访问控制、无前缀命名（模块即命名空间） |
| 3 | 命名规范、模块紧凑、保留 Demo 预览用例 | 按 Swift API Design Guidelines 重命名（映射表见 §3）；源码收敛为 5 个子目录；Demo 保留 OC 版全部 3 类用例（媒体播放 / 缓存列表 / 预加载）的 Swift + UIKit 版本，另加 macOS 控制台可运行用例 |
| 4 | SwiftNIO 替换 CocoaHTTPServer | 删除 CocoaHTTPServer/CocoaAsyncSocket 全部依赖，本地代理服务用 `swift-nio`（NIOCore + NIOPosix + NIOHTTP1）实现，含 HTTP/1.1 解析、Range/206、分块流式响应、背压、keep-alive |
| 5 | 新工程与 KTVHTTPCache 同级、零侵入 | 产物全部位于 `MediaHTTPCache/`，独立 Package + 独立 Demo 工程 |

## 2. 总体架构（与 OC 版一致，逐模块对应）

```
┌────────────────────────────────────────────────────────────┐
│                     MediaHTTPCache (门面)                   │
│   proxy  /  cache  /  encode  /  download  /  log  五组 API │
├──────────────────┬─────────────────────┬───────────────────┤
│  Server (SwiftNIO)│   Storage (缓存内核) │  Download(URLSession) │
│  ProxyServer      │   CacheUnitPool     │  Downloader      │
│  ProxyHTTPHandler │   CacheUnit/Item    │                  │
│  HLS 代理/改写      │   DataReader/Loader │                  │
│                   │   File/NetworkSource│                  │
├──────────────────┴─────────────────────┴───────────────────┤
│           Core: ByteRange / CacheError / Log / PathStore   │
└────────────────────────────────────────────────────────────┘
```

数据流与 OC 版完全一致：播放器请求 `http://127.0.0.1:port/<encodedURL>/...` →
SwiftNIO 解析出原始 URL → `DataReader` 组装 FileSource（已缓存分段）+ NetworkSource（未缓存分段）→
边下载边落盘（`CacheUnitItem`）边回写播放器 → 无人持有后 `CacheUnit` 合并分段为完整文件 →
JSON 元数据持久化。

## 3. OC → Swift 模块映射与命名

| Objective-C | Swift | 说明 |
|---|---|---|
| `KTVHTTPCache` (+类方法前缀分组) | `enum MediaHTTPCache`（静态门面） | 无实例、无前缀，按 proxy/cache/encode/download/log 分组；`proxyStart` 为异步启动（NIO 绑定在内部队列执行，不阻塞主线程） |
| `KTVHCError` | `enum CacheError: Error, @objc` 兼容 code | 错误码语义保留（exception/磁盘不足/响应类/状态码/类型/长度） |
| `KTVHCRange`（C struct + 函数） | `struct ByteRange` | `NotFound = .max`、`full/invalid/zero` 静态成员、`length` 计算属性、header 解析/生成方法 |
| `KTVHCLog`（宏） | `final class Log` + `logCategory` 枚举开关 | 去宏改方法；控制台/文件双开关、URL→错误表 |
| `KTVHCPathTool` | `enum PathStore`（无实例命名空间） | 目录/文件布局不变（Documents/MediaHTTPCache/<md5>/…） |
| `KTVHCURLTool` | `final class URLKeyCoder` | CryptoKit `Insecure.MD5`；URL 编解码；key 缓存 |
| `KTVHCDataStorage` | `enum CacheStorage`（静态门面） | |
| `KTVHCDataUnit` | `final class CacheUnit` | NSRecursiveLock 保留（读 API 必须同步）；`Codable`(JSON) 持久化；分段合并 |
| `KTVHCDataUnitItem` | `final class CacheUnitItem` | 相对路径 + offset + length |
| `KTVHCDataUnitQueue` | `final class CacheUnitStore` | JSON 编解码替代 NSKeyedArchiver |
| `KTVHCDataUnitPool` | `final class CacheUnitPool` | 单例；LRU 清理；5s 防抖归档；前后台通知 |
| `KTVHCDataCacheItem(+Zone)` | `struct CacheItem` / `struct CacheZone` | 值类型快照 |
| `KTVHCDataRequest` | `struct DataRequest` | 不可变值类型；`withRange/withTotalLength` 派生 |
| `KTVHCDataResponse` | `struct DataResponse` | 不可变值类型 |
| `KTVHCDataReader` | `final class DataReader` | delegate 改为闭包回调（onPrepare/onData/onError）+ 同步 `read(_:)` |
| `KTVHCDataLoader` | `final class DataLoader` | 闭包回调；预加载用例保留 |
| `KTVHCDataSource` 协议 | `protocol DataSource: AnyObject` | |
| `KTVHCDataSourceManager` | `final class DataSourceManager` | 源调度（file/network 切换、预取下一段） |
| `KTVHCDataFileSource` | `final class FileSource` | |
| `KTVHCDataNetworkSource` | `final class NetworkSource` | 边下边写边读三文件句柄模型保留 |
| `KTVHCDownload` | `final class Downloader` | 白名单头/附加头/Content-Type 校验/磁盘预检/后台任务保留 |
| `KTVHCHTTPServer` | `final class ProxyServer` | **SwiftNIO** `ServerBootstrap`，端口 0 自动分配，ping 自检重启 |
| `KTVHCHTTPConnection` | `ProxyHTTPHandler`（NIO ChannelHandler） | URL Token 路由（Ping/PlaceHolder/LastPathComponent）、重定向还原 |
| `KTVHCHTTPResponse` | `ProxyStreamResponse`（NIO 流式写出） | 头延迟到 prepared；按需读、写完成回调驱动（背压） |
| `KTVHCHTTPHLSResponse` | `HLSProxyTask` | m3u8 拉取 → 绝对地址改写 `./` → 整段缓存 → 响应 |
| `KTVHCDataCallback` | 内联 `queue.async` | 独立类不再需要 |
| CocoaHTTPServer + CocoaAsyncSocket（约 30 文件） | swift-nio 依赖 | 三方代码全部移除 |

## 4. 关键技术点

1. **SwiftNIO 服务端**：`MultiThreadedEventLoopGroup` + `ServerBootstrap`，pipeline 为
   `HTTPServerPipelineHandler`（处理 keep-alive/pipelining）+ 自研 `ProxyHTTPHandler`。
   - 请求：`GET /<encoded>/<PlaceHolder>/<LastPathComponent>.<ext>`，token 常量改名为
     `MediaHTTPCachePing/PlaceHolder/LastPathComponent`（仅内部使用，可安全改名）。
   - 响应：`206 + Content-Range + Content-Length`（range 请求）或 `200`（全量）；头在 reader
     prepared 后再发（等价 OC 的 `delayResponseHeaders`）。
   - 背压：每次只挂起一个 `writeAndFlush`，写完成回调里继续 `reader.read(_:)`；channel 不可写时暂停。
2. **并发模型**：缓存内核保留锁同步（`NSRecursiveLock`/`NSLock`），因为 `read(_:)` 是同步 API 且被
   NIO event loop 与 URLSession 回发队列并发调用；不引入 actor（会迫使全部 API async 化）。
3. **持久化**：`CacheUnit`/`CacheUnitItem` 以 JSON `Codable` 快照写入
   `Documents/MediaHTTPCache/MediaHTTPCache.json`（替代二进制 archive，可读可调试）。
4. **MD5 key**：`CryptoKit.Insecure.MD5`（iOS 13+/macOS 10.15+，部署目标定为 iOS 13）。
5. **平台隔离**：UIKit 相关（生命周期通知、后台任务）用 `#if canImport(UIKit)` 包裹，macOS 命令行
   亦可编译运行，便于 CI 验证。
6. **磁盘限额**：响应到达时预检 `totalCacheLength + contentLength > maxCacheLength` 则按最久未用
   逐 Unit 清理（与 OC 语义一致），仍不足则报 `notEnoughDiskSpace`。

## 5. 工程结构

```
MediaHTTPCache/
├── REFACTOR_PLAN.md               # 本文档
├── Package.swift                  # swift-tools 5.9 / 语言模式 v5 / iOS 13+ / 依赖 swift-nio
├── README.md                      # 使用说明（API 对照 + Demo 运行）
├── Sources/MediaHTTPCache/
│   ├── MediaHTTPCache.swift       # 门面：proxy / cache / encode / download / log
│   ├── Core/                      # ByteRange, CacheError, Log, PathStore, URLKeyCoder
│   ├── Storage/                   # CacheUnit(Item/Pool/Store), CacheItem, Data(Request/Response),
│   │                              # DataSource(Manager), FileSource, NetworkSource, DataReader, DataLoader
│   ├── Download/Downloader.swift
│   └── Server/                    # ProxyServer, ProxyHTTPHandler, ProxyStreamResponse, HLSProxyTask
└── Demo/
    ├── MediaHTTPCacheDemo/        # iOS UIKit Demo（Xcode 16 工程 + 本地包依赖）
    │   ├── MediaHTTPCacheDemo.xcodeproj
    │   ├── project.yml            # XcodeGen 备份脚本（可选再生成）
    │   └── MediaHTTPCacheDemo/    # AppDelegate / 媒体播放 / 缓存列表 / 预加载 / 播放器
    └── ConsoleDemo/               # macOS 可执行演示（swift run 即可端到端验证）
        ├── Package.swift
        └── Sources/ConsoleDemo/main.swift
```

Demo 用例（对齐 OC 版）：
- **媒体播放**：列表点击 → `proxyURL(for:)` → AVPlayer 播放（含 AirPlay 用例 `bindToLocalhost: false`）。
- **缓存列表**：`allCacheItems()` 分区展示 zones、单条删除、全部删除。
- **预加载**：`DataLoader` 顺序预载、进度回调、HLS 不支持提示。
- **控制台**：启动代理 → 经代理 URL 全量下载 → 校验 `completeFileURL` 与缓存条目 → 输出报告。

## 6. 实施步骤

1. 建 `Package.swift` 与目录骨架，拉取 swift-nio 依赖。
2. Core：`ByteRange`、`CacheError`、`Log`、`PathStore`、`URLKeyCoder`。
3. Storage：`CacheUnitItem` → `CacheUnit` → `CacheUnitStore` → `CacheUnitPool` →
   `DataRequest/Response` → `FileSource`/`NetworkSource` → `DataSourceManager` →
   `DataReader` → `DataLoader` → `CacheItem`。
4. Download：`Downloader`（URLSession 会话/校验/磁盘预检/后台任务）。
5. Server：`ProxyServer`（NIO 引导）→ `ProxyHTTPHandler`（路由/解析）→ `ProxyStreamResponse`（流式）→
   `HLSProxyTask`。
6. 门面 `MediaHTTPCache` + README。
7. Demo：iOS 工程（xcodeproj + 源码）与 ConsoleDemo。
8. 验证：
   - `swift build`（macOS，Swift 5 语言模式）；
   - `DEVELOPER_DIR=/Applications/Xcode.app xcodebuild` 编译 iOS Demo（模拟器目标）；
   - `swift run` ConsoleDemo 走通「代理 → 下载 → 缓存命中 → 完整文件」端到端链路。

## 7. 风险与对策

| 风险 | 对策 |
|---|---|
| NIO 流式写出与 reader 回调线程不一致 | 所有 handler 状态仅在 event loop 上变更；回调统一 `channel.eventLoop` 调度 |
| 端口占用/前后台 socket 失效 | 保留 OC 的 ping 自检 + 前后台重启策略 |
| swift-nio 最低平台 | 部署目标 iOS 13 / macOS 10.15，满足 NIO 与 CryptoKit 要求 |
| 本机仅 CLT 时无法验证 iOS 工程 | 用 `DEVELOPER_DIR=/Applications/Xcode.app` 显式指定 Xcode |
