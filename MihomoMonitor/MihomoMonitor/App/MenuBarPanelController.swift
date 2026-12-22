//
//  MenuBarPanelController.swift
//  MihomoMonitor
//
//  [架构层级] App / 自定义跨菜单栏窗口控制器
//  [核心职责] 接管 NSStatusItem 点击事件，维护覆盖菜单栏高度的透明无边框 NSPanel、事件穿透宿主视图、状态栏双图标渐变视图，以及带代次保护的打开/关闭多轨接力动画状态机。
//  [关键类型] DotPanelPresentationState, FloatingMenuPanel, MenuBarPassthroughHostingView, StatusBarAnimatedIconView, MenuBarPanelController
//  [依赖关系] 依赖 AppKit、SwiftUI、DotPanelContainerView、AppState
//  [并发安全] 全部标记为 @MainActor，所有窗口定位、状态更新与事件监听均在主线程串行执行。
//

import AppKit
import SwiftUI
import Combine

// MARK: - Presentation State
@MainActor
final class DotPanelPresentationState: ObservableObject {
    /// 面板展开主驱动状态（控制主卡片缩放淡入与 Hero 图标位移）。
    @Published var isExpanded = false
    /// 次级细节错峰状态（控制名称胶囊延迟淡入、关闭时提前隐藏）。
    @Published var showDetails = false
    /// 跨菜单栏 Hero 图标是否挂载展示（0ms 即挂载接棒状态栏图标，收起归位后隐藏）。
    @Published var isHeroPresented = false
    /// Hero 图标是否已由线框 cat.fill 交叉淡变为彩色 AppIcon。
    @Published var isMorphedToColor = false
    /// 状态栏图标中心在面板 SwiftUI 左上角坐标系中的位置。
    @Published var iconCenterInPanel: CGPoint = CGPoint(x: 182, y: 15)
    /// 卡片顶边归一化水平缩放锚点（0.1 ~ 0.9），靠屏幕边缘时仍指向图标中心。
    @Published var cardAnchorX: CGFloat = 0.5
    /// 当前屏幕菜单栏真实高度。
    @Published var menuBarHeight: CGFloat = 30
    /// 展开态猫精灵在 AppKit 全局屏幕坐标系下的中心点（供 NSEvent.mouseLocation 追踪视线与朝向）。
    @Published var heroExpandedScreenCenter: CGPoint = .zero

    let cardWidth: CGFloat = 324
    let cardHeight: CGFloat = 608
    /// 四周透明阴影缓冲边距：确保高斯阴影在到达窗口边缘前完全自然衰减归零，杜绝硬切边。
    let shadowMargin: CGFloat = 44
    let cardTopGap: CGFloat = 6

    var panelWidth: CGFloat {
        cardWidth + shadowMargin * 2
    }

    var panelHeight: CGFloat {
        menuBarHeight + cardTopGap + cardHeight + shadowMargin
    }

    /// 主卡片在 AppKit 左下角原点坐标系下的矩形区域（用于 hitTest 事件穿透判定）。
    var cardRectInAppKitCoords: NSRect {
        NSRect(
            x: shadowMargin,
            y: shadowMargin,
            width: cardWidth,
            height: cardHeight
        )
    }
}

