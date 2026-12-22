//
//  MimoLogoView.swift
//  MihomoMonitor
//
//  [架构层级] Shared / Brand 品牌图形与动态标识
//  [核心职责] 提供液态猫精灵「Mimo」三位一体同源几何轮廓（MimoCatGeometry），同时驱动状态栏模板图标（MimoLogoAsset）与展开后的 60fps 实时动态液态猫精灵（MimoDynamicLogoView：连续相位积分呼吸、随网速平滑变速绝不中断的独立波纹队列、自然眨眼、眼睛与身体 2.5D 鼠标跟随、离线待机态、悬停笑眼与点击歪头互动）。
//  [关键类型] MimoCatGeometry, MimoCatSilhouetteShape, MimoLogoAsset, MimoLiveMotionState, MimoDynamicLogoView
//  [依赖关系] 依赖 SwiftUI、AppKit、Combine
//  [并发安全] MimoCatGeometry 与 MimoLogoAsset 为纯无状态静态方法；MimoLiveMotionState 与 MimoDynamicLogoView 标记为 @MainActor，收起后自动暂停 TimelineView 并清空在途状态。
//

import SwiftUI
import AppKit
import Combine

// MARK: - Shared Vector Geometry (Source of Truth)
enum MimoCatGeometry {
    // 归一化画布 [0, 1] x [0, 1] 内的统一五官坐标（供线框版、彩色动态版与 AppIcon 共用）
    static let leftEyeCenter = CGPoint(x: 0.365, y: 0.565)
    static let rightEyeCenter = CGPoint(x: 0.635, y: 0.565)
    static let eyeWidthRatio: CGFloat = 0.088
    static let eyeHeightRatio: CGFloat = 0.118

    /// 在给定矩形内构造左右严格对称、软糯饱满的液态猫精灵轮廓（SwiftUI 左上角原点坐标系）。
    static func silhouettePath(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let ox = rect.minX
        let oy = rect.minY

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * w, y: oy + y * h)
        }

        var path = Path()
        // 顶部额头正中起笔
        path.move(to: pt(0.50, 0.25))

        // 左额 -> 左耳内侧 -> 左耳圆润耳尖
        path.addCurve(to: pt(0.245, 0.115), control1: pt(0.415, 0.25), control2: pt(0.325, 0.115))
        path.addCurve(to: pt(0.165, 0.20), control1: pt(0.20, 0.115), control2: pt(0.172, 0.15))

        // 左耳外侧 -> 饱满左脸颊
        path.addCurve(to: pt(0.095, 0.565), control1: pt(0.125, 0.32), control2: pt(0.095, 0.445))

        // 左脸颊 -> 圆润微宽下巴底部
        path.addCurve(to: pt(0.50, 0.885), control1: pt(0.095, 0.775), control2: pt(0.265, 0.885))

        // 下巴底部 -> 饱满右脸颊
        path.addCurve(to: pt(0.905, 0.565), control1: pt(0.735, 0.885), control2: pt(0.905, 0.775))

        // 右脸颊 -> 右耳外侧 -> 右耳圆润耳尖
        path.addCurve(to: pt(0.835, 0.20), control1: pt(0.905, 0.445), control2: pt(0.875, 0.32))
        path.addCurve(to: pt(0.755, 0.115), control1: pt(0.828, 0.15), control2: pt(0.80, 0.115))

        // 右耳内侧 -> 回到顶额正中
        path.addCurve(to: pt(0.50, 0.25), control1: pt(0.675, 0.115), control2: pt(0.585, 0.25))
        path.closeSubpath()
        return path
    }

    /// 在给定矩形内构造与 silhouettePath 100% 一致的 AppKit 路径。
    /// flipped = true 时坐标系与 SwiftUI 完全一致（原点在左上角）。
    static func nsSilhouettePath(in rect: CGRect, flipped: Bool = true) -> NSBezierPath {
        let w = rect.width
        let h = rect.height
        let ox = rect.minX
        let oy = rect.minY

        func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            let py = flipped ? (oy + y * h) : (rect.maxY - y * h)
            return NSPoint(x: ox + x * w, y: py)
        }

        let path = NSBezierPath()
        path.move(to: pt(0.50, 0.25))
        path.curve(to: pt(0.245, 0.115), controlPoint1: pt(0.415, 0.25), controlPoint2: pt(0.325, 0.115))
        path.curve(to: pt(0.165, 0.20), controlPoint1: pt(0.20, 0.115), controlPoint2: pt(0.172, 0.15))
        path.curve(to: pt(0.095, 0.565), controlPoint1: pt(0.125, 0.32), controlPoint2: pt(0.095, 0.445))
        path.curve(to: pt(0.50, 0.885), controlPoint1: pt(0.095, 0.775), controlPoint2: pt(0.265, 0.885))
        path.curve(to: pt(0.905, 0.565), controlPoint1: pt(0.735, 0.885), controlPoint2: pt(0.905, 0.775))
        path.curve(to: pt(0.835, 0.20), controlPoint1: pt(0.905, 0.445), controlPoint2: pt(0.875, 0.32))
        path.curve(to: pt(0.755, 0.115), controlPoint1: pt(0.828, 0.15), controlPoint2: pt(0.80, 0.115))
        path.curve(to: pt(0.50, 0.25), controlPoint1: pt(0.675, 0.115), controlPoint2: pt(0.585, 0.25))
        path.close()
        return path
    }
}

