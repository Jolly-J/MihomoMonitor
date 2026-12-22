//
//  SystemNetworkMonitor.swift
//  MihomoMonitor
//
//  [架构层级] Services / 本机物理网卡与 App 级网速采集
//  [核心职责] 结合原生 Darwin sysctl（NET_RT_IFLIST2）与 NetworkStatistics.framework 动态符号，采集本机物理网卡总速率以及按 App 聚合的实时网速、会话累计流量与所属物理网卡（排除 lo/utun 等虚拟接口避免与 Mihomo 代理重复统计）。
//  [关键类型] SystemNetworkMonitor（单例）
//  [依赖关系] 依赖 Darwin、AppKit、Foundation、NetworkSpeedModels；结果经 AppState 分发给 NetworkSpeedViewModel。
//  [并发安全] 专属 utility 串行队列隔离所有 NStatManager 回调、增量缓冲与基线字典，采样完成后切回 MainActor 发布快照。
//

import Foundation
import Darwin
import AppKit

final class SystemNetworkMonitor: @unchecked Sendable {
    static let shared = SystemNetworkMonitor()

    // MARK: - Dynamic NStat C API Signatures
    private typealias NStatManagerRef = UnsafeMutableRawPointer
    private typealias NStatSourceRef = UnsafeMutableRawPointer
    private typealias NStatManagerCreateFn = @convention(c) (
        CFAllocator?,
        DispatchQueue,
        @escaping @convention(block) (NStatSourceRef, UnsafeMutableRawPointer?) -> Void
    ) -> NStatManagerRef?
    private typealias NStatManagerAddAllFn = @convention(c) (NStatManagerRef) -> Bool
    private typealias NStatManagerQueryAllFn = @convention(c) (NStatManagerRef, (@convention(block) () -> Void)?) -> Bool
    private typealias NStatManagerDestroyFn = @convention(c) (NStatManagerRef) -> Void
    private typealias NStatSourceSetBlockFn = @convention(c) (NStatSourceRef, @escaping @convention(block) (CFDictionary) -> Void) -> Void
    private typealias NStatSourceSetRemovedFn = @convention(c) (NStatSourceRef, @escaping @convention(block) () -> Void) -> Void

    private struct NStatAPI {
        let handle: UnsafeMutableRawPointer
        let create: NStatManagerCreateFn
        let addAllTCP: NStatManagerAddAllFn
        let addAllUDP: NStatManagerAddAllFn
        let queryAllDescriptions: NStatManagerQueryAllFn
        let queryAllSources: NStatManagerQueryAllFn
        let destroy: NStatManagerDestroyFn
        let setDescriptionBlock: NStatSourceSetBlockFn
        let setCountsBlock: NStatSourceSetBlockFn
        let setRemovedBlock: NStatSourceSetRemovedFn

        static func load() -> NStatAPI? {
            let path = "/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics"
            guard let handle = dlopen(path, RTLD_LAZY) else { return nil }
            func symbol<T>(_ name: String, as type: T.Type) -> T? {
                guard let ptr = dlsym(handle, name) else { return nil }
                return unsafeBitCast(ptr, to: type)
            }
            guard
                let create = symbol("NStatManagerCreate", as: NStatManagerCreateFn.self),
                let addAllTCP = symbol("NStatManagerAddAllTCP", as: NStatManagerAddAllFn.self),
                let addAllUDP = symbol("NStatManagerAddAllUDP", as: NStatManagerAddAllFn.self),
                let queryAllDescriptions = symbol("NStatManagerQueryAllSourcesDescriptions", as: NStatManagerQueryAllFn.self),
                let queryAllSources = symbol("NStatManagerQueryAllSources", as: NStatManagerQueryAllFn.self),
                let destroy = symbol("NStatManagerDestroy", as: NStatManagerDestroyFn.self),
                let setDescriptionBlock = symbol("NStatSourceSetDescriptionBlock", as: NStatSourceSetBlockFn.self),
                let setCountsBlock = symbol("NStatSourceSetCountsBlock", as: NStatSourceSetBlockFn.self),
                let setRemovedBlock = symbol("NStatSourceSetRemovedBlock", as: NStatSourceSetRemovedFn.self)
            else {
                return nil
            }
            return NStatAPI(
                handle: handle,
                create: create,
                addAllTCP: addAllTCP,
                addAllUDP: addAllUDP,
                queryAllDescriptions: queryAllDescriptions,
                queryAllSources: queryAllSources,
                destroy: destroy,
                setDescriptionBlock: setDescriptionBlock,
                setCountsBlock: setCountsBlock,
                setRemovedBlock: setRemovedBlock
            )
        }
    }

