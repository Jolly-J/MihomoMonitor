//
//  DotPanelContainerView.swift
//  MihomoMonitor
//
//  [架构层级] App / 跨菜单栏动效壳视图
//  [核心职责] 承载主玻璃卡片与跨菜单栏同源液态猫精灵「Mimo」双轨道分离动画：展开时线框猫精灵从菜单栏下降并在跨界瞬间充色变身为 60fps 实时动态液态猫精灵（联动真实网速与在线状态，支持悬停笑眼与点击歪头互动），收起时反向淡变回线框猫上升归位。
//  [关键类型] DotPanelContainerView
//  [依赖关系] 依赖 DotPanelPresentationState、ContentView、MimoDynamicLogoView、AppState、TrafficViewModel、NetworkSpeedViewModel
//  [并发安全] SwiftUI 视图，运行于 @MainActor 主线程。
//

import SwiftUI
import AppKit

@MainActor
struct DotPanelContainerView: View {
    @ObservedObject var state: DotPanelPresentationState
    @ObservedObject private var appState = AppState.shared
    @ObservedObject private var trafficVM = TrafficViewModel.shared
    @ObservedObject private var networkVM = NetworkSpeedViewModel.shared
    let onCloseRequest: () -> Void

    private let cornerRadius: CGFloat = 24

    // 打开采用临界阻尼弹簧无回弹；关闭采用非对称快速收敛
    private var cardAnimation: Animation {
        state.isExpanded
            ? .spring(duration: 0.34, bounce: 0.0)
            : .easeIn(duration: 0.175)
    }

    // 图标位移曲线：打开丝滑落位，关闭先加速上升再柔和落进菜单栏正中
    private var heroPositionAnimation: Animation {
        state.isExpanded
            ? .spring(duration: 0.34, bounce: 0.0)
            : .timingCurve(0.32, 0.0, 0.25, 1.0, duration: 0.16)
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    /// 根据当前活跃工作模式计算传给动态猫精灵的实时总速率与离线状态。
    private var liveLogoMetrics: (speed: Int64, isOffline: Bool) {
        switch appState.mainMode {
        case .proxy:
            return (
                trafficVM.proxyDownloadSpeed + trafficVM.proxyUploadSpeed,
                !trafficVM.isConnected
            )
        case .network:
            return (
                networkVM.snapshot.downloadSpeed + networkVM.snapshot.uploadSpeed,
                false
            )
        case .system:
            let fallbackSpeed = trafficVM.isConnected
                ? (trafficVM.proxyDownloadSpeed + trafficVM.proxyUploadSpeed)
                : 0
            return (fallbackSpeed, false)
        }
    }

    var body: some View {
        let metrics = liveLogoMetrics

        ZStack(alignment: .topLeading) {
            // MARK: - 1. Glass Card Track
            ContentView(
                showHeaderDetails: state.showDetails,
                onCloseRequest: onCloseRequest
            )
            .frame(width: state.cardWidth, height: state.cardHeight)
            .background(
                cardShape
                    .fill(Color(NSColor.windowBackgroundColor).opacity(0.24))
            )
            .glassEffect(.regular, in: cardShape)
            .clipShape(cardShape)
            .overlay(
                cardShape
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.38),
                                Color.white.opacity(0.12),
                                Color.primary.opacity(0.08)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.8
                    )
            )
            .shadow(color: Color.black.opacity(state.isExpanded ? 0.24 : 0.0), radius: 18, x: 0, y: 10)
            .scaleEffect(
                state.isExpanded ? 1.0 : 0.24,
                anchor: UnitPoint(x: state.cardAnchorX, y: 0.0)
            )
            .opacity(state.isExpanded ? 1.0 : 0.0)
            .animation(cardAnimation, value: state.isExpanded)
            .offset(x: state.shadowMargin, y: state.menuBarHeight + state.cardTopGap)

            // MARK: - 2. Cross-MenuBar Dynamic Liquid Glass Cat Track
            if state.isHeroPresented {
                MimoDynamicLogoView(
                    size: state.isExpanded ? 46 : 18,
                    isMorphedToColor: state.isMorphedToColor,
                    isLiveAnimating: state.isExpanded && state.isMorphedToColor,
                    activeSpeedBytesPerSec: metrics.speed,
                    isOffline: metrics.isOffline,
                    heroScreenCenter: state.heroExpandedScreenCenter
                )
                .position(
                    x: state.isExpanded
                        ? (state.shadowMargin + state.cardWidth / 2)
                        : state.iconCenterInPanel.x,
                    y: state.isExpanded
                        ? (state.menuBarHeight + state.cardTopGap + 31)
                        : state.iconCenterInPanel.y
                )
                .animation(heroPositionAnimation, value: state.isExpanded)
                // 收起经过菜单栏时不阻挡任何点击；展开落位后支持悬停笑眼与点击歪头互动
                .allowsHitTesting(state.isExpanded)
            }
        }
        .frame(width: state.panelWidth, height: state.panelHeight, alignment: .topLeading)
        .ignoresSafeArea()
    }
}
