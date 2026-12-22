//
//  NetworkSpeedView.swift
//  MihomoMonitor
//
//  [架构层级] Feature / NetworkSpeed / Views
//  [核心职责] 展示本机物理网卡（非代理）实时上下行速率卡片、紧凑型 30 秒双轨实时波形图、直连与代理对比参考，以及按 APP 维度聚合的应用网速排行列表（每行标注所使用的物理网卡）。
//  [关键类型] NetworkSpeedView, AppNetworkSpeedRow, NetworkSparklineView
//  [依赖关系] 依赖 NetworkSpeedSnapshot、NetworkAppSpeedItem、NetworkSpeedSamplePoint、SystemAppIconBadgeView、FormatUtils；由 ContentView 驱动。
//  [并发安全] SwiftUI 视图，主线程渲染。
//

import SwiftUI
import Combine

@MainActor
struct NetworkSpeedView: View {
    let snapshot: NetworkSpeedSnapshot
    let displayDownloadSpeed: Int64
    let displayUploadSpeed: Int64
    let displayApps: [NetworkAppSpeedItem]
    let history: [NetworkSpeedSamplePoint]
    let peakSpeed: Int64
    let isProxyConnected: Bool
    let proxyDownloadSpeed: Int64
    let proxyUploadSpeed: Int64
    let onResetSession: () -> Void

    var body: some View {
        VStack(spacing: 9) {
            // MARK: - Status Row
            statusRow

            // MARK: - Dual Live Speed Cards
            speedCardsRow

            // MARK: - Compact 30s Dual-Track Sparkline
            sparklineCard

            // MARK: - Direct vs Proxy Comparison Reference
            comparisonCard

            // MARK: - App-Dimension Speed Ranking List (with Interface Badges)
            appsSection
        }
    }

