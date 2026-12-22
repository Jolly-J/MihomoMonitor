//
//  AppState.swift
//  MihomoMonitor
//
//  [架构层级] App / 根状态聚合层
//  [核心职责] 全局顶层工作模式管理（代理流量 / 本机网速 / 系统监控），按面板可见性与当前模式惰性启停各模块采样，并为底层服务提供统一分发入口。
//  [关键类型] AppState（全局 ObservableObject 单例）
//  [依赖关系] 依赖 MainViewMode、TrafficViewModel、NetworkSpeedViewModel、SystemMonitorViewModel；被 ContentView 及底层服务回调引用。
//  [并发安全] 标记为 @MainActor，保证所有状态发布均在主线程执行。
//

import Foundation
import Combine
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()
    
    // MARK: - Top-level Mode Switcher
    @Published var mainMode: MainViewMode = .proxy {
        didSet { updateVisibility() }
    }

    // 面板生命周期和模式共同决定展示查询/本机网速/系统采集，代理流量采集始终独立运行。
    private var isPanelVisible = false

    /// 由菜单栏面板控制器的真实展开/收起事件驱动。
    func setPanelVisible(_ visible: Bool) {
        isPanelVisible = visible
        updateVisibility()
    }

    private func updateVisibility() {
        TrafficViewModel.shared.setVisible(isPanelVisible && mainMode == .proxy)
        if isPanelVisible && mainMode == .network {
            NetworkSpeedViewModel.shared.start()
        } else {
            NetworkSpeedViewModel.shared.stop()
        }
        if isPanelVisible && mainMode == .system {
            SystemMonitorViewModel.shared.start()
        } else {
            SystemMonitorViewModel.shared.stop()
        }
    }

    private init() {}
    
    // MARK: - Proxy Traffic Delegate (Backward Compatibility)
    func update(
        isConnected: Bool,
        proxySpeedDown: Int64,
        proxySpeedUp: Int64,
        activeConns: [ActiveConnItem],
        connectionError: String? = nil
    ) {
        TrafficViewModel.shared.update(
            isConnected: isConnected,
            proxySpeedDown: proxySpeedDown,
            proxySpeedUp: proxySpeedUp,
            activeConns: activeConns,
            connectionError: connectionError
        )
    }
    
    func refreshStats() {
        TrafficViewModel.shared.refreshStats()
    }
    
    // MARK: - Physical Network Speed Delegate
    func updateNetworkSpeed(_ snapshot: NetworkSpeedSnapshot) {
        NetworkSpeedViewModel.shared.update(snapshot)
    }
    
    // MARK: - System Metrics Delegate (Backward Compatibility)
    func updateSystemMetrics(
        global: SystemGlobalMetrics,
        topCpu: [SystemProcessItem],
        topMemory: [SystemProcessItem]
    ) {
        SystemMonitorViewModel.shared.updateMetrics(
            global: global,
            topCpu: topCpu,
            topMemory: topMemory
        )
    }
}
