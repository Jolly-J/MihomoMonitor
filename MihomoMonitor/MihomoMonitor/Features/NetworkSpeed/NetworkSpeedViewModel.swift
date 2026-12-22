//
//  NetworkSpeedViewModel.swift
//  MihomoMonitor
//
//  [架构层级] Feature / NetworkSpeed / 业务状态机
//  [核心职责] 双轨解耦维护本机物理网卡数据：波形历史每 0.5s 实时入队保障 60fps 连续滚动，数字与 App 排行采用 1.0s 节流 + EMA 平滑 + 三层稳态迟滞（10 KB/s 活跃门槛 / 2s 重排冷却 / 20% 换位迟滞），彻底消除数字重影跳动与小包抖动乱窜。
//  [关键类型] NetworkSpeedViewModel（ObservableObject 单例）
//  [依赖关系] 依赖 SystemNetworkMonitor、NetworkSpeedModels；驱动 NetworkSpeedView 渲染。
//  [并发安全] 标记为 @MainActor，所有状态更新均在主线程执行。
//

import Foundation
import SwiftUI
import Combine

@MainActor
final class NetworkSpeedViewModel: ObservableObject {
    static let shared = NetworkSpeedViewModel()

    /// 0.5s 采样间隔下保留 68 个点（约 30s 可视窗口 + 左右连续滚动缓冲）。
    static let maxHistoryCount = 68
    /// 峰值统计窗口点数（约 30s）。
    static let peakWindowCount = 60

    // MARK: - Smoothing & Stability Constants
    static let displayUpdateInterval: TimeInterval = 1.0
    static let reorderInterval: TimeInterval = 2.0
    static let noiseFloorBytesPerSec: Int64 = 512
    static let activeSpeedThreshold: Int64 = 10 * 1024       // 10 KB/s 以上才按实时速率上浮抢位
    static let hysteresisRatio: Double = 1.20                // 换位需超过前项 20%
    static let hysteresisMinSpeedDelta: Int64 = 15 * 1024    // 活跃区最小换位速率差 15 KB/s
    static let hysteresisSessionRatio: Double = 1.15         // 低速区累计流量换位需超过 15%
    static let hysteresisMinSessionDelta: Int64 = 256 * 1024 // 低速区最小换位累计差 256 KB

    private let globalAlpha: Double = 0.45
    private let appAlpha: Double = 0.35

    /// 原始最新快照（供需要底层信息的场景参考）。
    @Published private(set) var snapshot = NetworkSpeedSnapshot()
    /// 60fps 波形图专用原始高频序列（每 0.5s 立即追加）。
    @Published private(set) var history: [NetworkSpeedSamplePoint] = []

    /// 平滑并经 1.0s 节流后的 UI 展示速率（消除连环翻牌重影）。
    @Published private(set) var displayDownloadSpeed: Int64 = 0
    @Published private(set) var displayUploadSpeed: Int64 = 0
    /// 经 EMA 平滑、2s 重排冷却与 20% 迟滞稳定的 App 列表。
    @Published private(set) var displayApps: [NetworkAppSpeedItem] = []

    // EMA 与稳态排序内部状态
    private var hasReceivedSample = false
    private var emaDown: Double = 0
    private var emaUp: Double = 0
    private var emaAppSpeed: [String: (down: Double, up: Double)] = [:]
    private var lastDisplayTick: Date = .distantPast
    private var lastReorderTime: Date = .distantPast
    private var stableAppOrder: [String] = []

    /// 波形图纵轴参考峰值速率（取最近 60 个采样点，下限 1024 B/s 避免除以 0）。
    var peakSpeed: Int64 {
        let window = history.suffix(Self.peakWindowCount)
        let maxPoint = window.reduce(Int64(0)) { current, point in
            max(current, max(point.downloadSpeed, point.uploadSpeed))
        }
        return max(1024, maxPoint)
    }

    private init() {}

    /// 启动底层物理网卡采样。
    func start() {
        SystemNetworkMonitor.shared.start()
    }

    /// 暂停底层物理网卡采样。
    func stop() {
        SystemNetworkMonitor.shared.stop()
    }

    /// 重置本次会话累计上下行流量、波形历史与平滑/稳态排序状态。
    func resetSession() {
        history.removeAll(keepingCapacity: true)
        hasReceivedSample = false
        emaDown = 0
        emaUp = 0
        emaAppSpeed.removeAll(keepingCapacity: true)
        stableAppOrder.removeAll(keepingCapacity: true)
        lastDisplayTick = .distantPast
        lastReorderTime = .distantPast
        displayDownloadSpeed = 0
        displayUploadSpeed = 0
        displayApps = []
        SystemNetworkMonitor.shared.resetSession()
    }

