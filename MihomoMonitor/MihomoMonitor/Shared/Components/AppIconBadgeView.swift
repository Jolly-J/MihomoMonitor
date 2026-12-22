//
//  AppIconBadgeView.swift
//  MihomoMonitor
//
//  [架构层级] Shared / Components / UI 组件
//  [核心职责] 代理流量模块通用的应用图标渲染组件，支持传入应用名称自动检索原生图标，无图标时按进程类型优雅降级为语义化玻璃态 SF Symbols 徽章（CLI 开发工具 / 系统后台服务 / 网络未知进程）。
//  [关键类型] AppIconBadgeView
//  [依赖关系] 依赖 SwiftUI、AppKit、AppIconProvider
//  [并发安全] SwiftUI 视图，主线程渲染。
//

import SwiftUI
import AppKit

// MARK: - SwiftUI App Icon View
struct AppIconBadgeView: View {
    let appName: String
    let size: CGFloat

    init(appName: String, size: CGFloat = 26) {
        self.appName = appName
        self.size = size
    }

    var body: some View {
        if let nsImage = AppIconProvider.shared.icon(for: appName) {
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            Self.fallbackBadge(for: appName, size: size)
        }
    }

    // MARK: - Semantic Glass Fallback Badges (Shared with SystemAppIconBadgeView)
    static func fallbackBadge(for name: String, size: CGFloat) -> some View {
        let style = styleForProcess(name)
        return ZStack {
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [style.tint.opacity(0.24), style.tint.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .strokeBorder(style.tint.opacity(0.28), lineWidth: 0.6)
                )
            Image(systemName: style.symbol)
                .font(.system(size: size * 0.48, weight: .semibold))
                .foregroundStyle(style.tint)
        }
        .frame(width: size, height: size)
    }

    private static func styleForProcess(_ name: String) -> (symbol: String, tint: Color) {
        let lower = name.lowercased()

        // 1. CLI / Developer tools / Language servers
        let cliTokens = [
            "curl", "git", "python", "node", "zsh", "bash", "ssh", "brew",
            "dart", "swift", "go", "cargo", "java", "ruby", "npm", "pnpm",
            "uv", "mcp", "language_server", "language server"
        ]
        if cliTokens.contains(where: { lower == $0 || lower.contains($0) }) {
            return ("terminal.fill", .teal)
        }

        // 2. macOS system daemons & XPC agents
        let daemonNames: Set<String> = [
            "cloudd", "nsurlsessiond", "trustd", "rapportd", "apsd",
            "sharingd", "identityservicesd", "remotepairingd", "mdnsresponder",
            "bird", "configd", "softwareupdated"
        ]
        if lower.hasSuffix("agent") || lower.hasSuffix("daemon") || lower.hasSuffix("service") || daemonNames.contains(lower) {
            return ("gearshape.2.fill", .indigo)
        }

        // 3. Aggregated network traffic bucket
        if name == "系统/其他" || name == "系统 / 其他" || name == "系统 / 内核" {
            return ("network", .blue)
        }

        // 4. Generic fallback
        return ("cube.fill", .secondary)
    }
}
