<div align="center">

<img src="docs/logo.png?v=0.3.0" alt="Mihomo Monitor Logo" width="130" />

# Mihomo Monitor
### 专注「代理流量」与「本机网速 / 系统性能」的 macOS 菜单栏工具

<p>
  <img src="https://img.shields.io/badge/Version-v0.3.0-blue" alt="Version" />
  <img src="https://img.shields.io/badge/Platform-macOS%2026%2B%20%7C%20Liquid%20Glass-lightgrey?logo=apple" alt="macOS" />
  <img src="https://img.shields.io/badge/Swift-5%20%2F%206-orange?logo=swift" alt="Swift" />
  <img src="https://img.shields.io/badge/UI-SwiftUI%20%2B%20AppKit-cyan?logo=swift" alt="SwiftUI" />
  <img src="https://img.shields.io/badge/License-MIT-purple" alt="License" />
</p>

**走代理的账本、走网卡的网速、整机 CPU 与内存，一瞥看清。**  
常驻 Mac 菜单栏，全新 **液态猫精灵「Mimo」** 同源动态 Logo + **Liquid Glass 跨菜单栏动效**，纯原生 Swift / Darwin C 接口打造，轻量、丝滑、零子进程耗电。

[📥 下载 v0.3.0 DMG 安装包](https://github.com/Jolly-J/MihomoMonitor/releases/download/v0.3.0/MihomoMonitor-v0.3.0.dmg) · [🖥️ 界面预览](#-界面预览) · [✨ 功能特点](#-功能特点) · [📖 动效原理解析](docs/菜单栏弹窗动效原理解析.md)

</div>

---

## 🖥️ 界面预览

### 实机动态演示（v0.3.0）

<div align="center">
  <img src="docs/demo.gif" alt="Mihomo Monitor v0.3.0 实机动态演示" width="320" />
</div>

<br />

### 三大工作模式实机截图

<table>
  <tr>
    <td align="center" width="33%">
      <strong>🌐 代理流量</strong><br /><br />
      <img src="docs/screenshot-proxy.jpg" alt="代理流量模式" width="240" />
    </td>
    <td align="center" width="33%">
      <strong>📈 本机网速（非代理）</strong><br /><br />
      <img src="docs/screenshot-network.jpg" alt="本机网速模式" width="240" />
    </td>
    <td align="center" width="33%">
      <strong>⚙️ 系统监控</strong><br /><br />
      <img src="docs/screenshot-system.jpg" alt="系统监控模式" width="240" />
    </td>
  </tr>
</table>

---

## 💡 为什么做这个项目？

我是个编程爱好者，这也是一个日常 **Vibe Coding** 出来的实用小工具。

最初的起因很单纯：平时写代码、折腾各种 AI 工具和 Agent，它们经常在后台频繁发送长上下文或抓取网页，流量跑得飞快，却不知道具体是哪个应用占用了多少。现有的代理软件大多只能看一眼瞬时速率，关掉窗口历史记录就没了；系统自带的活动监视器又把国内直连和出海代理混在一起，根本分不清真实的代理账本。

所以就有了这个小工具：
- **代理流量页**：自动过滤 Direct / Reject，只记录走代理出海的真实流量账本；
- **本机网速页**：直接采集物理网卡（自动排除 `utun*` 虚拟隧道），按 App 维度看实时直连/总网速与网卡归属；
- **系统监控页**：用纯原生 Darwin 内核接口实时看全核 CPU 与物理内存排行。

---

## ✨ 功能特点

- **三位一体动态 Logo「液态猫精灵 Mimo」**：状态栏线框模板图标、跨菜单栏下落充色变身图标、展开后 60fps 实时动态图标与全套 `AppIcon` 共享同一套几何轮廓；支持连续相位呼吸、自然眨眼、**随实时网速平滑变速且绝不中断的能量光波**、**眼睛与身体 2.5D 阻尼跟随鼠标**（零隐私权限）、离线待机态以及悬停笑眼 / 点击歪头互动。
- **跨菜单栏动效与 Liquid Glass 质感 UI**：自定义无边框透明 `NSPanel` 突破菜单栏边界，顶部透明覆盖带点击穿透、收起箭头平滑淡入淡出、标题胶囊错峰入场，详见 [菜单栏弹窗动效原理解析](docs/菜单栏弹窗动效原理解析.md)。
- **只统计代理流量**：自动过滤 Direct 直连与 Reject，100% 专注走代理出海的流量消耗；支持按「应用」「域名」「节点」「活跃连接」四个维度查看，数据保存在本地 SQLite（WAL 模式，断电不丢）。
- **本机 App 级非代理实时网速监控**：基于纯原生 Darwin `sysctl`（`NET_RT_IFLIST2`）与 `NetworkStatistics.framework` 采集活跃物理网卡总速率与 App 级流量（标注所用网卡如 `en0`），搭配 **60fps 连续滚动圆滑波形图**、**EMA 平滑数字**与**三层稳态迟滞防抖排行**（杜绝几 KB/s 小包抖动乱窜）。
- **精准应用归因与图标匹配**：自动提取嵌套子进程（如 `Codex`、`Language Server`）的最外层 `.app` 归属并动态注册图标；移除模糊子串匹配防止图标串台；无 `.app` 的命令行工具与系统守护进程升级为语义化玻璃徽章。
- **原生系统性能监控**：基于纯原生 Darwin C 接口（零子进程），按需采集全核 CPU 绝对利用率、物理内存真实用量与 Top 进程排行，面板收起立即暂停。
- **开箱即用**：自动探测并连接本地 Mihomo 的 Unix Socket 或 HTTP API，无需手动配置端口或安装证书。

---

## 🤝 欢迎共创

目前项目处于 **v0.3.0** 阶段：
- **代理流量目前适配 Mihomo 内核**（测试基于开启服务模式的 Clash Verge Rev）；
- **本机网速与系统监控独立运行**，未连接代理时也可直接使用。

如果你平时用别的客户端或内核（如 Sing-box 等），或者有更好的交互想法，非常欢迎提 Issue 或 PR 一起交流共创！

---

## 📦 下载与使用

1. 在 [GitHub Releases 页面](https://github.com/Jolly-J/MihomoMonitor/releases/tag/v0.3.0) 下载最新安装文件：
   - **[MihomoMonitor-v0.3.0.dmg](https://github.com/Jolly-J/MihomoMonitor/releases/download/v0.3.0/MihomoMonitor-v0.3.0.dmg)**（DMG 镜像安装包，推荐）
   - **[MihomoMonitor-v0.3.0.zip](https://github.com/Jolly-J/MihomoMonitor/releases/download/v0.3.0/MihomoMonitor-v0.3.0.zip)**（绿色免安装版）
2. 双击打开 DMG，将 **MihomoMonitor** 拖到 **Applications（应用程序）**。
3. 打开运行即可在顶部菜单栏看到 **Mimo 小猫图标**。

> 💡 **关于首次打开与开发者提示**：  
> 纯个人开源项目，没有购买每年 99 刀的苹果开发者证书。首次打开时若 macOS 提示「无法验证开发者」：  
> 1. 打开 **「系统设置」→「隐私与安全性」**，找到 MihomoMonitor 提示并点击 **「仍要打开」**；  
> 2. 或者在访达的应用程序文件夹中 **右键 →「打开」** 并在弹窗中确认即可。  
> 
> 软件 100% 纯本地运行且完全开源，绝无任何数据上报。

---

## 🛠️ 本地调试

```bash
git clone https://github.com/Jolly-J/MihomoMonitor.git
cd MihomoMonitor
open "MihomoMonitor/MihomoMonitor.xcodeproj"
```

双击工程用 Xcode 打开，按 `⌘ + R` 即可直接编译运行。运行回归测试套件：

```bash
bash Tests/run-regressions.sh
```

本地数据库默认保存在：  
`~/Library/Application Support/MihomoMonitor/monitor.db`

---

## 📄 开源许可

本项目基于 [MIT License](LICENSE) 开源。
