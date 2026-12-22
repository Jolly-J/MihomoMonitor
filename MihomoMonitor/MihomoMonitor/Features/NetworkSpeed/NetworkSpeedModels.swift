//
//  NetworkSpeedModels.swift
//  MihomoMonitor
//
//  [架构层级] Feature / NetworkSpeed / 领域模型
//  [核心职责] 定义本机物理网卡（非代理）实时网速监控的领域模型，包含按 App 聚合的实时网速/会话累计项、单网卡快照、波形图采样点及汇总快照。
//  [关键类型] NetworkAppSpeedItem, NetworkInterfaceItem, NetworkSpeedSamplePoint, NetworkSpeedSnapshot
//  [依赖关系] 依赖 Foundation；被 SystemNetworkMonitor、NetworkSpeedViewModel 及网速视图引用。
//  [并发安全] 纯值类型，符合 Sendable 规范，可跨线程安全传递。
//

import Foundation

// MARK: - Per-App Physical Network Speed Item
struct NetworkAppSpeedItem: Identifiable, Sendable, Equatable {
    var id: String { appName }
    let appName: String
    let appPath: String?
    let downloadSpeed: Int64         // 当前实时下行速率（Bytes/s）
    let uploadSpeed: Int64           // 当前实时上行速率（Bytes/s）
    let sessionDownloadBytes: Int64  // 本次统计累计下行字节
    let sessionUploadBytes: Int64    // 本次统计累计上行字节
    let interfaces: [String]         // 使用到的活跃物理网卡（如 ["en0"]）

    var totalSpeed: Int64 { downloadSpeed + uploadSpeed }
    var sessionTotalBytes: Int64 { sessionDownloadBytes + sessionUploadBytes }
    var primaryInterface: String { interfaces.first ?? "—" }
}

// MARK: - Physical Network Interface Item
struct NetworkInterfaceItem: Identifiable, Sendable, Equatable {
    var id: String { name }
    let name: String
    let displayName: String
    let downloadSpeed: Int64         // 当前实时下行速率（Bytes/s）
    let uploadSpeed: Int64           // 当前实时上行速率（Bytes/s）
    let totalReceivedBytes: UInt64   // 网卡自启动以来累计接收字节
    let totalSentBytes: UInt64       // 网卡自启动以来累计发送字节
}

// MARK: - Sparkline Sample Point
struct NetworkSpeedSamplePoint: Identifiable, Sendable, Equatable {
    let id: UUID
    let timestamp: Date
    let downloadSpeed: Int64
    let uploadSpeed: Int64

    init(id: UUID = UUID(), timestamp: Date = Date(), downloadSpeed: Int64, uploadSpeed: Int64) {
        self.id = id
        self.timestamp = timestamp
        self.downloadSpeed = downloadSpeed
        self.uploadSpeed = uploadSpeed
    }
}

// MARK: - Global Physical Network Speed Snapshot
struct NetworkSpeedSnapshot: Sendable, Equatable {
    var downloadSpeed: Int64 = 0
    var uploadSpeed: Int64 = 0
    var sessionDownloadBytes: Int64 = 0
    var sessionUploadBytes: Int64 = 0
    var primaryInterfaceName: String = "—"
    var activeInterfaceNames: [String] = []
    var interfaces: [NetworkInterfaceItem] = []
    var apps: [NetworkAppSpeedItem] = []
}