// MARK: - SwiftUI Silhouette Shape
struct MimoCatSilhouetteShape: Shape {
    func path(in rect: CGRect) -> Path {
        MimoCatGeometry.silhouettePath(in: rect)
    }
}

// MARK: - Status Bar Template Image Asset
enum MimoLogoAsset {
    /// 生成与展开态 100% 同轮廓的状态栏模板图标（自动适配深浅色菜单栏与高亮胶囊态）。
    static func makeStatusBarTemplateImage(size: NSSize = NSSize(width: 20, height: 18)) -> NSImage {
        let image = NSImage(size: size, flipped: true) { bounds in
            let side = min(bounds.width, bounds.height)
            let drawRect = CGRect(
                x: (bounds.width - side) / 2.0,
                y: (bounds.height - side) / 2.0,
                width: side,
                height: side
            )
            let path = MimoCatGeometry.nsSilhouettePath(in: drawRect, flipped: true)

            // 极浅半透明内填 + 清晰圆润线框描边，确保小尺寸下通透灵动
            NSColor.labelColor.withAlphaComponent(0.16).setFill()
            path.fill()

            path.lineWidth = 1.45
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.labelColor.setStroke()
            path.stroke()

            // 对齐统一坐标的灵动豆豆眼
            NSColor.labelColor.setFill()
            let ew = side * MimoCatGeometry.eyeWidthRatio * 1.35
            let eh = side * MimoCatGeometry.eyeHeightRatio * 1.15
            for eye in [MimoCatGeometry.leftEyeCenter, MimoCatGeometry.rightEyeCenter] {
                let cx = drawRect.minX + eye.x * side
                let cy = drawRect.minY + eye.y * side
                let eyeRect = CGRect(x: cx - ew / 2.0, y: cy - eh / 2.0, width: ew, height: eh)
                let eyePath = NSBezierPath(roundedRect: eyeRect, xRadius: ew / 2.0, yRadius: ew / 2.0)
                eyePath.fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

// MARK: - Continuous Phase & Gaze Motion State
@MainActor
private final class MimoLiveMotionState: ObservableObject {
    struct PulseRing: Identifiable {
        let id: UInt64
        var progress: Double   // 0.0 -> 1.0 单调正向推进，只变速绝不倒退或中断
        var strength: Double
        var isPoke: Bool
    }

    private var lastFrameTime: TimeInterval?
    private var nextRingID: UInt64 = 1

    var smoothedIntensity: Double = 0
    var breathPhase: Double = 0
    var shimmerPhase: Double = 0
    var emitPhase: Double = 0.85
    var rings: [PulseRing] = []

    var lookX: Double = 0
    var lookY: Double = 0
    var followWeight: Double = 0

    /// 每帧在 TimelineView 内推进连续相位积分、变速波纹队列与全局鼠标阻尼跟随。
    func step(
        now: TimeInterval,
        targetIntensity: Double,
        isLive: Bool,
        isOffline: Bool,
        heroScreenCenter: CGPoint
    ) {
        guard isLive else {
            lastFrameTime = nil
            followWeight = 0
            lookX = 0
            lookY = 0
            rings.removeAll(keepingCapacity: true)
            return
        }

        let dt: Double
        if let last = lastFrameTime {
            dt = min(0.05, max(0.0, now - last))
        } else {
            dt = 0.0
        }
        lastFrameTime = now

        // 1. 指数阻尼平滑网速活跃度
        let intensityFactor = 1.0 - exp(-dt * 4.0)
        smoothedIntensity += (targetIntensity - smoothedIntensity) * intensityFactor

        // 2. 单调相位积分：即使网速剧烈波动也绝不跳相
        let breathOmega = isOffline ? 1.55 : (2.1 + smoothedIntensity * 1.55)
        breathPhase += dt * breathOmega
        shimmerPhase += dt * (1.4 + smoothedIntensity * 0.8)

        // 3. 连续变速光波推进：网速控制扩散速率，每圈一旦发射必定完整走完 0 -> 1
        let ringSpeed = 0.36 + smoothedIntensity * 0.68 // 低速约 2.8s/圈，高速约 0.96s/圈
        for idx in rings.indices {
            rings[idx].progress += dt * (rings[idx].isPoke ? 2.0 : ringSpeed)
        }
        rings.removeAll { $0.progress >= 1.0 }

        emitPhase += dt * (ringSpeed * 2.0)
        if emitPhase >= 1.0 {
            emitPhase -= floor(emitPhase)
            let normalCount = rings.reduce(0) { $0 + ($1.isPoke ? 0 : 1) }
            if !isOffline && smoothedIntensity > 0.03 && normalCount < 4 {
                rings.append(
                    PulseRing(
                        id: nextRingID,
                        progress: 0.0,
                        strength: 0.22 + smoothedIntensity * 0.42,
                        isPoke: false
                    )
                )
                nextRingID &+= 1
            }
        }

        // 4. 全局鼠标位置平滑阻尼跟随（NSEvent.mouseLocation 零系统权限要求）
        followWeight = min(1.0, followWeight + dt * 4.2)
        if heroScreenCenter != .zero {
            let mouse = NSEvent.mouseLocation
            let dx = Double(mouse.x - heroScreenCenter.x)
            let dy = Double(heroScreenCenter.y - mouse.y) // 向下为正
            let rangeScale = isOffline ? 0.55 : 1.0
            let targetX = tanh(dx / 240.0) * rangeScale
            let targetY = tanh(dy / 220.0) * rangeScale
            let stiffness = isOffline ? 4.2 : 10.5
            let gazeFactor = 1.0 - exp(-dt * stiffness)
            lookX += (targetX - lookX) * gazeFactor
            lookY += (targetY - lookY) * gazeFactor
        }
    }

    /// 点击小猫时即时插入一圈独立的青色互动涟漪。
    func emitPokeRing() {
        rings.append(
            PulseRing(
                id: nextRingID,
                progress: 0.0,
                strength: 0.68,
                isPoke: true
            )
        )
        nextRingID &+= 1
    }
}

// MARK: - Dynamic Liquid Glass Cat Mascot View
@MainActor
struct MimoDynamicLogoView: View {
    let size: CGFloat
    let isMorphedToColor: Bool
    let isLiveAnimating: Bool
    let activeSpeedBytesPerSec: Int64
    let isOffline: Bool
    var heroScreenCenter: CGPoint = .zero

    @StateObject private var motion = MimoLiveMotionState()
    @State private var isHovered = false
    @State private var pokeTimestamp: TimeInterval = -10

    private var morphAnimation: Animation {
        isMorphedToColor
            ? .easeOut(duration: 0.10)
            : .easeInOut(duration: 0.09)
    }

    /// 将实时网速映射为 0.0 ~ 1.0 对数活跃度，兼顾低速敏感度与高速克制感。
    private var trafficIntensity: Double {
        guard !isOffline, activeSpeedBytesPerSec > 0 else { return 0.0 }
        return min(1.0, log10(1.0 + Double(activeSpeedBytesPerSec) / 4096.0) / 3.0)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isLiveAnimating)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let _ = motion.step(
                now: t,
                targetIntensity: trafficIntensity,
                isLive: isLiveAnimating,
                isOffline: isOffline,
                heroScreenCenter: heroScreenCenter
            )

            let intensity = motion.smoothedIntensity
            let effectiveLookX = motion.lookX * motion.followWeight
            let effectiveLookY = motion.lookY * motion.followWeight

            // 连续相位呼吸与果冻微弹性形变
            let breath = isLiveAnimating ? sin(motion.breathPhase) : 0.0
            let floatY: CGFloat = isLiveAnimating ? CGFloat(breath) * (isOffline ? 1.0 : 1.75) : 0.0
            let scaleX: CGFloat = isLiveAnimating ? (1.0 + CGFloat(breath) * 0.018) : 1.0
            let scaleY: CGFloat = isLiveAnimating ? (1.0 - CGFloat(breath) * 0.018) : 1.0

            // 点击歪头弹性脉冲（持续约 0.48s）叠加轻微视线倾斜
            let pokeAge = t - pokeTimestamp
            let pokeActive = isLiveAnimating && pokeAge >= 0 && pokeAge < 0.48
            let pokeDecay = pokeActive ? exp(-pokeAge * 6.5) : 0.0
            let baseTilt: Double = pokeActive ? sin(pokeAge * 24.0) * 14.0 * pokeDecay : (isHovered ? 4.0 : 0.0)
            let tiltAngle: Double = baseTilt + effectiveLookX * 3.5
            let hoverScale: CGFloat = isHovered && isLiveAnimating ? 1.065 : 1.0

            // 自然周期性眨眼（偶数大周期触发轻快双眨）
            let blinkFactor: CGFloat = Self.computeBlinkFactor(at: t, isLive: isLiveAnimating, isOffline: isOffline)
            let showHappyEyes = isLiveAnimating && !isOffline && (isHovered || pokeActive)

            ZStack {
                // MARK: - 1. Continuous Variable-Speed Energy Pulse Rings
                if isMorphedToColor && isLiveAnimating && !motion.rings.isEmpty {
                    pulseRingsView(intensity: intensity)
                }

                // MARK: - 2. Wireframe Layer (Exact Match with Status Bar Template)
                wireframeCat
                    .frame(width: size, height: size)
                    .scaleEffect(isMorphedToColor ? 1.28 : 1.0)
                    .opacity(isMorphedToColor ? 0.0 : 1.0)
                    .animation(morphAnimation, value: isMorphedToColor)

                // MARK: - 3. Living Liquid Glass Mascot Layer (with 2.5D Gaze Tracking)
                liquidGlassCat(
                    intensity: intensity,
                    blinkFactor: blinkFactor,
                    showHappyEyes: showHappyEyes,
                    lookX: effectiveLookX,
                    lookY: effectiveLookY
                )
                .frame(width: size, height: size)
                .scaleEffect(x: scaleX * hoverScale, y: scaleY * hoverScale)
                .rotationEffect(.degrees(tiltAngle))
                .rotation3DEffect(.degrees(effectiveLookX * 16.0), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
                .rotation3DEffect(.degrees(-effectiveLookY * 12.0), axis: (x: 1, y: 0, z: 0), perspective: 0.45)
                .offset(
                    x: CGFloat(effectiveLookX) * 2.2,
                    y: floatY + CGFloat(effectiveLookY) * 1.6
                )
                .opacity(isMorphedToColor ? 1.0 : 0.0)
                .animation(morphAnimation, value: isMorphedToColor)
                .animation(.spring(response: 0.28, dampingFraction: 0.65), value: isHovered)
            }
            .frame(width: max(size + 28, 74), height: max(size + 22, 68))
            .contentShape(Circle())
            .onHover { hovering in
                if isLiveAnimating {
                    isHovered = hovering
                } else {
                    isHovered = false
                }
            }
            .onTapGesture {
                guard isLiveAnimating else { return }
                pokeTimestamp = Date().timeIntervalSinceReferenceDate
                motion.emitPokeRing()
            }
        }
    }

    // MARK: - Continuous Pulse Rings Renderer
    private func pulseRingsView(intensity: Double) -> some View {
        let baseColor: Color = isOffline ? .gray : Color(red: 0.28, green: 0.78, blue: 1.0)
        return ZStack {
            ForEach(motion.rings) { ring in
                let p = min(1.0, max(0.0, ring.progress))
                let fadeIn = min(1.0, p / 0.14)
                let fadeOut = pow(max(0.0, 1.0 - p), 1.35)
                let alpha = fadeIn * fadeOut * ring.strength
                let ringScale = 0.88 + CGFloat(p) * (ring.isPoke ? 0.70 : (0.54 + CGFloat(intensity) * 0.24))

                MimoCatSilhouetteShape()
                    .stroke(
                        (ring.isPoke ? Color.cyan : baseColor).opacity(alpha),
                        lineWidth: ring.isPoke ? 1.5 : 1.15
                    )
                    .frame(width: size, height: size)
                    .scaleEffect(ringScale)
                    .blur(radius: CGFloat(p) * 0.85)
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: - Wireframe Layer
    private var wireframeCat: some View {
        ZStack {
            MimoCatSilhouetteShape()
                .fill(Color.primary.opacity(0.16))
            MimoCatSilhouetteShape()
                .stroke(
                    Color.primary,
                    style: StrokeStyle(lineWidth: max(1.2, size * 0.08), lineCap: .round, lineJoin: .round)
                )
            GeometryReader { geo in
                let s = min(geo.size.width, geo.size.height)
                let ew = s * MimoCatGeometry.eyeWidthRatio * 1.35
                let eh = s * MimoCatGeometry.eyeHeightRatio * 1.15
                Capsule()
                    .fill(Color.primary)
                    .frame(width: ew, height: eh)
                    .position(x: geo.size.width * MimoCatGeometry.leftEyeCenter.x, y: geo.size.height * MimoCatGeometry.leftEyeCenter.y)
                Capsule()
                    .fill(Color.primary)
                    .frame(width: ew, height: eh)
                    .position(x: geo.size.width * MimoCatGeometry.rightEyeCenter.x, y: geo.size.height * MimoCatGeometry.rightEyeCenter.y)
            }
        }
    }

    // MARK: - Liquid Glass 3D Mascot Layer
    private func liquidGlassCat(
        intensity: Double,
        blinkFactor: CGFloat,
        showHappyEyes: Bool,
        lookX: Double,
        lookY: Double
    ) -> some View {
        let shape = MimoCatSilhouetteShape()
        let shimmerShift = isLiveAnimating ? CGFloat(sin(motion.shimmerPhase)) * 0.055 : 0.0

        let bodyColors: [Color] = isOffline
            ? [
                Color(red: 0.62, green: 0.69, blue: 0.78),
                Color(red: 0.42, green: 0.49, blue: 0.59),
                Color(red: 0.28, green: 0.34, blue: 0.44)
            ]
            : [
                Color(red: 0.34, green: 0.84, blue: 0.99),
                Color(red: 0.16, green: 0.48, blue: 0.98),
                Color(red: 0.36, green: 0.28, blue: 0.91)
            ]

        let glowColor: Color = isOffline
            ? Color.slateFallback.opacity(0.22)
            : Color(red: 0.20, green: 0.68, blue: 1.0).opacity(0.32 + intensity * 0.30)

        let eyeShiftX = CGFloat(lookX) * size * 0.082
        let eyeShiftY = CGFloat(lookY) * size * 0.058

        return ZStack {
            // 柔和底部环境辉光
            shape
                .fill(glowColor)
                .blur(radius: size * 0.14)
                .offset(y: size * 0.06)

            // 液态渐变主体
            shape
                .fill(
                    LinearGradient(
                        colors: bodyColors,
                        startPoint: UnitPoint(x: 0.25 + shimmerShift + CGFloat(lookX) * 0.08, y: 0.05 + CGFloat(lookY) * 0.04),
                        endPoint: UnitPoint(x: 0.75 - shimmerShift - CGFloat(lookX) * 0.06, y: 0.95)
                    )
                )

            // 耳内柔光高光与额顶光泽（随朝向微移强化球面转头立体感）
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                Ellipse()
                    .fill(Color.white.opacity(isOffline ? 0.16 : 0.28))
                    .frame(width: w * 0.11, height: h * 0.15)
                    .rotationEffect(.degrees(-22))
                    .position(x: w * 0.255 + eyeShiftX * 0.18, y: h * 0.265 + eyeShiftY * 0.14)
                Ellipse()
                    .fill(Color.white.opacity(isOffline ? 0.16 : 0.28))
                    .frame(width: w * 0.11, height: h * 0.15)
                    .rotationEffect(.degrees(22))
                    .position(x: w * 0.745 + eyeShiftX * 0.18, y: h * 0.265 + eyeShiftY * 0.14)

                // 额顶弧形玻璃光泽
                Ellipse()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.46), Color.white.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: w * 0.56, height: h * 0.28)
                    .position(
                        x: w * (0.50 + shimmerShift * 0.5) + eyeShiftX * 0.45,
                        y: h * 0.38 + eyeShiftY * 0.32
                    )
                    .blur(radius: size * 0.018)

                // 底部柔和天青反光
                Ellipse()
                    .fill(
                        LinearGradient(
                            colors: [Color.clear, Color.white.opacity(isOffline ? 0.12 : 0.24)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: w * 0.52, height: h * 0.20)
                    .position(x: w * 0.50 - eyeShiftX * 0.22, y: h * 0.80)
                    .blur(radius: size * 0.025)
            }
            .clipShape(shape)

            // 折射高光细内描边
            shape
                .stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.75),
                            Color.white.opacity(0.22),
                            Color.white.opacity(0.08)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: max(1.2, size * 0.044)
                )
                .clipShape(shape)

            // 灵动五官（豆豆眼 / 眨眼 / 悬停弯笑眼 / 离线半眯眼 + 鼠标视线追踪）
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let s = min(w, h)
                let ew = s * MimoCatGeometry.eyeWidthRatio * 1.15
                let eh = s * MimoCatGeometry.eyeHeightRatio * 1.15

                if showHappyEyes {
                    ForEach([MimoCatGeometry.leftEyeCenter, MimoCatGeometry.rightEyeCenter], id: \.x) { eye in
                        Path { p in
                            let cx = w * eye.x + eyeShiftX
                            let cy = h * (eye.y + 0.01) + eyeShiftY
                            let rw = ew * 0.88
                            let rh = eh * 0.52
                            p.move(to: CGPoint(x: cx - rw, y: cy + rh * 0.35))
                            p.addQuadCurve(to: CGPoint(x: cx + rw, y: cy + rh * 0.35), control: CGPoint(x: cx, y: cy - rh * 1.1))
                        }
                        .stroke(
                            Color(red: 0.06, green: 0.11, blue: 0.22),
                            style: StrokeStyle(lineWidth: max(1.4, s * 0.048), lineCap: .round, lineJoin: .round)
                        )
                    }
                } else {
                    ForEach([MimoCatGeometry.leftEyeCenter, MimoCatGeometry.rightEyeCenter], id: \.x) { eye in
                        let cx = w * eye.x + eyeShiftX
                        let cy = h * eye.y + eyeShiftY
                        let currentH = max(s * 0.024, eh * blinkFactor)

                        ZStack {
                            Capsule()
                                .fill(Color(red: 0.05, green: 0.09, blue: 0.19))
                                .frame(width: ew, height: currentH)
                            if blinkFactor > 0.55 {
                                Circle()
                                    .fill(Color.white.opacity(0.92))
                                    .frame(width: ew * 0.38, height: ew * 0.38)
                                    .offset(
                                        x: -ew * 0.16 - CGFloat(lookX) * ew * 0.08,
                                        y: -currentH * 0.20 - CGFloat(lookY) * currentH * 0.06
                                    )
                            }
                        }
                        .position(x: cx, y: cy)
                    }
                }
            }
        }
        .shadow(
            color: (isOffline ? Color.black : Color(red: 0.12, green: 0.38, blue: 0.95)).opacity(0.32),
            radius: size * 0.16,
            x: -CGFloat(lookX) * 2.0,
            y: size * 0.09 - CGFloat(lookY) * 1.0
        )
    }

    /// 计算平滑的自然眨眼缩放因子（1.0 睁眼 -> 0.14 闭合）。
    private static func computeBlinkFactor(at time: TimeInterval, isLive: Bool, isOffline: Bool) -> CGFloat {
        guard isLive else { return 1.0 }
        let baseOpen: CGFloat = isOffline ? 0.58 : 1.0
        let period: TimeInterval = isOffline ? 5.2 : 3.9
        let cycleIndex = Int(floor(time / period))
        let local = time.truncatingRemainder(dividingBy: period)

        func pulse(center: TimeInterval, halfWidth: TimeInterval) -> CGFloat {
            let dist = abs(local - center)
            guard dist < halfWidth else { return 0.0 }
            return CGFloat(cos((dist / halfWidth) * (.pi / 2.0)))
        }

        var closed = pulse(center: period - 0.35, halfWidth: 0.085)
        // 偶数大周期轻快双眨一次
        if !isOffline && cycleIndex % 2 == 0 {
            closed = max(closed, pulse(center: period - 0.13, halfWidth: 0.08))
        }
        return max(0.14, baseOpen * (1.0 - closed * 0.86))
    }
}

private extension Color {
    static let slateFallback = Color(red: 0.52, green: 0.58, blue: 0.68)
}