    // MARK: - Status Row
    private var statusRow: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 7, height: 7)
                    .shadow(color: Color.green.opacity(0.5), radius: 2)

                Text("本机实时网速")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }

            Spacer()

            HStack(spacing: 5) {
                Text(snapshot.primaryInterfaceName == "en0" ? "en0 · Wi-Fi" : snapshot.primaryInterfaceName)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(Color.primary.opacity(0.07))
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                            )
                    )

                Button {
                    onResetSession()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help("重置本次会话累计与波形")
            }
        }
    }

    // MARK: - Dual Live Speed Cards
    private var speedCardsRow: some View {
        HStack(spacing: 8) {
            let downSplit = FormatUtils.splitSpeed(displayDownloadSpeed)
            speedCard(
                icon: "arrow.down.circle.fill",
                title: "本机实时下载",
                value: downSplit.value,
                unit: downSplit.unit,
                subLabel: "累计 ↓ \(FormatUtils.formatBytes(snapshot.sessionDownloadBytes))",
                tint: .blue
            )

            let upSplit = FormatUtils.splitSpeed(displayUploadSpeed)
            speedCard(
                icon: "arrow.up.circle.fill",
                title: "本机实时上传",
                value: upSplit.value,
                unit: upSplit.unit,
                subLabel: "累计 ↑ \(FormatUtils.formatBytes(snapshot.sessionUploadBytes))",
                tint: .green
            )
        }
    }

    private func speedCard(
        icon: String,
        title: String,
        value: String,
        unit: String,
        subLabel: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 2.5) {
            HStack(spacing: 4.5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .firstTextBaseline, spacing: 2.5) {
                Text(value)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.22), value: value)
                    .foregroundStyle(.primary)

                Text(unit)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.22), value: unit)
                    .foregroundStyle(.secondary)
            }

            Text(subLabel)
                .font(.system(size: 9.2, weight: .medium, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.22), value: subLabel)
                .foregroundStyle(tint.opacity(0.9))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9.5)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(tint.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(tint.opacity(0.24), lineWidth: 0.75)
                )
        )
    }

    // MARK: - Compact 30s Dual-Track Sparkline
    private var sparklineCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Circle().fill(Color.blue).frame(width: 5, height: 5)
                    Text("下载")
                        .font(.system(size: 9.2, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 4) {
                    Circle().fill(Color.green).frame(width: 5, height: 5)
                    Text("上传")
                        .font(.system(size: 9.2, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                let peakText = "峰值 \(FormatUtils.formatSpeed(peakSpeed))"
                Text(peakText)
                    .font(.system(size: 9.2, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.22), value: peakText)
                    .foregroundStyle(.tertiary)
            }

            NetworkSparklineView(history: history, peakSpeed: peakSpeed)
                .frame(height: 44)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 11.5, style: .continuous)
                .fill(Color.primary.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 11.5, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.6)
                )
        )
    }

    // MARK: - Direct vs Proxy Comparison Reference
    private var comparisonCard: some View {
        let rawDirectDown = max(Int64(0), displayDownloadSpeed - proxyDownloadSpeed)
        let rawDirectUp = max(Int64(0), displayUploadSpeed - proxyUploadSpeed)
        let directDown = rawDirectDown < NetworkSpeedViewModel.noiseFloorBytesPerSec ? 0 : rawDirectDown
        let directUp = rawDirectUp < NetworkSpeedViewModel.noiseFloorBytesPerSec ? 0 : rawDirectUp
        let totalSpeed = max(Int64(1), displayDownloadSpeed + displayUploadSpeed)
        let proxyTotal = min(totalSpeed, max(Int64(0), proxyDownloadSpeed + proxyUploadSpeed))
        let directTotal = max(Int64(0), totalSpeed - proxyTotal)
        let directRatio: CGFloat = (displayDownloadSpeed + displayUploadSpeed) > 0
            ? CGFloat(Double(directTotal) / Double(totalSpeed))
            : 1.0

        return VStack(alignment: .leading, spacing: 4.5) {
            if isProxyConnected {
                HStack(spacing: 6) {
                    HStack(spacing: 3) {
                        Text("直连")
                            .font(.system(size: 9.2, weight: .medium))
                            .foregroundStyle(.secondary)
                        let directText = "↓\(FormatUtils.formatSpeed(directDown)) ↑\(FormatUtils.formatSpeed(directUp))"
                        Text(directText)
                            .font(.system(size: 9.2, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(.easeOut(duration: 0.22), value: directText)
                            .foregroundStyle(.cyan)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                    Spacer(minLength: 4)

                    HStack(spacing: 3) {
                        Text("代理")
                            .font(.system(size: 9.2, weight: .medium))
                            .foregroundStyle(.secondary)
                        let proxyText = "↓\(FormatUtils.formatSpeed(proxyDownloadSpeed)) ↑\(FormatUtils.formatSpeed(proxyUploadSpeed))"
                        Text(proxyText)
                            .font(.system(size: 9.2, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(.easeOut(duration: 0.22), value: proxyText)
                            .foregroundStyle(.purple)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.purple.opacity(0.45))
                            .frame(height: 4.5)
                        Capsule()
                            .fill(Color.cyan)
                            .frame(width: max(0, geo.size.width * directRatio), height: 4.5)
                            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: directRatio)
                    }
                }
                .frame(height: 4.5)
            } else {
                Text("未连接代理 · 当前 100% 为本机直连流量")
                    .font(.system(size: 9.8, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6.5)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.primary.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.6)
                )
        )
    }

    // MARK: - App-Dimension Speed Ranking List
    private var appsSection: some View {
        let maxAppSpeed = max(Int64(1), displayApps.map(\.totalSpeed).max() ?? 0)
        let maxAppSession = max(Int64(1), displayApps.map(\.sessionTotalBytes).max() ?? 0)
        let hasLiveTraffic = (displayApps.map(\.totalSpeed).max() ?? 0) >= NetworkSpeedViewModel.activeSpeedThreshold

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("应用网速排行")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("按 App 聚合 · 稳态防抖")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 2)

            if displayApps.isEmpty {
                VStack(spacing: 5) {
                    Image(systemName: "app.badge.checkmark")
                        .font(.system(size: 20))
                        .foregroundStyle(.tertiary)
                    Text("等待应用产生网络流量...")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("将自动统计各 App 通过物理网卡的实时网速")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        )
                )
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 5.5) {
                        ForEach(displayApps) { item in
                            let ratio: CGFloat = hasLiveTraffic
                                ? CGFloat(Double(item.totalSpeed) / Double(maxAppSpeed))
                                : CGFloat(Double(item.sessionTotalBytes) / Double(maxAppSession))
                            AppNetworkSpeedRow(item: item, ratio: ratio)
                        }
                    }
                    .padding(.vertical, 1)
                    .animation(.spring(response: 0.42, dampingFraction: 0.88), value: displayApps.map(\.id))
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - App Network Speed Row
private struct AppNetworkSpeedRow: View {
    let item: NetworkAppSpeedItem
    let ratio: CGFloat
    @State private var isHovered = false

    private var interfaceBadgeText: String {
        guard let first = item.interfaces.first else { return "—" }
        return item.interfaces.count > 1 ? "\(first) +\(item.interfaces.count - 1)" : first
    }

    var body: some View {
        HStack(spacing: 9) {
            SystemAppIconBadgeView(name: item.appName, path: item.appPath, size: 28)

            VStack(alignment: .leading, spacing: 3.5) {
                HStack(spacing: 5) {
                    Text(item.appName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    // 标注该 App 实际走流量使用的物理网卡
                    Text(interfaceBadgeText)
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background(
                            Capsule()
                                .fill(Color.primary.opacity(0.08))
                        )
                        .help(item.interfaces.joined(separator: ", "))

                    Spacer(minLength: 4)

                    if item.totalSpeed > 0 {
                        HStack(spacing: 5) {
                            if item.downloadSpeed > 0 {
                                Text("↓\(FormatUtils.formatSpeed(item.downloadSpeed))")
                                    .foregroundStyle(.blue)
                            }
                            if item.uploadSpeed > 0 {
                                Text("↑\(FormatUtils.formatSpeed(item.uploadSpeed))")
                                    .foregroundStyle(.green)
                            }
                        }
                        .font(.system(size: 9.8, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                    } else {
                        Text("空闲")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.tertiary)
                    }
                }

                // 动态占比条（使用 Capsule 严格裁切，避免换位动画时溢出卡片边界）
                let clampedRatio = min(1.0, max(0.0, ratio))
                Capsule()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 3.8)
                    .overlay(alignment: .leading) {
                        GeometryReader { geo in
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: item.totalSpeed >= NetworkSpeedViewModel.activeSpeedThreshold
                                            ? [.blue, .cyan]
                                            : [.secondary.opacity(0.55), .secondary.opacity(0.32)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(0, geo.size.width * clampedRatio), height: 3.8)
                                .animation(.easeOut(duration: 0.28), value: clampedRatio)
                        }
                    }
                    .clipShape(Capsule())

                HStack {
                    Text("累计 ↓ \(FormatUtils.formatBytes(item.sessionDownloadBytes))  ↑ \(FormatUtils.formatBytes(item.sessionUploadBytes))")
                        .font(.system(size: 9, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6.5)
        .background(
            RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                .fill(Color.primary.opacity(isHovered ? 0.085 : 0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                .strokeBorder(isHovered ? Color.accentColor.opacity(0.42) : Color.primary.opacity(0.09), lineWidth: 0.6)
        )
        .onHover { isHovered = $0 }
        .animation(.easeInOut(duration: 0.15), value: isHovered)
    }
}

// MARK: - Sparkline Smoothing State
@MainActor
private final class SparklineSmoothingState: ObservableObject {
    var smoothedPeak: Double = 1024
    var lastFrameTime: TimeInterval?

    /// 帧率无关指数阻尼逼近目标峰值，防止波峰滑出左侧时纵轴突然跳变。
    func updatePeak(target: Double, now: TimeInterval) -> Double {
        let clampedTarget = max(1024.0, target)
        guard let last = lastFrameTime else {
            lastFrameTime = now
            smoothedPeak = clampedTarget
            return smoothedPeak
        }
        let dt = min(0.2, max(0.0, now - last))
        lastFrameTime = now
        let factor = 1.0 - exp(-dt * 5.0)
        smoothedPeak += (clampedTarget - smoothedPeak) * factor
        return max(1024.0, smoothedPeak)
    }
}

// MARK: - 60fps Continuous Smooth Dual-Track Sparkline
private struct NetworkSparklineView: View {
    let history: [NetworkSpeedSamplePoint]
    let peakSpeed: Int64

    @StateObject private var smoothing = SparklineSmoothingState()

    private let windowDuration: TimeInterval = 28.0
    /// 略大于 0.5s 采样间隔，确保右边界外始终有已采好的下一个点无缝衔接滚动。
    private let scrollLag: TimeInterval = 0.65

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
            Canvas { context, size in
                let w = size.width
                let h = size.height
                guard w > 4, h > 4 else { return }

                // 背景虚线参考线
                for ratio in [0.33, 0.66] {
                    let y = h * ratio
                    var grid = Path()
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: w, y: y))
                    context.stroke(
                        grid,
                        with: .color(.primary.opacity(0.08)),
                        style: StrokeStyle(lineWidth: 0.5, dash: [3, 3])
                    )
                }

                guard history.count >= 2 else { return }

                let nowRef = timeline.date.timeIntervalSinceReferenceDate
                let rawRight = nowRef - scrollLag
                // 启动初期若最新采样点仍在缓冲右侧，平滑追赶最新点避免进入页面首秒空白
                let latestRef = history.last!.timestamp.timeIntervalSinceReferenceDate
                let oldestRef = history.first!.timestamp.timeIntervalSinceReferenceDate
                let visibleRightTime = oldestRef > rawRight ? latestRef : max(rawRight, min(latestRef, rawRight))
                let visibleLeftTime = visibleRightTime - windowDuration

                // 仅保留窗口及左右各 2s 缓冲内的点，确保曲线平滑进出左右边界
                let filtered = history.filter { sample in
                    let t = sample.timestamp.timeIntervalSinceReferenceDate
                    return t >= visibleLeftTime - 2.0 && t <= visibleRightTime + 2.0
                }
                guard filtered.count >= 2 else { return }

                let targetPeak = Double(max(Int64(1024), filtered.reduce(Int64(0)) { current, p in
                    max(current, max(p.downloadSpeed, p.uploadSpeed))
                }))
                let maxVal = smoothing.updatePeak(target: targetPeak, now: nowRef)

                let minY: CGFloat = 2.0
                let maxY: CGFloat = h - 2.0
                let usableH = max(1.0, maxY - minY)

                var downPoints: [CGPoint] = []
                var upPoints: [CGPoint] = []
                downPoints.reserveCapacity(filtered.count)
                upPoints.reserveCapacity(filtered.count)

                for sample in filtered {
                    let t = sample.timestamp.timeIntervalSinceReferenceDate
                    let x = w - CGFloat((visibleRightTime - t) / windowDuration) * w
                    let downRatio = min(1.0, max(0.0, Double(sample.downloadSpeed) / maxVal))
                    let upRatio = min(1.0, max(0.0, Double(sample.uploadSpeed) / maxVal))
                    downPoints.append(CGPoint(x: x, y: maxY - CGFloat(downRatio) * usableH))
                    upPoints.append(CGPoint(x: x, y: maxY - CGFloat(upRatio) * usableH))
                }

                // 下载曲线 + 平滑渐变面积填充
                let downCurve = Self.makeMonotoneCubicPath(points: downPoints, minY: minY, maxY: maxY)
                let downArea = Self.makeAreaPath(curve: downCurve, points: downPoints, baselineY: h)
                context.fill(
                    downArea,
                    with: .linearGradient(
                        Gradient(colors: [Color.blue.opacity(0.28), Color.blue.opacity(0.02)]),
                        startPoint: CGPoint(x: 0, y: 0),
                        endPoint: CGPoint(x: 0, y: h)
                    )
                )
                context.stroke(
                    downCurve,
                    with: .color(.blue),
                    style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
                )

                // 上传曲线 + 轻薄渐变面积填充
                let upCurve = Self.makeMonotoneCubicPath(points: upPoints, minY: minY, maxY: maxY)
                let upArea = Self.makeAreaPath(curve: upCurve, points: upPoints, baselineY: h)
                context.fill(
                    upArea,
                    with: .linearGradient(
                        Gradient(colors: [Color.green.opacity(0.16), Color.green.opacity(0.01)]),
                        startPoint: CGPoint(x: 0, y: 0),
                        endPoint: CGPoint(x: 0, y: h)
                    )
                )
                context.stroke(
                    upCurve,
                    with: .color(.green.opacity(0.92)),
                    style: StrokeStyle(lineWidth: 1.35, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .clipShape(Rectangle())
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .black, location: 0.06),
                    .init(color: .black, location: 1.0)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
        )
    }

    /// Fritsch-Carlson 单调三次 Hermite 样条插值：圆滑流畅且极值点不产生下沉穿底或过冲。
    private static func makeMonotoneCubicPath(points: [CGPoint], minY: CGFloat, maxY: CGFloat) -> Path {
        var path = Path()
        let n = points.count
        guard n >= 2 else { return path }

        path.move(to: points[0])
        if n == 2 {
            path.addLine(to: points[1])
            return path
        }

        // 1. 计算各段割线斜率与水平间距
        var dx = [CGFloat](repeating: 0, count: n - 1)
        var slopes = [CGFloat](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            let d = max(0.001, points[i + 1].x - points[i].x)
            dx[i] = d
            slopes[i] = (points[i + 1].y - points[i].y) / d
        }

        // 2. 计算单调切线：极值点切线置 0，单调区间采用加权调和均值并施加边界限制
        var tangents = [CGFloat](repeating: 0, count: n)
        tangents[0] = slopes[0]
        tangents[n - 1] = slopes[n - 2]
        for i in 1..<(n - 1) {
            let s0 = slopes[i - 1]
            let s1 = slopes[i]
            if s0 == 0 || s1 == 0 || (s0 > 0) != (s1 > 0) {
                tangents[i] = 0
            } else {
                let w1 = 2 * dx[i] + dx[i - 1]
                let w2 = dx[i] + 2 * dx[i - 1]
                tangents[i] = (w1 + w2) / (w1 / s0 + w2 / s1)
                let limit = 3 * min(abs(s0), abs(s1))
                if abs(tangents[i]) > limit {
                    tangents[i] = tangents[i] > 0 ? limit : -limit
                }
            }
        }

        // 3. 转换为三次贝塞尔控制点并夹紧纵向范围
        for i in 0..<(n - 1) {
            let p0 = points[i]
            let p1 = points[i + 1]
            let h = dx[i]
            let c1 = CGPoint(
                x: p0.x + h / 3.0,
                y: min(maxY, max(minY, p0.y + tangents[i] * h / 3.0))
            )
            let c2 = CGPoint(
                x: p1.x - h / 3.0,
                y: min(maxY, max(minY, p1.y - tangents[i + 1] * h / 3.0))
            )
            path.addCurve(to: p1, control1: c1, control2: c2)
        }

        return path
    }

    /// 闭合曲线下方区域用于渐变面积填充。
    private static func makeAreaPath(curve: Path, points: [CGPoint], baselineY: CGFloat) -> Path {
        guard let first = points.first, let last = points.last else { return Path() }
        var area = curve
        area.addLine(to: CGPoint(x: last.x, y: baselineY))
        area.addLine(to: CGPoint(x: first.x, y: baselineY))
        area.closeSubpath()
        return area
    }
}