// MARK: - Status Bar Dual-Icon Animated View
@MainActor
final class StatusBarAnimatedIconView: NSView {
    private let catImageView = NSImageView()
    private let chevronImageView = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupImageViews()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        setupImageViews()
    }

    private func setupImageViews() {
        // 与展开后动态猫精灵 100% 同轮廓的状态栏模板图标
        let catImage = MimoLogoAsset.makeStatusBarTemplateImage(size: NSSize(width: 20, height: 18))

        catImageView.image = catImage
        catImageView.contentTintColor = .labelColor
        catImageView.imageScaling = .scaleNone
        catImageView.imageAlignment = .alignCenter
        catImageView.wantsLayer = true
        catImageView.alphaValue = 1.0
        addSubview(catImageView)

        let chevronConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        let chevronImage = NSImage(systemSymbolName: "chevron.up", accessibilityDescription: "收起面板")?
            .withSymbolConfiguration(chevronConfig)
        chevronImage?.isTemplate = true

        chevronImageView.image = chevronImage
        chevronImageView.contentTintColor = .labelColor
        chevronImageView.imageScaling = .scaleNone
        chevronImageView.imageAlignment = .alignCenter
        chevronImageView.wantsLayer = true
        chevronImageView.alphaValue = 0.0
        addSubview(chevronImageView)
    }

    override func layout() {
        super.layout()
        catImageView.frame = bounds
        chevronImageView.frame = bounds
    }

    /// 穿透点击，交由父级 NSStatusBarButton 统一响应点击与高亮。
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    /// 立即切换原线框猫图标显隐，用于与跨层 Hero 线框猫在同一像素位置零延迟接棒。
    func setCatVisible(_ visible: Bool) {
        catImageView.alphaValue = visible ? 1.0 : 0.0
    }

    /// 平滑淡入或淡出收起箭头 ^，消除瞬间切换感。
    func animateChevron(visible: Bool, duration: TimeInterval) {
        let target: CGFloat = visible ? 1.0 : 0.0
        if duration <= 0 {
            chevronImageView.alphaValue = target
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: visible ? .easeOut : .easeIn)
            chevronImageView.animator().alphaValue = target
        }
    }
}

// MARK: - Borderless Non-Activating Floating Panel
@MainActor
final class FloatingMenuPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // 高于系统菜单栏窗口层级，允许 Hero 图标跨越菜单栏底边自由飞行
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        // 禁止失焦自动隐藏，改为由事件监听主动调用 closePanel() 以完整播放收起动画
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
    }

    /// 解除系统将窗口强行压回菜单栏下沿的限制，使透明画布可覆盖顶部菜单栏高度。
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - Passthrough Hosting View
@MainActor
final class MenuBarPassthroughHostingView<Content: View>: NSHostingView<Content> {
    var interactiveRectProvider: (() -> NSRect)?

    /// 仅放行主卡片区域内的点击事件；顶部菜单栏覆盖带与四周透明阴影区直接穿透给系统。
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let rect = interactiveRectProvider?(), rect.contains(point) else {
            return nil
        }
        return super.hitTest(point)
    }
}

// MARK: - Menu Bar Panel Controller
@MainActor
final class MenuBarPanelController: NSObject {
    static let shared = MenuBarPanelController()

    private let state = DotPanelPresentationState()
    private var statusItem: NSStatusItem?
    private var statusIconView: StatusBarAnimatedIconView?
    private var panel: FloatingMenuPanel?
    private var hostingView: MenuBarPassthroughHostingView<DotPanelContainerView>?

    private var globalMouseMonitor: Any?
    private var localKeyMonitor: Any?
    private var isOpen = false
    /// 递增代次标识，用于取消连续快速点击时残留的延迟回调。
    private var transitionGeneration: UInt64 = 0

    private override init() {
        super.init()
    }

    /// 初始化系统状态栏图标、双图标渐变视图与自定义浮动面板。
    func setup() {
        guard statusItem == nil else { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = nil
            button.target = self
            button.action = #selector(togglePanel(_:))
            button.toolTip = "MihomoMonitor"

            let iconView = StatusBarAnimatedIconView(frame: button.bounds)
            iconView.autoresizingMask = [.width, .height]
            button.addSubview(iconView)
            statusIconView = iconView
        }
        statusItem = item

        ensurePanelCreated()
    }

    /// 构建或复用跨菜单栏浮动面板。
    private func ensurePanelCreated() {
        guard panel == nil else { return }

        let initialRect = NSRect(x: 0, y: 0, width: state.panelWidth, height: state.panelHeight)
        let floatingPanel = FloatingMenuPanel(contentRect: initialRect)

        let container = DotPanelContainerView(
            state: state,
            onCloseRequest: { [weak self] in
                self?.closePanel()
            }
        )
        let host = MenuBarPassthroughHostingView(rootView: container)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        host.frame = NSRect(origin: .zero, size: initialRect.size)
        host.autoresizingMask = [.width, .height]
        host.interactiveRectProvider = { [weak self] in
            guard let self, self.isOpen else { return .zero }
            return self.state.cardRectInAppKitCoords
        }

        floatingPanel.contentView = host
        self.hostingView = host
        self.panel = floatingPanel
    }

