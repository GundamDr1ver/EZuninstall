<div align="center">
  <img src="docs/app-icon.png" width="120" alt="EZuninstall 图标">
  <h1>EZuninstall</h1>
  <p>适用于 macOS 的 Spotlight 卸载助手与废纸篓残留清理工具。</p>
  <p><code>macOS 14+</code> · <code>Swift 5.9+</code> · <code>SwiftUI / AppKit</code></p>
</div>

EZuninstall 合并了 [spotlight-uninstall](https://github.com/GundamDr1ver/spotlight-uninstall) 的 Spotlight 卸载入口，以及 [clafteruninstall](https://github.com/GundamDr1ver/clafteruninstall) 的废纸篓监测和残留清理。两项监测在同一个控制台中独立开关，并共用确认与清理流程。两个原项目的 Git 提交历史已保留在本仓库中。

## 功能

- **Spotlight 卸载**：Spotlight 仅显示一个应用结果时，在该结果旁显示“卸载”按钮。用户确认并核对应用路径后，应用被移到废纸篓。
- **废纸篓监测**：通过 FSEvents 监听 `/Applications` 和 `~/Applications`，发现应用被移走后扫描其配置、缓存、容器、偏好设置、日志和启动项。
- **残留清理**：所有候选项由用户确认；清理操作优先通过访达移到废纸篓，以保留“放回原处”功能。
- **统一控制台**：提供监测开关、辅助功能授权、登录时自动启动和完全磁盘访问入口。
- **本地处理**：不保存搜索内容，不连接网络，不包含遥测。

## 界面

界面依据 Apple [Human Interface Guidelines — Layout](https://developer.apple.com/design/human-interface-guidelines/layout) 重新设计：使用系统分组表单、标准标题栏与控件、系统字体和语义色，将内容按「状态／监测／权限与启动／本机处理」分组并统一左对齐。控制台采用单一纵向阅读流，内容最大宽度为 680 点，窗口可缩放并会记住窗口大小；清理面板位于屏幕顶部居中，红色主按钮仅用于“移到废纸篓”这一破坏性操作。浅色与深色外观均随系统切换。

![EZuninstall 控制台](docs/screenshots/dashboard.png)

![EZuninstall 清理面板](docs/screenshots/cleanup.png)

## 安装

需要 macOS 14 或更新版本，以及 Xcode 命令行工具（`swift`、`swiftc`、`codesign`、`ditto`）。

```bash
git clone https://github.com/GundamDr1ver/EZuninstall.git
cd EZuninstall
./build.sh install
```

- `./build.sh`：运行测试、构建 Release、生成图标并完成 Ad-hoc 签名，输出 `dist/EZuninstall-1.0.0.zip`。
- `./build.sh install`：构建并安装到 `~/Applications/EZuninstall.app`，随后打开应用。
- `./build.sh install /Applications`：安装到指定目录；`/Applications` 可能需要管理员权限。

本项目的构建产物未经 Developer ID 签名或公证。若从网络下载后被 Gatekeeper 拦截，请在“系统设置 › 隐私与安全性”中允许打开，或从源码构建。

`./build.sh install` 会结束仍在运行的旧版进程，但不会删除旧版 App 或旧登录项。确认新版可用后，请手动移除旧版，避免重复提示。

## 使用

1. 打开 EZuninstall。两项监测默认开启，可在控制台中分别关闭。
2. 使用 Spotlight 助手前，点击“去授权…”，并在“系统设置 › 隐私与安全性 › 辅助功能”中允许 EZuninstall。授权状态会自动刷新。
3. 在 Spotlight 中搜索应用。仅显示唯一应用结果时，结果旁会出现红色“卸载”按钮；点击后确认路径，再选择“移到废纸篓”。
4. 也可直接将应用拖到废纸篓。约 1.5 秒后，屏幕上方会显示残留清理面板。
5. 选择需要清理的项目；不需要时点击“暂不清理”。

### 权限

| 权限 | 是否必需 | 用途 |
| --- | --- | --- |
| 辅助功能 | 仅 Spotlight 助手需要 | 读取 Spotlight 的唯一应用结果与提示文字，并定位悬浮按钮 |
| 登录时自动启动 | 可选 | 在控制台中手动开启；登录后在后台静默运行 |
| 完全磁盘访问 | 可选 | 清理其他应用的受保护容器；失败项目仍保留在原处 |
| 自动化 → 访达 | 首次清理时可能询问 | 通过访达将选中的残留移到废纸篓，以保留“放回原处”功能 |

完全磁盘访问和自动化授权完成后，可能需要重新打开应用或重新触发清理。

### 后台运行

- 任一监测开启时，关闭窗口后应用转入后台继续监测，并隐藏 Dock 与菜单栏图标；再次从访达或 Spotlight 打开即可恢复控制台。
- 两项监测均关闭时，关闭窗口会退出进程。
- `⌘Q` 或菜单“退出 EZuninstall”会直接退出，但不会关闭“登录时自动启动”。
- “登录时自动启动”默认关闭，需在控制台中显式开启。

## 开发

```bash
swift test                  # 运行单元测试
./build.sh                  # 测试、Release 构建并打包
SKIP_TESTS=1 ./build.sh     # 跳过测试的快速构建
```

主要源码位于 `Sources/EZuninstall/`：

| 文件 | 职责 |
| --- | --- |
| `SpotlightAssistant.swift` | Spotlight 辅助功能读取、悬浮按钮和卸载确认 |
| `AppRemovalMonitor.swift` | FSEvents 废纸篓监测、移除确认和图标缓存 |
| `LeftoverScanner.swift` | 残留扫描及清理 |
| `CleanupPrompt.swift` | 清理面板与重复提示抑制 |
| `AppState.swift` | 偏好设置、权限和登录项状态 |
| `MainView.swift` | 控制台与状态概览 |
| `AppDelegate.swift` | 应用生命周期与两项监测的协调 |

调试参数（从 `.app/Contents/MacOS/EZuninstall` 调用）：

```text
--scan <App.app>              打印指定应用的残留文件
--preview-cleanup <App.app>   打开演示清理面板，不实际删除
--inspect                     打印登录项、辅助功能状态和当前 Spotlight 结果
--set-login on|off            注册或移除登录项
--snapshot <目录>             将当前窗口渲染为 PNG
--appearance light|dark       配合 --snapshot 验证外观
--window-size 540x520         配合 --snapshot 验证窗口缩放
```

测试覆盖名称规范化、路径边界、符号链接、名称歧义、按钮布局、登录启动判定、Info.plist 读取、控制台状态文案，以及按 Bundle ID、名称、厂商目录和容器匹配残留文件。

## 已知限制

- Spotlight 的辅助功能结构不是公开 API。当前实现已在 macOS 27.3 上验证，系统界面变更后可能需要适配。
- 残留匹配是启发式规则，可能漏掉名称无关的配置，也可能命中名称相似的其他项目。请核对完整路径和大小后再清理。
- 清理其他应用的沙盒容器通常需要完全磁盘访问权限；`/Library` 下的项目需要管理员授权。
- 当前构建为本地 Ad-hoc 签名，不含 Developer ID 公证或自动更新。最低部署目标为 macOS 14，实际界面验证环境为 macOS 27.3（Apple Silicon）。

## 许可证

本项目采用 [MIT + No Capture License（MITNC-1.1）](https://github.com/the-shop/mitnc)，完整协议文本见 [LICENSE](LICENSE)。该协议为 source-available，并非 OSI 认可的开源许可证。

原始项目：[GundamDr1ver/spotlight-uninstall](https://github.com/GundamDr1ver/spotlight-uninstall)、[GundamDr1ver/clafteruninstall](https://github.com/GundamDr1ver/clafteruninstall)。
