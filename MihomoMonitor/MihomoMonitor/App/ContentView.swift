//
//  ContentView.swift
//  MihomoMonitor
//
//  [架构层级] App / 主面板容器视图
//  [核心职责] 应用主窗口顶级容器，渲染 Dot 风格头部（为跨菜单栏 Hero 头像留白、错峰淡入玻璃胶囊标题与右上角快捷按钮）、顶部三模式切换器（代理流量 / 本机网速 / 系统监控），承载各 Feature 视图以及底部状态栏与退出控制。
//  [关键类型] ContentView
//  [依赖关系] 依赖 AppState、TrafficViewModel、NetworkSpeedViewModel、SystemMonitorViewModel 及各 Feature 视图
//  [并发安全] SwiftUI 视图运行于主线程环境。
//

import SwiftUI
import AppKit

@MainActor
struct ContentView: View {
    let showHeaderDetails: Bool
    let onCloseRequest: () -> Void

    @ObservedObject var appState = AppState.shared
    @ObservedObject var trafficVM = TrafficViewModel.shared
    @ObservedObject var networkVM = NetworkSpeedViewModel.shared
    @ObservedObject var systemVM = SystemMonitorViewModel.shared

    @Namespace private var modeAnimation
    @Namespace private var trafficTabAnimation
    @Namespace private var trafficRangeAnimation
    @Namespace private var systemSubTabAnimation

    init(showHeaderDetails: Bool = true, onCloseRequest: @escaping () -> Void = {}) {
        self.showHeaderDetails = showHeaderDetails
        self.onCloseRequest = onCloseRequest
    }

    var body: some View {
        VStack(spacing: 0) {
            // MARK: - 0. Dot Style Header (Hero Avatar Landing + Staggered Capsule)
            dotHeaderSection
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)

            // MARK: - 1. Top Mode Switcher (Proxy / Network / System)
            modeSwitchSection
                .padding(.horizontal, 12)
                .padding(.bottom, 8)

            // MARK: - 2. Active Feature Content
            switch appState.mainMode {
            case .proxy:
                TrafficDashboardView(
                    isConnected: trafficVM.isConnected,
                    allTimeDownload: trafficVM.allTimeProxyDownload,
                    allTimeUpload: trafficVM.allTimeProxyUpload,
                    downloadSpeed: trafficVM.proxyDownloadSpeed,
                    uploadSpeed: trafficVM.proxyUploadSpeed,
                    rangeDownload: trafficVM.rangeProxyDownload,
                    rangeUpload: trafficVM.rangeProxyUpload,
                    rangeLabel: trafficVM.rangeSummaryLabel,
                    statusDetail: trafficVM.statusDetail
                )
                .padding(.horizontal, 12)
                .padding(.top, 2)

                TrafficNavigationView(
                    selectedTab: $trafficVM.selectedTab,
                    selectedTimeRange: $trafficVM.selectedTimeRange,
                    domainSearchText: $trafficVM.domainSearchText,
                    tabAnimation: trafficTabAnimation,
                    rangeAnimation: trafficRangeAnimation
                )
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 6)

                proxyContentSection
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .network:
                NetworkSpeedView(
                    snapshot: networkVM.snapshot,
                    displayDownloadSpeed: networkVM.displayDownloadSpeed,
                    displayUploadSpeed: networkVM.displayUploadSpeed,
                    displayApps: networkVM.displayApps,
                    history: networkVM.history,
                    peakSpeed: networkVM.peakSpeed,
                    isProxyConnected: trafficVM.isConnected,
                    proxyDownloadSpeed: trafficVM.proxyDownloadSpeed,
                    proxyUploadSpeed: trafficVM.proxyUploadSpeed,
                    onResetSession: { networkVM.resetSession() }
                )
                .padding(.horizontal, 12)
                .padding(.top, 2)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            case .system:
                SystemDashboardView(metrics: systemVM.systemMetrics)
                    .padding(.horizontal, 12)
                    .padding(.top, 2)

                SystemNavigationView(
                    selectedSubTab: $systemVM.selectedSubTab,
                    subTabAnimation: systemSubTabAnimation
                )
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 6)

                systemContentSection
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider()
                .opacity(0.28)
                .padding(.horizontal, 12)