    // MARK: - Actions

    @objc private func togglePanel(_ sender: AnyObject?) {
        if isOpen {
            closePanel()
        } else {
            openPanel()
        }
    }

    /// 展开面板：线框猫接棒下降 -> 跨菜单栏淡变彩色橘猫 -> 箭头 110ms 淡入 -> 胶囊错峰淡入。
    func openPanel() {
        ensurePanelCreated()
        guard let panel, let button = statusItem?.button else { return }

        isOpen = true
        transitionGeneration &+= 1
        let gen = transitionGeneration

        positionPanelRelativeToStatusButton()
        // 同步菜单栏外观，保证线框猫颜色在亮/暗色菜单栏下无缝衔接
        panel.appearance = button.effectiveAppearance

        // 1. 0ms：隐藏原线框猫并高亮按钮，由跨层 Hero 线框猫在完全相同位置接棒
        statusIconView?.setCatVisible(false)
        statusIconView?.animateChevron(visible: false, duration: 0.0)
        button.highlight(true)

        // 2. 重置初始态后置顶面板，Hero 线框猫精确重合于状态栏中心
        state.isExpanded = false
        state.showDetails = false
        state.isMorphedToColor = false
        state.isHeroPresented = true
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)

        // 3. 通知全局状态启动当前可见模式的按需采集
        AppState.shared.setPanelVisible(true)

        // 4. 安装点击外部与 Esc 收起监听
        installEventMonitors()

        // 5. 下一主线程 tick 启动线框猫下降 + 卡片展开（340ms 临界阻尼弹簧）
        DispatchQueue.main.async { [weak self] in
            guard let self, self.transitionGeneration == gen else { return }
            self.state.isExpanded = true
        }

