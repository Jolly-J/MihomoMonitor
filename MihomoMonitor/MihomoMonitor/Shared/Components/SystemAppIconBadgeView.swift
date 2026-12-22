//
//  SystemAppIconBadgeView.swift
//  MihomoMonitor
//
//  [架构层级] Shared / Components / UI 组件
//  [核心职责] 系统性能监控与本机网速共用的进程图标展示视图，优先使用 .app 真实图标；对于无独立 .app 包的后台守护进程或命令行工具，统一复用优雅的语义化玻璃徽章。
//  [关键类型] SystemAppIconBadgeView
//  [依赖关系] 依赖 SwiftUI、AppKit、AppIconProvider、AppIconBadgeView
//  [并发安全] SwiftUI 视图，主线程渲染。
//

import SwiftUI
import AppKit

struct SystemAppIconBadgeView: View {
    let name: String
    let path: String?
    let size: CGFloat

    var body: some View {
        let resolvedImage: NSImage? = {
            // 若路径指向明确 .app Bundle，优先直接读取该 Bundle 的高精度图标
            if let path, path.lowercased().hasSuffix(".app") {
                return AppIconProvider.shared.icon(for: name, path: path)
            }
            // 否则先按精确名称与已知别名查找（例如 AMPArtworkAgent -> Music.app），避免 CLI 显示黑底 exec 图标
            return AppIconProvider.shared.icon(for: name)
        }()

        Group {
            if let resolvedImage {
                Image(nsImage: resolvedImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                AppIconBadgeView.fallbackBadge(for: name, size: size)
            }
        }
    }
}