    /// 接收后台 0.5s 采样结果：立即喂给 60fps 波形队列，按 EMA + 1.0s 节流 + 迟滞规则更新展示数字与列表。
    func update(_ newSnapshot: NetworkSpeedSnapshot, at now: Date = Date()) {
        snapshot = newSnapshot

        // 轨 1：波形图始终使用 0.5s 原始实时点，保证 60fps 滚动零延迟
        history.append(
            NetworkSpeedSamplePoint(
                timestamp: now,
                downloadSpeed: newSnapshot.downloadSpeed,
                uploadSpeed: newSnapshot.uploadSpeed
            )
        )
        if history.count > Self.maxHistoryCount {
            history.removeFirst(history.count - Self.maxHistoryCount)
        }

        // 持续用每拍样本更新 EMA（保证平滑响应不丢失中间脉冲）
        if !hasReceivedSample {
            hasReceivedSample = true
            emaDown = Double(newSnapshot.downloadSpeed)
            emaUp = Double(newSnapshot.uploadSpeed)
        } else {
            emaDown = globalAlpha * Double(newSnapshot.downloadSpeed) + (1.0 - globalAlpha) * emaDown
            emaUp = globalAlpha * Double(newSnapshot.uploadSpeed) + (1.0 - globalAlpha) * emaUp
        }

        var seenApps = Set<String>()
        for app in newSnapshot.apps {
            seenApps.insert(app.appName)
            if let prev = emaAppSpeed[app.appName] {
                emaAppSpeed[app.appName] = (
                    down: appAlpha * Double(app.downloadSpeed) + (1.0 - appAlpha) * prev.down,
                    up: appAlpha * Double(app.uploadSpeed) + (1.0 - appAlpha) * prev.up
                )
            } else {
                emaAppSpeed[app.appName] = (Double(app.downloadSpeed), Double(app.uploadSpeed))
            }
        }
        // 已不在列表中的 App 衰减其平滑速率，防止重新出现时残留旧峰值
        for key in emaAppSpeed.keys where !seenApps.contains(key) {
            if let prev = emaAppSpeed[key] {
                emaAppSpeed[key] = (prev.down * (1.0 - appAlpha), prev.up * (1.0 - appAlpha))
            }
        }

        // 轨 2：每 1.0s 才向 UI 发布一次平滑数字与列表（首次立即发布避免空白）
        guard lastDisplayTick == .distantPast || now.timeIntervalSince(lastDisplayTick) >= Self.displayUpdateInterval else {
            return
        }
        lastDisplayTick = now

        let smoothDown = Int64(emaDown) < Self.noiseFloorBytesPerSec ? 0 : Int64(emaDown)
        let smoothUp = Int64(emaUp) < Self.noiseFloorBytesPerSec ? 0 : Int64(emaUp)
        displayDownloadSpeed = smoothDown
        displayUploadSpeed = smoothUp

        // 构建带平滑速率的展示条目
        let smoothedItems: [NetworkAppSpeedItem] = newSnapshot.apps.map { item in
            let ema = emaAppSpeed[item.appName] ?? (Double(item.downloadSpeed), Double(item.uploadSpeed))
            let down = Int64(ema.down) < Self.noiseFloorBytesPerSec ? 0 : Int64(ema.down)
            let up = Int64(ema.up) < Self.noiseFloorBytesPerSec ? 0 : Int64(ema.up)
            return NetworkAppSpeedItem(
                appName: item.appName,
                appPath: item.appPath,
                downloadSpeed: down,
                uploadSpeed: up,
                sessionDownloadBytes: item.sessionDownloadBytes,
                sessionUploadBytes: item.sessionUploadBytes,
                interfaces: item.interfaces
            )
        }

        let itemByID = Dictionary(uniqueKeysWithValues: smoothedItems.map { ($0.id, $0) })

        // 每 2.0s 才允许重排一次顺序；其余时刻保持行序原地更新数字与进度条
        if lastReorderTime == .distantPast || now.timeIntervalSince(lastReorderTime) >= Self.reorderInterval {
            stableAppOrder = Self.computeStableOrder(
                items: smoothedItems,
                previousOrder: stableAppOrder
            )
            lastReorderTime = now
        } else {
            // 保留已有顺序并剔除消失项，新出现的项追加到末尾等待下次重排
            var merged = stableAppOrder.filter { itemByID[$0] != nil }
            let existing = Set(merged)
            for item in smoothedItems where !existing.contains(item.id) {
                merged.append(item.id)
            }
            stableAppOrder = merged
        }

        displayApps = stableAppOrder.compactMap { itemByID[$0] }
    }