        // 6. +20ms：线框猫下降跨过菜单栏底边时交叉淡变为彩色橘猫
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.020) { [weak self] in
            guard let self, self.transitionGeneration == gen else { return }
            self.state.isMorphedToColor = true
        }

        // 7. +75ms：菜单栏按钮原位柔和淡入收起箭头 ^（110ms easeOut）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.075) { [weak self] in
            guard let self, self.transitionGeneration == gen else { return }
            self.statusIconView?.animateChevron(visible: true, duration: 0.11)
        }

        // 8. +90ms：卡片展开到足够空间后错峰淡入名称胶囊等次级细节
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.090) { [weak self] in
            guard let self, self.transitionGeneration == gen else { return }
            self.state.showDetails = true
        }
    }

    /// 收起面板：箭头 75ms 淡出 -> 头像飞回并淡变回线框猫上升归位 -> 交接回状态栏 -> 卡片尾帧 orderOut。
    func closePanel() {
        guard isOpen, let panel else { return }
        isOpen = false
        transitionGeneration &+= 1
        let gen = transitionGeneration

        removeEventMonitors()

        // 1. 0ms：收起箭头 ^ 平滑淡出，为飞回的图标腾出空间
        statusIconView?.animateChevron(visible: false, duration: 0.075)

        // 2. 触发非对称快速收起（头像 160ms / 卡片 175ms）
        state.showDetails = false
        state.isExpanded = false

        // 3. +65ms：彩色橘猫飞抵菜单栏底边时淡变回线框猫并继续上升归位
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.065) { [weak self] in
            guard let self, self.transitionGeneration == gen else { return }
            self.state.isMorphedToColor = false
        }

        // 4. +165ms：Hero 线框猫落回菜单栏中心，无缝交接给状态栏原图标并取消高亮
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.165) { [weak self] in
            guard let self, self.transitionGeneration == gen, let btn = self.statusItem?.button else { return }
            self.statusIconView?.setCatVisible(true)
            btn.highlight(false)
            self.state.isHeroPresented = false
        }

        // 5. +210ms：待卡片完全收起淡出后再隐藏窗口并暂停按需采集
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.210) { [weak self] in
            guard let self, self.transitionGeneration == gen else { return }
            panel.orderOut(nil)
            AppState.shared.setPanelVisible(false)
        }
    }

    // MARK: - Positioning

    /// 基于状态栏按钮当前屏幕坐标定位覆盖菜单栏的透明面板，并动态计算缩放锚点。
    private func positionPanelRelativeToStatusButton() {
        guard let panel, let button = statusItem?.button, let buttonWindow = button.window else {
            return
        }

        let buttonScreenRect = buttonWindow.frame
        let targetScreen = NSScreen.screens.first(where: { screen in
            buttonScreenRect.midX >= screen.frame.minX && buttonScreenRect.midX <= screen.frame.maxX
        }) ?? NSScreen.main ?? NSScreen.screens.first

        guard let screen = targetScreen else { return }

        // 顶部紧贴物理屏幕最上沿，覆盖真实菜单栏高度
        let barHeight = max(24, screen.frame.maxY - buttonScreenRect.minY)
        state.menuBarHeight = barHeight

        let panelW = state.panelWidth
        let panelH = state.panelHeight
        let shadowMargin = state.shadowMargin

        // 水平优先居中于图标；靠屏幕边缘时夹紧并保留阴影边距
        let idealX = buttonScreenRect.midX - panelW / 2
        let minX = screen.visibleFrame.minX + 8 - shadowMargin
        let maxX = screen.visibleFrame.maxX - 8 + shadowMargin - panelW
        let panelX = max(minX, min(maxX, idealX))
        let panelY = screen.frame.maxY - panelH

        let panelRect = NSRect(x: panelX, y: panelY, width: panelW, height: panelH)
        panel.setFrame(panelRect, display: true)
        hostingView?.frame = NSRect(origin: .zero, size: panelRect.size)

        // 转换为 SwiftUI 左上角原点坐标系下的图标中心
        let iconX = buttonScreenRect.midX - panelX
        let iconY = screen.frame.maxY - buttonScreenRect.midY
        state.iconCenterInPanel = CGPoint(x: iconX, y: iconY)

        // 卡片顶边归一化锚点始终指向状态栏图标正下方
        let ratio = (iconX - shadowMargin) / state.cardWidth
        state.cardAnchorX = min(0.9, max(0.1, ratio))

        // 记录展开态猫精灵的全局屏幕中心（AppKit 左下角原点，与 NSEvent.mouseLocation 同系）
        let heroCenterX = panelRect.minX + shadowMargin + state.cardWidth / 2.0
        let heroCenterY = panelRect.maxY - (barHeight + state.cardTopGap + 31.0)
        state.heroExpandedScreenCenter = CGPoint(x: heroCenterX, y: heroCenterY)
    }

    // MARK: - Event Monitors

    private func installEventMonitors() {
        removeEventMonitors()

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isOpen else { return }
                let mouseLocation = NSEvent.mouseLocation

                // 若点击在状态栏按钮本身，交由 togglePanel 处理，避免一次点击先关再开
                if let buttonRect = self.statusItem?.button?.window?.frame,
                   buttonRect.contains(mouseLocation) {
                    return
                }

                // 若点击在主卡片区域外，触发优雅关闭
                if let panelFrame = self.panel?.frame {
                    let localCard = self.state.cardRectInAppKitCoords
                    let screenCard = NSRect(
                        x: panelFrame.minX + localCard.minX,
                        y: panelFrame.minY + localCard.minY,
                        width: localCard.width,
                        height: localCard.height
                    )
                    if screenCard.contains(mouseLocation) {
                        return
                    }
                }
                self.closePanel()
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // Esc
                Task { @MainActor [weak self] in
                    self?.closePanel()
                }
                return nil
            }
            return event
        }
    }

    private func removeEventMonitors() {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }
}
