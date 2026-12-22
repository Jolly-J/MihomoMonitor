//
//  AppDelegate.swift
//  MihomoMonitor
//
//  [架构层级] App / 系统生命周期管理
//  [核心职责] 实现 NSApplicationDelegate，配置状态栏 Accessory 模式，初始化自定义跨菜单栏面板控制器并引导后台采集服务启停与退出清理。
//  [关键类型] AppDelegate
//  [依赖关系] 依赖 MenuBarPanelController、TrafficTracker、SystemNetworkMonitor、SystemMetricsCollector
//  [并发安全] 由 macOS 系统主线程调用应用生命周期回调。
//

import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 应用启动完成回调：设置应用为轻量级菜单栏辅助应用（无 Dock 图标），初始化跨菜单栏窗口并启动代理流量监控后台调度
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)
        MenuBarPanelController.shared.setup()
        Task { await TrafficTracker.shared.start() }
    }
    
    /// 使用异步退出协议，等待已观察流量落盘；写入失败时取消退出并明确告知原因。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        SystemNetworkMonitor.shared.stop()
        SystemMetricsCollector.shared.stop()
        Task { @MainActor in
            let saved = await TrafficTracker.shared.stop()
            if !saved {
                let alert = NSAlert()
                alert.messageText = "流量检查点未能保存，已取消退出"
                alert.informativeText = TrafficViewModel.shared.persistenceError ?? "请检查数据库权限或可用磁盘空间后重试。"
                alert.runModal()
                await TrafficTracker.shared.start()
            }
            sender.reply(toApplicationShouldTerminate: saved)
        }
        return .terminateLater
    }
}