    // MARK: - Internal State Structs
    private struct InterfaceCounter {
        var rxBytes: UInt64
        var txBytes: UInt64
    }

    private struct SourceState {
        var pid: pid_t = 0
        var processName: String = ""
        var interfaceName: String = ""
        var lastRx: UInt64 = 0
        var lastTx: UInt64 = 0
        var hasBaseline: Bool = false
    }

    struct RawPidDelta: Sendable {
        var appName: String
        var appPath: String?
        var rxDelta: Int64
        var txDelta: Int64
        var interfaces: Set<String>
    }

    private struct PendingPidTraffic {
        var rawName: String = ""
        var rxDelta: UInt64 = 0
        var txDelta: UInt64 = 0
        var interfaces: Set<String> = []
    }

    private struct SessionAppStats {
        var appPath: String?
        var rxBytes: Int64 = 0
        var txBytes: Int64 = 0
        var interfaces: Set<String> = []
    }

    private let queue = DispatchQueue(label: "com.mihomomonitor.networkspeed", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var isRunning = false

    // sysctl 全局物理网卡基线
    private var previousCounters: [String: InterfaceCounter] = [:]
    private var previousUptimeNs: UInt64?
    private var sessionDownloadBytes: Int64 = 0
    private var sessionUploadBytes: Int64 = 0

    // NStat 按进程采集状态（仅在 self.queue 上访问）
    private var nstatAPI: NStatAPI?
    private var nstatManager: NStatManagerRef?
    private var sources: [UInt: SourceState] = [:]
    private var pendingPidTraffic: [pid_t: PendingPidTraffic] = [:]
    private var pidIdentityCache: [pid_t: (name: String, path: String?)] = [:]
    private var sessionApps: [String: SessionAppStats] = [:]

    private init() {}

    // MARK: - Pure Helpers (Testable)

    /// 仅根据接口名判断是否为物理网络接口（排除 lo/utun/awdl/llw/bridge 等虚拟接口）。
    static func isPhysicalNetworkInterfaceName(_ name: String) -> Bool {
        guard !name.isEmpty else { return false }
        let excludedPrefixes = [
            "lo", "utun", "awdl", "llw", "bridge", "anpi",
            "ap", "gif", "stf", "ipsec", "ppp", "feth", "nan", "XHC"
        ]
        for prefix in excludedPrefixes where name.hasPrefix(prefix) {
            return false
        }
        return name.hasPrefix("en") || name.hasPrefix("pdp_ip")
    }

    /// 判断给定网卡名和标志位是否属于可统计的活跃物理网卡。
    /// 仅保留 UP + RUNNING 且非回环的 en* / pdp_ip* 接口，避免与 Mihomo TUN 重复统计。
    static func isPhysicalNetworkInterface(name: String, flags: Int32) -> Bool {
        guard (flags & IFF_UP) != 0,
              (flags & IFF_RUNNING) != 0,
              (flags & IFF_LOOPBACK) == 0 else {
            return false
        }
        return isPhysicalNetworkInterfaceName(name)
    }

    /// 根据相邻两次 64 位字节计数与时间间隔计算吞吐速率（Bytes/s）。
    /// 对计数器回退（例如网卡重建）及极小时间间隔保护性返回 0。
    static func computeSpeed(currentBytes: UInt64, previousBytes: UInt64, elapsedSeconds: Double) -> Int64 {
        guard currentBytes >= previousBytes, elapsedSeconds > 0.05 else {
            return 0
        }
        let delta = Double(currentBytes - previousBytes)
        return Int64(delta / elapsedSeconds)
    }

    /// 将多个进程/子进程在本周期内的流量增量按 App 名称聚合，并合并所属网卡集合。
    static func aggregateAppDeltas(
        _ deltas: [RawPidDelta],
        elapsedSeconds: Double
    ) -> [String: (appPath: String?, downSpeed: Int64, upSpeed: Int64, rxDelta: Int64, txDelta: Int64, interfaces: Set<String>)] {
        let safeElapsed = elapsedSeconds > 0.05 ? elapsedSeconds : 1.0
        var grouped: [String: (appPath: String?, downSpeed: Int64, upSpeed: Int64, rxDelta: Int64, txDelta: Int64, interfaces: Set<String>)] = [:]

        for entry in deltas {
            let rx = max(Int64(0), entry.rxDelta)
            let tx = max(Int64(0), entry.txDelta)
            let downSpeed = Int64(Double(rx) / safeElapsed)
            let upSpeed = Int64(Double(tx) / safeElapsed)

            if var existing = grouped[entry.appName] {
                if existing.appPath == nil && entry.appPath != nil {
                    existing.appPath = entry.appPath
                }
                existing.downSpeed += downSpeed
                existing.upSpeed += upSpeed
                existing.rxDelta += rx
                existing.txDelta += tx
                existing.interfaces.formUnion(entry.interfaces)
                grouped[entry.appName] = existing
            } else {
                grouped[entry.appName] = (entry.appPath, downSpeed, upSpeed, rx, tx, entry.interfaces)
            }
        }
        return grouped
    }

    /// 将物理接口名映射为简洁的可读说明。
    private static func displayName(for interfaceName: String) -> String {
        if interfaceName == "en0" {
            return "en0 · Wi-Fi"
        } else if interfaceName.hasPrefix("en") {
            return "\(interfaceName) · 以太网"
        } else if interfaceName.hasPrefix("pdp_ip") {
            return "\(interfaceName) · 蜂窝网络"
        } else {
            return interfaceName
        }
    }

    // MARK: - Lifecycle (Lazy Polling)

    /// 启动 0.5 秒周期的物理网卡总速率与 App 级流量采集，为连续滚动波形提供平滑缓冲。
    func start() {
        queue.async { [weak self] in
            guard let self, !self.isRunning else { return }
            self.isRunning = true

            self.startNStatIfNeeded()
            // 立即采集一次建立基线
            self.sampleOnce()

            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
            timer.setEventHandler { [weak self] in
                self?.sampleOnce()
            }
            timer.resume()
            self.timer = timer
        }
    }

    /// 停止采集定时器与内核监听，清空瞬时基线与缓存，保留会话累计供下次打开继续查看。
    func stop() {
        queue.async { [weak self] in
            guard let self, self.isRunning else { return }
            self.isRunning = false
            self.timer?.cancel()
            self.timer = nil
            self.stopNStat()
            self.previousCounters.removeAll(keepingCapacity: true)
            self.previousUptimeNs = nil
            self.pendingPidTraffic.removeAll(keepingCapacity: true)
            self.pidIdentityCache.removeAll(keepingCapacity: true)
        }
    }

    /// 清零会话累计下载/上传字节数与 App 累计列表，并立即推送归零快照。
    func resetSession() {
        queue.async { [weak self] in
            guard let self else { return }
            self.sessionDownloadBytes = 0
            self.sessionUploadBytes = 0
            self.sessionApps.removeAll(keepingCapacity: true)
            self.pendingPidTraffic.removeAll(keepingCapacity: true)

            let current = self.readPhysicalInterfaceCounters()
            self.previousCounters = current
            self.previousUptimeNs = DispatchTime.now().uptimeNanoseconds

            let items = self.buildInterfaceItems(from: current, speeds: [:])
            let snapshot = NetworkSpeedSnapshot(
                downloadSpeed: 0,
                uploadSpeed: 0,
                sessionDownloadBytes: 0,
                sessionUploadBytes: 0,
                primaryInterfaceName: self.pickPrimaryInterface(from: items),
                activeInterfaceNames: items.map(\.name),
                interfaces: items,
                apps: []
            )
            Task { @MainActor in
                AppState.shared.updateNetworkSpeed(snapshot)
            }
        }
    }

    // MARK: - NStatManager Lifecycle

    private func startNStatIfNeeded() {
        guard nstatManager == nil else { return }
        if nstatAPI == nil {
            nstatAPI = NStatAPI.load()
        }
        guard let api = nstatAPI else { return }

        guard let manager = api.create(kCFAllocatorDefault, queue, { [weak self] src, _ in
            guard let self else { return }
            self.attachSourceHandlers(src: src, api: api)
        }) else {
            return
        }

        nstatManager = manager
        _ = api.addAllTCP(manager)
        _ = api.addAllUDP(manager)
        // 首轮立即建立各存量连接基线，避免打开页面瞬间把开机历史字节误算为实时网速
        _ = api.queryAllDescriptions(manager) { [weak self] in
            guard let self, let manager = self.nstatManager, let api = self.nstatAPI else { return }
            _ = api.queryAllSources(manager, nil)
        }
    }

    private func stopNStat() {
        if let manager = nstatManager, let api = nstatAPI {
            api.destroy(manager)
        }
        nstatManager = nil
        sources.removeAll(keepingCapacity: true)
    }

    private func attachSourceHandlers(src: NStatSourceRef, api: NStatAPI) {
        let key = UInt(bitPattern: src)
        sources[key] = SourceState()

        api.setDescriptionBlock(src) { [weak self] dict in
            guard let self else { return }
            self.handleSourceUpdate(key: key, dict: dict as NSDictionary)
        }

        api.setCountsBlock(src) { [weak self] dict in
            guard let self else { return }
            self.handleSourceUpdate(key: key, dict: dict as NSDictionary)
        }

        api.setRemovedBlock(src) { [weak self] in
            self?.sources.removeValue(forKey: key)
        }
    }

    /// 处理内核推送的连接源描述或字节计数，只统计物理网卡并即时累积本周期增量（防止短连接关闭丢失）。
    private func handleSourceUpdate(key: UInt, dict: NSDictionary) {
        var state = sources[key] ?? SourceState()

        if let pidNum = dict["processID"] as? NSNumber {
            state.pid = pidNum.int32Value
        }
        if let name = dict["processName"] as? String, !name.isEmpty {
            state.processName = name
        }
        if let ifNum = dict["interface"] as? NSNumber {
            let ifIndex = ifNum.uint32Value
            if ifIndex > 0 {
                var ifBuf = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                if if_indextoname(ifIndex, &ifBuf) != nil {
                    state.interfaceName = String(cString: ifBuf)
                }
            }
        }

        let rxValue = (dict["rxBytes"] as? NSNumber)?.uint64Value
        let txValue = (dict["txBytes"] as? NSNumber)?.uint64Value
        let isPhysical = Self.isPhysicalNetworkInterfaceName(state.interfaceName)

        if let rx = rxValue, let tx = txValue {
            if state.hasBaseline {
                let rxDelta = rx >= state.lastRx ? rx - state.lastRx : 0
                let txDelta = tx >= state.lastTx ? tx - state.lastTx : 0
                if isPhysical && (rxDelta > 0 || txDelta > 0) {
                    var entry = pendingPidTraffic[state.pid] ?? PendingPidTraffic()
                    if entry.rawName.isEmpty {
                        entry.rawName = state.processName
                    }
                    entry.rxDelta &+= rxDelta
                    entry.txDelta &+= txDelta
                    entry.interfaces.insert(state.interfaceName)
                    pendingPidTraffic[state.pid] = entry
                }
            }
            state.lastRx = rx
            state.lastTx = tx
            state.hasBaseline = true
        }

        sources[key] = state
    }

    // MARK: - Sampling Pipeline

    /// 单次采集：触发内核刷新并读取物理网卡总速率，同时聚合本周期各 App 的实时速率与网卡归属。
    private func sampleOnce() {
        // 触发异步刷新在途连接字节数（回调会写入 pendingPidTraffic）
        if let manager = nstatManager, let api = nstatAPI {
            _ = api.queryAllDescriptions(manager) { [weak self] in
                guard let self, let manager = self.nstatManager, let api = self.nstatAPI else { return }
                _ = api.queryAllSources(manager, nil)
            }
        }

        let nowNs = DispatchTime.now().uptimeNanoseconds
        let currentCounters = readPhysicalInterfaceCounters()

        var elapsedSeconds = 0.0
        if let prevNs = previousUptimeNs, nowNs > prevNs {
            elapsedSeconds = Double(nowNs - prevNs) / 1_000_000_000.0
        }

        var totalDownSpeed: Int64 = 0
        var totalUpSpeed: Int64 = 0
        var speeds: [String: (down: Int64, up: Int64)] = [:]
        let hasBaseline = previousUptimeNs != nil && elapsedSeconds > 0.05

        for (name, counter) in currentCounters {
            if hasBaseline, let prev = previousCounters[name] {
                let downDelta = counter.rxBytes >= prev.rxBytes ? counter.rxBytes - prev.rxBytes : 0
                let upDelta = counter.txBytes >= prev.txBytes ? counter.txBytes - prev.txBytes : 0
                let downSpeed = Self.computeSpeed(currentBytes: counter.rxBytes, previousBytes: prev.rxBytes, elapsedSeconds: elapsedSeconds)
                let upSpeed = Self.computeSpeed(currentBytes: counter.txBytes, previousBytes: prev.txBytes, elapsedSeconds: elapsedSeconds)

                speeds[name] = (downSpeed, upSpeed)
                totalDownSpeed += downSpeed
                totalUpSpeed += upSpeed
                sessionDownloadBytes += Int64(min(downDelta, UInt64(Int64.max)))
                sessionUploadBytes += Int64(min(upDelta, UInt64(Int64.max)))
            } else {
                speeds[name] = (0, 0)
            }
        }

        previousCounters = currentCounters
        previousUptimeNs = nowNs

        // 消费本周期按 PID 缓冲的物理网卡增量，并聚合为 App 维度
        let appItems = consumePendingAppTraffic(elapsedSeconds: hasBaseline ? elapsedSeconds : 1.0)
        let interfaceItems = buildInterfaceItems(from: currentCounters, speeds: speeds)

        let snapshot = NetworkSpeedSnapshot(
            downloadSpeed: totalDownSpeed,
            uploadSpeed: totalUpSpeed,
            sessionDownloadBytes: sessionDownloadBytes,
            sessionUploadBytes: sessionUploadBytes,
            primaryInterfaceName: pickPrimaryInterface(from: interfaceItems),
            activeInterfaceNames: interfaceItems.map(\.name),
            interfaces: interfaceItems,
            apps: appItems
        )

        Task { @MainActor in
            AppState.shared.updateNetworkSpeed(snapshot)
        }
    }

    private func consumePendingAppTraffic(elapsedSeconds: Double) -> [NetworkAppSpeedItem] {
        let batch = pendingPidTraffic
        pendingPidTraffic.removeAll(keepingCapacity: true)

        var runningApps: [pid_t: NSRunningApplication]?
        var rawDeltas: [RawPidDelta] = []
        rawDeltas.reserveCapacity(batch.count)

        for (pid, traffic) in batch {
            if runningApps == nil {
                runningApps = Dictionary(
                    uniqueKeysWithValues: NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) }
                )
            }
            let identity = resolveAppIdentity(pid: pid, fallbackName: traffic.rawName, runningApps: runningApps ?? [:])
            rawDeltas.append(
                RawPidDelta(
                    appName: identity.name,
                    appPath: identity.path,
                    rxDelta: Int64(min(traffic.rxDelta, UInt64(Int64.max))),
                    txDelta: Int64(min(traffic.txDelta, UInt64(Int64.max))),
                    interfaces: traffic.interfaces
                )
            )
        }