    // MARK: - Stable Hysteresis Ordering (Testable)

    /// 三层稳态排序：
    /// 1. 仅平滑总速率 >= 10 KB/s 的显著活跃 App 进入第 1 梯队（避免几 KB/s 心跳包抢位）；
    /// 2. 低于 10 KB/s 的低速/空闲 App 进入第 2 梯队，稳稳按累计流量排序；
    /// 3. 相邻元素沿用旧序进行迟滞冒泡（活跃区需 > 1.20x 且差 > 15 KB/s，低速区需 > 1.15x 且差 > 256 KB 才换位）。
    static func computeStableOrder(
        items: [NetworkAppSpeedItem],
        previousOrder: [String]
    ) -> [String] {
        guard items.count > 1 else { return items.map(\.id) }

        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let prevIndex = Dictionary(uniqueKeysWithValues: previousOrder.enumerated().map { ($0.element, $0.offset) })

        func isActive(_ item: NetworkAppSpeedItem) -> Bool {
            item.totalSpeed >= activeSpeedThreshold
        }

        // 先按旧序排列已有元素，新元素按理想分数排在各自梯队末尾
        var ordered = items.sorted { lhs, rhs in
            let la = isActive(lhs)
            let ra = isActive(rhs)
            if la != ra { return la }

            let li = prevIndex[lhs.id]
            let ri = prevIndex[rhs.id]
            switch (li, ri) {
            case let (l?, r?):
                return l < r
            case (.some, nil):
                return true
            case (nil, .some):
                return false
            case (nil, nil):
                if la {
                    return lhs.totalSpeed != rhs.totalSpeed
                        ? lhs.totalSpeed > rhs.totalSpeed
                        : lhs.sessionTotalBytes > rhs.sessionTotalBytes
                }
                return lhs.sessionTotalBytes != rhs.sessionTotalBytes
                    ? lhs.sessionTotalBytes > rhs.sessionTotalBytes
                    : lhs.appName < rhs.appName
            }
        }.map(\.id)

        // 判断排在后面的 candidate 是否足够显著地超越前面的 leader
        func shouldSwap(leader: NetworkAppSpeedItem, candidate: NetworkAppSpeedItem) -> Bool {
            let leaderActive = isActive(leader)
            let candActive = isActive(candidate)
            if leaderActive != candActive {
                return candActive
            }
            if leaderActive {
                let speedDelta = candidate.totalSpeed - leader.totalSpeed
                return speedDelta > hysteresisMinSpeedDelta
                    && Double(candidate.totalSpeed) > Double(leader.totalSpeed) * hysteresisRatio
            } else {
                let bytesDelta = candidate.sessionTotalBytes - leader.sessionTotalBytes
                return bytesDelta > hysteresisMinSessionDelta
                    && Double(candidate.sessionTotalBytes) > Double(leader.sessionTotalBytes) * hysteresisSessionRatio
            }
        }

        // 稳定插入冒泡（只在满足迟滞门槛时交换相邻位置，首次无旧序时按理想分严格排序）
        if previousOrder.isEmpty {
            ordered = items.sorted { lhs, rhs in
                let la = isActive(lhs)
                let ra = isActive(rhs)
                if la != ra { return la }
                if la {
                    return lhs.totalSpeed != rhs.totalSpeed
                        ? lhs.totalSpeed > rhs.totalSpeed
                        : lhs.sessionTotalBytes > rhs.sessionTotalBytes
                }
                return lhs.sessionTotalBytes != rhs.sessionTotalBytes
                    ? lhs.sessionTotalBytes > rhs.sessionTotalBytes
                    : lhs.appName < rhs.appName
            }.map(\.id)
        } else {
            for i in 1..<ordered.count {
                var j = i
                while j > 0,
                      let leader = byID[ordered[j - 1]],
                      let candidate = byID[ordered[j]],
                      shouldSwap(leader: leader, candidate: candidate) {
                    ordered.swapAt(j - 1, j)
                    j -= 1
                }
            }
        }

        return ordered
    }
}
