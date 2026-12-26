<div align="center">
  <img src="docs/app-icon.png" width="128" alt="EZuninstall 应用图标">
  <h1>EZuninstall</h1>
  <p>在 Spotlight 里一键卸载，移到废纸篓后再帮你清理干净。</p>
  <p>把 <a href="https://github.com/GundamDr1ver/clafteruninstall">clafteruninstall</a> 的废纸篓残留清理，与 <a href="https://github.com/GundamDr1ver/spotlight-uninstall">spotlight-uninstall</a> 的聚焦搜索卸载，合并成一个原生 macOS 后台工具。</p>
  <p><code>macOS 14+</code> · <code>Swift 5.9</code> · <code>AppKit + SwiftUI</code></p>
</div>

![EZuninstall 主窗口](docs/screenshots/dashboard.png)

## 功能

- **聚焦搜索助手**：Spotlight 中只出现唯一的 App 结果时，在结果行旁悬浮一个「卸载」按钮。确认后核对应用名称与路径，把 App 移到废纸篓；不会自动结束正在运行的应用。
- **废纸篓监测**：用 FSEvents 监听 `/Applications` 与 `~/Applications`。App 被移到废纸篓后，自动找出它的配置、缓存、容器、偏好设置、日志与启动项。
- **清除残留**：所有候选文件默认选中，但只有你确认后才处理；优先通过访达移到废纸篓，保留「放回原处」。用户目录下失败的文件可用完全磁盘访问权限重试，系统目录可按提示授权管理员删除。
- **统一控制台**：两个监测默认同时开启，可分别关闭；集中管理辅助功能、登录时启动和完全磁盘访问入口。
- **本地优先**：不保存搜索内容，不连接网络，没有账号和遥测。

两个入口共用同一个 App 生命周期和残留清理流程。通过聚焦搜索卸载成功后，会直接进入残留清理；即使关闭了「废纸篓监测」，这条流程仍然可用。默认两者同时开启时，同一个 Bundle ID 的清理提示会自动去重。

### 清理面板

![EZuninstall 清理面板](docs/screenshots/cleanup.png)

## 安装

需要 macOS 14 或更新版本，以及 Xcode 命令行工具（`swift`、`swiftc`、`codesign`、`ditto`）。

```bash
git clone https://github.com/GundamDr1ver/EZuninstall.git
cd EZuninstall
./build.sh install
```

- `./build.sh`：运行单元测试、构建 Release、生成图标与 Ad-hoc 签名，并打包到 `dist/EZuninstall-1.0.0.zip`。
- `./build.sh install`：把构建结果安装到 `~/Applications/EZuninstall.app` 并打开。
- `./build.sh install /Applications`：安装到 `/Applications`（可能需要管理员权限）。

这是本地构建的 Ad-hoc 签名 App，不含 Developer ID 公证。从网络下载的压缩包如果被 Gatekeeper 拦截，请先在「系统设置 › 隐私与安全性」中允许打开，或直接在本机执行上面的构建命令。

> 如果之前安装过两个旧项目：新版安装脚本会结束仍在运行的旧进程，但不会删除旧 App 或旧登录项。确认新版可用后，请在「系统设置 › 通用 › 登录项」中移除旧版，并删除不再使用的旧 App，避免重复提示。

## 使用

1. 打开 EZuninstall 后，控制台会显示两项监测的状态，默认都是开启的。
2. 使用聚焦搜索助手需要先点「去授权」，在「系统设置 › 隐私与安全性 › 辅助功能」中允许 EZuninstall。授权后状态会自动刷新。
3. 在 Spotlight 搜索某个 App，唯一结果旁会出现红色「卸载」胶囊按钮。点击它、核对路径，再点「移到废纸篓」。
4. 也可以直接把 App 拖到废纸篓。经过约 1.5 秒确认（排除自更新）后，右上角会弹出清理面板。
5. 是否清理、清理哪些项目，始终由你确认。不需要清理时点「暂不清理」即可。

### 权限

| 权限 | 是否必需 | 用途 |
| --- | --- | --- |
| 辅助功能 | 仅聚焦搜索助手需要 | 读取 Spotlight 的唯一 App 结果与提示文字，定位悬浮按钮 |
| 登录时自动启动 | 可选 | 在控制台内手动打开；登录后静默运行，不弹窗口 |
| 完全磁盘访问 | 可选 | 清理其他应用的受保护容器；失败项目仍会保留在原处 |
| 自动化 → 访达 | 首次清理时可能询问 | 通过访达把选中的残留移到废纸篓，保留「放回原处」 |

`完全磁盘访问` 和 `自动化` 的授权完成后，可能需要重新打开一次 App 或重新触发清理。

### 后台行为