        let currentByApp = Self.aggregateAppDeltas(rawDeltas, elapsedSeconds: elapsedSeconds)

        // 更新会话累计 App 字典
        for (appName, delta) in currentByApp {
            var session = sessionApps[appName] ?? SessionAppStats()
            if session.appPath == nil && delta.appPath != nil {
                session.appPath = delta.appPath
            }
            session.rxBytes += delta.rxDelta
            session.txBytes += delta.txDelta
            session.interfaces.formUnion(delta.interfaces)
            sessionApps[appName] = session
        }

        // 生成最终展示列表（按瞬时总速率降序 -> 本次累计字节降序，取前 25 项）
        let items: [NetworkAppSpeedItem] = sessionApps.compactMap { appName, session in
            let current = currentByApp[appName]
            let downSpeed = current?.downSpeed ?? 0
            let upSpeed = current?.upSpeed ?? 0
            guard downSpeed + upSpeed > 0 || session.rxBytes + session.txBytes > 0 else { return nil }
            let sortedIfaces = session.interfaces.sorted { lhs, rhs in
                if lhs == "en0" { return true }
                if rhs == "en0" { return false }
                return lhs < rhs
            }
            return NetworkAppSpeedItem(
                appName: appName,
                appPath: session.appPath,
                downloadSpeed: downSpeed,
                uploadSpeed: upSpeed,
                sessionDownloadBytes: session.rxBytes,
                sessionUploadBytes: session.txBytes,
                interfaces: sortedIfaces
            )
        }

