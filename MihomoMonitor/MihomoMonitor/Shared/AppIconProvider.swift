//
//  AppIconProvider.swift
//  MihomoMonitor
//
//  [架构层级] Shared / 资源缓存服务
//  [核心职责] 基于 macOS 系统工作区（NSWorkspace）提取应用原生高精度图标，支持最外层 .app 路径动态注册、精确名称/别名匹配（防止 "Code" 误劫持 "Codex" 等子串串台）与有界负缓存。
//  [关键类型] AppIconProvider（单例）
//  [依赖关系] 依赖 AppKit、Foundation；供 AppIconBadgeView、SystemAppIconBadgeView、ProcessResolver 共享使用。
//  [并发安全] 内部缓存与动态路径表均通过 NSLock 互斥锁保护，支持多线程并发访问。
//

import AppKit
import Foundation

nonisolated final class AppIconProvider: @unchecked Sendable {
    static let shared = AppIconProvider()

    private let lock = NSLock()
    private var iconCache: [String: NSImage] = [:]
    private var registeredPaths: [String: String] = [:]
    // 缺失图标缓存一分钟；允许后续安装/启动应用后重新发现，避免永久负缓存。
    private var missingUntil: [String: Date] = [:]

    private let knownAliases: [String: [String]] = [
        "VS Code": ["/Applications/Visual Studio Code.app", "Visual Studio Code", "Code"],
        "Visual Studio Code": ["/Applications/Visual Studio Code.app", "Visual Studio Code", "Code"],
        "Microsoft Edge": ["/Applications/Microsoft Edge.app", "Microsoft Edge"],
        "Google Chrome": ["/Applications/Google Chrome.app", "Google Chrome"],
        "DeepSeek": ["/Applications/DeepSeek.app", "DeepSeek"],
        "微信": ["/Applications/WeChat.app", "WeChat"],
        "WPS Office": ["/Applications/wpsoffice.app", "/Applications/WPS Office.app", "wpsoffice", "WPS Office"],
        "Telegram": ["/Applications/Telegram.app", "Telegram"],
        "Safari": ["/Applications/Safari.app", "Safari"],
        "ChatGPT": ["/Applications/ChatGPT.app", "ChatGPT"],
        "Codex": ["/Applications/Codex.app", "/Applications/ChatGPT.app"],
        "Codex (Aperitif)": ["/Applications/Codex.app", "/Applications/ChatGPT.app"],
        "Antigravity": ["/Applications/Antigravity.app", "Antigravity"],
        "Language Server": ["/Applications/Antigravity.app"],
        "AMPArtworkAgent": ["/System/Applications/Music.app"],
        "AMPLibraryAgent": ["/System/Applications/Music.app"],
        "Clash Verge": ["/Applications/Clash Verge.app", "Clash Verge"]
    ]

    private init() {}

    // MARK: - Pure Matching Helper (Testable)

    /// 忽略大小写的精确名称匹配（禁止子串 contains，彻底避免 "Code" 误劫持 "Codex"）。
    static func isExactAppNameMatch(_ candidate: String, target: String) -> Bool {
        let lhs = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        let rhs = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lhs.isEmpty, !rhs.isEmpty else { return false }
        return lhs.caseInsensitiveCompare(rhs) == .orderedSame
    }

    // MARK: - Dynamic Bundle Path Registration

    /// 由 ProcessResolver 等采集组件在解析到最外层 .app 真实路径时动态登记，并清除旧负缓存。
    func register(appName: String, bundlePath: String) {
        let cleanName = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPath = bundlePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !cleanPath.isEmpty else { return }

        lock.lock()
        registeredPaths[cleanName] = cleanPath
        missingUntil.removeValue(forKey: cleanName)
        lock.unlock()
    }

    // MARK: - Icon Lookup

    /// 显式路径优先，避免应用名的负缓存挡住后来可用的可执行文件图标。
    func icon(for appName: String, path: String?) -> NSImage? {
        if let path, !path.isEmpty {
            let key = appName + "\u{0}" + path
            lock.lock()
            let cached = iconCache[key]
            let missing = (missingUntil[key] ?? .distantPast) > Date()
            lock.unlock()
            if let cached { return cached }
            if !missing {
                if FileManager.default.fileExists(atPath: path) {
                    let icon = NSWorkspace.shared.icon(forFile: path)
                    saveCache(name: key, icon: icon)
                    return icon
                }
                saveMissing(key)
            }
        }
        return icon(for: appName)
    }

    /// 依次按动态注册路径 -> 精确别名 -> 运行中应用精确名 -> 标准安装目录查询应用图标。
    func icon(for appName: String) -> NSImage? {
        lock.lock()
        if let cached = iconCache[appName] {
            lock.unlock()
            return cached
        }
        if (missingUntil[appName] ?? .distantPast) > Date() {
            lock.unlock()
            return nil
        }
        let registeredPath = registeredPaths[appName]
        lock.unlock()

        // 1. Registered outer .app bundle path
        if let registeredPath, FileManager.default.fileExists(atPath: registeredPath) {
            let icon = NSWorkspace.shared.icon(forFile: registeredPath)
            saveCache(name: appName, icon: icon)
            return icon
        }

        // 2. Exact alias lookup (paths or exact running app name)
        let runningApps = NSWorkspace.shared.runningApplications
        if let aliases = knownAliases[appName] {
            for alias in aliases {
                if alias.hasPrefix("/") && FileManager.default.fileExists(atPath: alias) {
                    let icon = NSWorkspace.shared.icon(forFile: alias)
                    saveCache(name: appName, icon: icon)
                    return icon
                }
                for app in runningApps {
                    if let name = app.localizedName, Self.isExactAppNameMatch(name, target: alias), let icon = app.icon {
                        saveCache(name: appName, icon: icon)
                        return icon
                    }
                }
            }
        }

        // 3. Running applications (exact match on full name or name without trailing "(...)")
        let baseName = Self.stripParentheticalSuffix(appName)
        for app in runningApps {
            if let name = app.localizedName,
               (Self.isExactAppNameMatch(name, target: appName) || Self.isExactAppNameMatch(name, target: baseName)),
               let icon = app.icon {
                saveCache(name: appName, icon: icon)
                return icon
            }
        }

        // 4. Standard macOS application directories
        let candidateRoots = [
            "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
            "\(NSHomeDirectory())/Applications"
        ]
        for root in candidateRoots {
            let candidatePath = "\(root)/\(appName).app"
            if FileManager.default.fileExists(atPath: candidatePath) {
                let icon = NSWorkspace.shared.icon(forFile: candidatePath)
                saveCache(name: appName, icon: icon)
                return icon
            }
            if baseName != appName {
                let basePath = "\(root)/\(baseName).app"
                if FileManager.default.fileExists(atPath: basePath) {
                    let icon = NSWorkspace.shared.icon(forFile: basePath)
                    saveCache(name: appName, icon: icon)
                    return icon
                }
            }
        }

        saveMissing(appName)
        return nil
    }

    private static func stripParentheticalSuffix(_ raw: String) -> String {
        guard let idx = raw.range(of: " (")?.lowerBound else { return raw }
        let prefix = String(raw[..<idx]).trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix.isEmpty ? raw : prefix
    }

    /// 有界负缓存，避免历史进程名随长期运行无限累积。
    private func saveMissing(_ key: String) {
        lock.lock()
        if missingUntil.count >= 512 { missingUntil = missingUntil.filter { $0.value > Date() } }
        if missingUntil.count >= 512 { missingUntil.removeAll(keepingCapacity: true) }
        missingUntil[key] = Date().addingTimeInterval(60)
        lock.unlock()
    }

    private func saveCache(name: String, icon: NSImage) {
        lock.lock()
        iconCache[name] = icon
        missingUntil.removeValue(forKey: name)
        lock.unlock()
    }
}