            // MARK: - 3. Minimal Translucent Footer
            footerSection
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Dot Header Section
    private var dotHeaderSection: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 5) {
                // 为 DotPanelContainerView 中的 46pt 动态液态猫精灵及脉冲光环预留舒展空间
                Spacer()
                    .frame(height: 48)

                // 错峰淡入的玻璃胶囊名称标签
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusIndicatorColor)
                        .frame(width: 6, height: 6)
                        .shadow(color: statusIndicatorColor.opacity(0.6), radius: 2.5)
                    Text("MihomoMonitor")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 3.5)
                .glassEffect(.regular, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6)
                )
                .opacity(showHeaderDetails ? 1.0 : 0.0)
                .offset(y: showHeaderDetails ? 0 : -4)
                .animation(
                    showHeaderDetails
                        ? .easeOut(duration: 0.22)
                        : .easeIn(duration: 0.09),
                    value: showHeaderDetails
                )
            }
            .frame(maxWidth: .infinity)

            HStack {
                Spacer()
                Button {
                    handleQuickAction()
                } label: {
                    Image(systemName: quickActionIcon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.85))
                        .frame(width: 28, height: 28)
                        .glassEffect(.regular, in: Circle())
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6)
                        )
                }
                .buttonStyle(.plain)
                .help(quickActionHelp)
                .opacity(showHeaderDetails ? 1.0 : 0.0)
                .animation(
                    showHeaderDetails
                        ? .easeOut(duration: 0.22)
                        : .easeIn(duration: 0.09),
                    value: showHeaderDetails
                )
            }
        }
        .frame(height: 80)
    }

    private var statusIndicatorColor: Color {
        switch appState.mainMode {
        case .proxy:
            return trafficVM.isConnected ? .green : .red
        case .network, .system:
            return .green
        }
    }

    private var quickActionIcon: String {
        switch appState.mainMode {
        case .proxy: return "arrow.clockwise"
        case .network: return "arrow.counterclockwise"
        case .system: return "xmark"
        }
    }

    private var quickActionHelp: String {
        switch appState.mainMode {
        case .proxy: return "刷新代理统计"
        case .network: return "重置会话累计与波形"
        case .system: return "收起面板"
        }
    }

    private func handleQuickAction() {
        switch appState.mainMode {
        case .proxy:
            trafficVM.refreshStats()
        case .network:
            networkVM.resetSession()
        case .system:
            onCloseRequest()
        }
    }

    // MARK: - Top Mode Switcher (3-way Glass Capsule)
    private var modeSwitchSection: some View {
        HStack(spacing: 3) {
            ForEach(MainViewMode.allCases) { mode in
                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                        appState.mainMode = mode
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: mode.iconName)
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(mode.rawValue)
                            .font(.system(size: 11, weight: appState.mainMode == mode ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
                    .background {
                        if appState.mainMode == mode {
                            Capsule()
                                .fill(Color.accentColor.opacity(0.92))
                                .matchedGeometryEffect(id: "mainModePill", in: modeAnimation)
                                .shadow(color: Color.accentColor.opacity(0.28), radius: 4, y: 1.5)
                        }
                    }
                    .contentShape(Rectangle())
                    .foregroundStyle(appState.mainMode == mode ? .white : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .frame(height: 34)
        .background(
            Capsule()
                .fill(Color.primary.opacity(0.06))
                .overlay(
                    Capsule()
                        .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.6)
                )
        )
    }

    // MARK: - Proxy Content Section
    @ViewBuilder
    private var proxyContentSection: some View {
        switch trafficVM.selectedTab {
        case .apps:
            if trafficVM.topApps.isEmpty {
                emptyState(title: "暂无代理流量", subtitle: "开启科学上网或有软件走代理时自动记录")
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 6) {
                        ForEach(trafficVM.topApps) { item in
                            AppTrafficRow(item: item)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                }
            }
        case .domains:
            let list = trafficVM.topDomains
            if list.isEmpty {
                emptyState(title: "无匹配域名记录", subtitle: "通过代理访问的网站将自动聚合在此")
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 6) {
                        ForEach(list) { item in
                            DomainTrafficRow(item: item)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                }
            }
        case .proxies:
            if trafficVM.topProxies.isEmpty {
                emptyState(title: "暂无节点数据", subtitle: "经由机场节点的流量将在此汇系统计")
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 6) {
                        ForEach(trafficVM.topProxies) { item in
                            ProxyTrafficRow(item: item)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                }
            }
        case .active:
            if trafficVM.activeConnections.isEmpty {
                emptyState(title: "暂无活跃代理连接", subtitle: "当前没有通过代理节点传输的活跃长连接")
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 6) {
                        ForEach(trafficVM.activeConnections) { item in
                            ActiveConnectionRow(item: item)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - System Content Section
    @ViewBuilder
    private var systemContentSection: some View {
        let list = systemVM.currentList

        Group {
            if list.isEmpty {
                emptyState(title: "正在采集系统指标...", subtitle: "正在通过 Darwin 内核轻量读取各应用数据")
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(list) { item in
                            SystemProcessRow(
                                item: item,
                                mode: systemVM.selectedSubTab,
                                totalMemory: systemVM.systemMetrics.totalMemoryBytes
                            )
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .animation(.spring(response: 0.38, dampingFraction: 0.82), value: list.map(\.id))
                }
            }
        }
    }

    // MARK: - Clean Empty View
    private func emptyState(title: String, subtitle: String) -> some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "chart.bar.xaxis")
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 34))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(subtitle)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Minimal Footer
    private var footerSection: some View {
        HStack(spacing: 8) {
            switch appState.mainMode {
            case .proxy:
                Button {
                    trafficVM.refreshStats()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("刷新统计")

                Text(trafficVM.persistenceError == nil ? "快照估算 · 约15秒保存" : "保存失败，待重试")
                    .help(trafficVM.persistenceError ?? "两次轮询间的短连接及末次快照后的尾流量无法恢复；跨日按采样间隔估算。")
                    .font(.system(size: 10))
                    .lineLimit(1)
                    .foregroundStyle(.tertiary)

            case .network:
                Text("仅统计物理网卡 · 不含 utun 虚拟隧道")
                    .font(.system(size: 10))
                    .lineLimit(1)
                    .foregroundStyle(.tertiary)

            case .system:
                Text(FormatUtils.formatBatteryStatus(
                    isACPower: systemVM.systemMetrics.isACPower,
                    isCharging: systemVM.systemMetrics.isCharging,
                    batteryPercentage: systemVM.systemMetrics.batteryPercentage,
                    timeRemainingMinutes: systemVM.systemMetrics.timeRemainingMinutes
                ))
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            }

            Spacer()

            Button("退出应用") {
                NSApplication.shared.terminate(nil)
            }
            .font(.system(size: 11, weight: .medium))
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
        }
    }
}