        return Array(
            items.sorted { lhs, rhs in
                if lhs.totalSpeed != rhs.totalSpeed {
                    return lhs.totalSpeed > rhs.totalSpeed
                }
                if lhs.sessionTotalBytes != rhs.sessionTotalBytes {
                    return lhs.sessionTotalBytes > rhs.sessionTotalBytes
                }
                return lhs.appName < rhs.appName
            }
            .prefix(25)
        )
    }

    // MARK: - App Identity Resolution (Consistent with SystemMetricsCollector)

    private func resolveAppIdentity(
        pid: pid_t,
        fallbackName: String,
        runningApps: [pid_t: NSRunningApplication]
    ) -> (name: String, path: String?) {
        if let cached = pidIdentityCache[pid] {
            return cached
        }

        var fullPath: String?
        if pid > 0 {
            var pathBuf = [CChar](repeating: 0, count: 4096)
            if proc_pidpath(pid, &pathBuf, 4096) > 0 {
                fullPath = String(cString: pathBuf)
            }
        }

        let targetPath = fullPath ?? runningApps[pid]?.bundleURL?.path
        let resolved: (name: String, path: String?)

        if let path = targetPath, let range = path.range(of: ".app", options: .caseInsensitive) {
            let bundleSubPath = String(path[..<range.upperBound])
            let bundleName = ((bundleSubPath as NSString).lastPathComponent as NSString).deletingPathExtension
            if !bundleName.isEmpty {
                let friendlyName = (bundleName == "WeChat" || bundleName == "WeChatAppEx") ? "微信" : bundleName
                resolved = (friendlyName, bundleSubPath)
            } else {
                resolved = (cleanProcessName(fallbackName.isEmpty ? "PID \(pid)" : fallbackName), bundleSubPath)
            }
        } else if let app = runningApps[pid], let name = app.localizedName, !name.isEmpty {
            resolved = (cleanProcessName(name), app.bundleURL?.path)
        } else if let path = fullPath {
            let last = (path as NSString).lastPathComponent
            resolved = (cleanProcessName(last.isEmpty ? "PID \(pid)" : last), path)
        } else if pid > 0 {
            var nameBuf = [CChar](repeating: 0, count: 256)
            if proc_name(pid, &nameBuf, 256) > 0 {
                let raw = String(cString: nameBuf)
                resolved = (cleanProcessName(raw.isEmpty ? (fallbackName.isEmpty ? "PID \(pid)" : fallbackName) : raw), nil)
            } else {
                resolved = (cleanProcessName(fallbackName.isEmpty ? "系统 / 内核" : fallbackName), nil)
            }
        } else {
            resolved = (cleanProcessName(fallbackName.isEmpty ? "系统 / 内核" : fallbackName), nil)
        }

        if pid > 0 {
            if pidIdentityCache.count > 512 {
                pidIdentityCache.removeAll(keepingCapacity: true)
            }
            pidIdentityCache[pid] = resolved
        }
        return resolved
    }

    private func cleanProcessName(_ raw: String) -> String {
        var name = raw
        let suffixes = [
            " Helper (Renderer)", " Helper (GPU)", " Helper (Plugin)",
            " Helper (Aperitif)", " Helper (Networking)", " Helper"
        ]
        for suffix in suffixes where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
            break
        }
        if name == "WeChatAppEx" { return "微信" }
        return name.isEmpty ? "系统 / 其他" : name
    }

    // MARK: - Interface Helpers

    private func pickPrimaryInterface(from items: [NetworkInterfaceItem]) -> String {
        guard !items.isEmpty else { return "—" }
        if let active = items.first(where: { $0.downloadSpeed + $0.uploadSpeed > 0 }) {
            return active.name
        }
        if items.contains(where: { $0.name == "en0" }) {
            return "en0"
        }
        return items[0].name
    }

    private func buildInterfaceItems(
        from counters: [String: InterfaceCounter],
        speeds: [String: (down: Int64, up: Int64)]
    ) -> [NetworkInterfaceItem] {
        let items = counters.map { name, counter -> NetworkInterfaceItem in
            let rate = speeds[name] ?? (0, 0)
            return NetworkInterfaceItem(
                name: name,
                displayName: Self.displayName(for: name),
                downloadSpeed: rate.down,
                uploadSpeed: rate.up,
                totalReceivedBytes: counter.rxBytes,
                totalSentBytes: counter.txBytes
            )
        }

        return items.sorted { lhs, rhs in
            let lhsSpeed = lhs.downloadSpeed + lhs.uploadSpeed
            let rhsSpeed = rhs.downloadSpeed + rhs.uploadSpeed
            if lhsSpeed != rhsSpeed {
                return lhsSpeed > rhsSpeed
            }
            if lhs.name == "en0" { return true }
            if rhs.name == "en0" { return false }
            let lhsTotal = lhs.totalReceivedBytes &+ lhs.totalSentBytes
            let rhsTotal = rhs.totalReceivedBytes &+ rhs.totalSentBytes
            if lhsTotal != rhsTotal {
                return lhsTotal > rhsTotal
            }
            return lhs.name < rhs.name
        }
    }

    /// 通过原生 sysctl NET_RT_IFLIST2 读取所有活跃物理网卡的 64 位收发字节数。
    private func readPhysicalInterfaceCounters() -> [String: InterfaceCounter] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var bufferLength: Int = 0

        guard sysctl(&mib, UInt32(mib.count), nil, &bufferLength, nil, 0) == 0, bufferLength > 0 else {
            return [:]
        }

        var buffer = [UInt8](repeating: 0, count: bufferLength)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &bufferLength, nil, 0) == 0 else {
            return [:]
        }

        var result: [String: InterfaceCounter] = [:]
        var nameBuffer = [CChar](repeating: 0, count: Int(IF_NAMESIZE))

        buffer.withUnsafeBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress else { return }
            var offset = 0
            let headerSize = MemoryLayout<if_msghdr2>.size

            while offset + MemoryLayout<if_msghdr>.size <= bufferLength {
                let genericHeader = baseAddress.advanced(by: offset).assumingMemoryBound(to: if_msghdr.self).pointee
                let msgLength = Int(genericHeader.ifm_msglen)
                guard msgLength > 0, offset + msgLength <= bufferLength else {
                    break
                }

                if genericHeader.ifm_type == UInt8(RTM_IFINFO2), offset + headerSize <= bufferLength {
                    let msg2 = baseAddress.advanced(by: offset).assumingMemoryBound(to: if_msghdr2.self).pointee
                    if if_indextoname(UInt32(msg2.ifm_index), &nameBuffer) != nil {
                        let name = String(cString: nameBuffer)
                        if Self.isPhysicalNetworkInterface(name: name, flags: msg2.ifm_flags) {
                            result[name] = InterfaceCounter(
                                rxBytes: msg2.ifm_data.ifi_ibytes,
                                txBytes: msg2.ifm_data.ifi_obytes
                            )
                        }
                    }
                }

                offset += msgLength
            }
        }

        return result
    }
}