- 只要还有任一监测处于开启状态，关闭窗口后 App 会转入后台继续工作，隐藏 Dock 图标与菜单栏图标；从访达或 Spotlight 再次打开 EZuninstall 即可回到控制台。
- 两项监测都关闭时，关闭窗口会退出进程。
- `⌘Q`、菜单「退出 EZuninstall」和控制台底部的「退出 EZuninstall」会直接退出；不会自动关闭「登录时自动启动」，下次登录仍会启动。
- 「登录时自动启动」不再像旧版那样在首次运行时自动注册，改由你在控制台显式开启。

## 工作方式

```
Spotlight 结果 ── AX 轮询 ── 唯一 App 名称解析 ── 路径校验 ── 用户确认
                                                            │
                                                   移到废纸篓 ──┐
                                                            ▼
用户把 App 拖到废纸篓 ── FSEvents 监听 ──────────── App 移除确认
                                                            │
                             扫描 Bundle ID / 名称 / 厂商目录 / 容器
                                                            │
                                             右上角清理面板 ── 用户勾选确认
                                                            │
                                        访达 / FileManager → 移到废纸篓
```

- 只处理 `/Applications` 和 `~/Applications` 下的普通 `.app`；系统应用、本工具自身、符号链接、嵌套 App、名称无法唯一匹配的结果都不会显示卸载按钮。
- App 移走后会等待 1.5 秒，排除自更新先删后建；若同一 Bundle ID 仍在别处存在，则不当作卸载。图标在移动前缓存，避免移到废纸篓后读不到。
- 残留匹配以 Bundle ID 为主，同时覆盖 Bundle 名称、厂商子目录、Group Containers 与 `~/.config/<name>`；匹配逻辑本来就是启发式的，所以每次操作都保留人工勾选。
- Spotlight 的辅助功能结构不是公开 API；当前 identifier 在 macOS 27.3 上验证，系统界面变化后可能需要适配。

## 开发

```bash
swift test                 # 单元测试
./build.sh                 # 测试 + Release 构建 + 打包
SKIP_TESTS=1 ./build.sh    # 跳过测试的快速构建
```

主要源码：

- `Sources/EZuninstall/SpotlightAssistant.swift`：Spotlight 辅助功能读取、悬浮按钮与卸载确认
- `Sources/EZuninstall/AppRemovalMonitor.swift`：FSEvents 废纸篓监测
- `Sources/EZuninstall/LeftoverScanner.swift`：残留扫描与移到废纸篓
- `Sources/EZuninstall/CleanupPrompt.swift`：清理面板
- `Sources/EZuninstall/AppState.swift`：偏好设置、权限与登录项
- `Sources/EZuninstall/MainView.swift`、`DesignSystem.swift`：统一后的控制台与视觉系统
- `Sources/EZuninstall/AppDelegate.swift`：生命周期与两个监测的协调

调试参数（从 `.app/Contents/MacOS/EZuninstall` 调用）：

```bash
--scan <App.app>              打印某个 App 会被扫描到的残留文件
--preview-cleanup <App.app>   打开演示清理面板，不会实际删除
--inspect                     打印登录项、辅助功能状态和当前 Spotlight 结果
--set-login on|off            直接注册或移除登录项（用于排查与自动化）
--snapshot <目录>             把当前窗口渲染为 PNG（用于 README 截图）
```

测试覆盖名称规范化、路径边界、符号链接、名称歧义、按钮布局、登录启动判定、Info.plist 读取，以及 Bundle ID / 名称 / 厂商目录 / 容器的残留匹配。

## 已知限制

- Spotlight 的界面结构依赖系统实现，macOS 更新可能改变辅助功能 identifier；这属于已知风险，不是公开稳定的接口。
- 残留扫描可能漏掉名称完全无关的配置，也可能因短名称或相似名称命中其他项目；界面会展示完整路径和大小，请确认后再清理。
- 清理其他应用的沙盒容器需要完全磁盘访问权限；`/Library` 下的项目需要管理员授权。
- 通过访达执行时保留「放回原处」；回退到 `FileManager.trashItem` 或管理员删除时，该系统元数据可能不完整。
- 未做 Developer ID 签名、公证或自动更新；最低部署目标为 macOS 14，实际界面验证环境为 macOS 27.3（Apple Silicon）。

## 许可证

沿用两个源项目的 **MIT + NO CLAUDE License（MITNC-1.0）**，详见 [LICENSE](LICENSE)。头部 GitHub 图标来自 GitHub Octicons，第三方声明见 [NOTICE.md](NOTICE.md)。原项目历史已通过一个合并提交保留在本仓库中。

原始项目：[GundamDr1ver/clafteruninstall](https://github.com/GundamDr1ver/clafteruninstall)、[GundamDr1ver/spotlight-uninstall](https://github.com/GundamDr1ver/spotlight-uninstall)。
