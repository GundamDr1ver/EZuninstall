# clafteruninstall

macOS 后台小工具：当应用被移到废纸篓时，在屏幕右上角（菜单栏下方）弹出提示，列出该应用残留的配置 / 缓存文件，可逐个勾选或全选，点击「确定」移到废纸篓，「取消」则不做任何操作。

## 构建与安装

```bash
./build.sh                 # 生成 build/clafteruninstall.app
./build.sh install         # 构建、复制到 ~/Applications 并启动（避免从 /Applications 拖拽时默认创建替身）
./build.sh install /Applications  # 也可以显式安装到 /Applications
```

需要 macOS 13+、Xcode 命令行工具。

## 行为

- 打开应用：只显示一个窗口（图标、名称、版本、GitHub 链接、「启动 / 停止」按钮）。
- 关闭窗口 / ⌘Q：运行中退到后台继续监控，**无 Dock 图标、无菜单栏图标**；再次从 Dock 历史、Spotlight 或访达打开即可回到窗口。
- 运行时会注册为登录项（开机后台自启，不弹窗口）。
- 点击「停止」：立即停止监控并取消登录项，此时关闭窗口才会真正退出进程。

## 检测原理

用 FSEvents 监听 `/Applications` 与 `~/Applications`，预先缓存每个 `.app` 的 Bundle ID 与名称；`.app` 消失 1.5 秒后仍不存在（排除自更新）即判定为被卸载。无需「完全磁盘访问权限」。

扫描范围：`~/Library` 下的 Application Support、Caches、Containers、Group Containers、Preferences(ByHost)、Saved Application State、HTTPStorages、WebKit、Cookies、Logs、LaunchAgents、Application Scripts，`/Library` 下对应目录（需管理员授权删除），`/var/folders` 用户缓存，以及 `~/.config/<name>`。

> 删除其他应用的沙盒容器（`~/Library/Containers`）可能需要在「系统设置 › 隐私与安全性 › 完全磁盘访问权限」中授权本应用。

## 调试参数

```bash
clafteruninstall.app/Contents/MacOS/clafteruninstall --scan /Applications/Foo.app            # 打印检索结果
clafteruninstall.app/Contents/MacOS/clafteruninstall --preview-cleanup /Applications/Foo.app # 演示弹框（不会删除）
```

仓库地址：https://github.com/GundamDr1ver/clafteruninstall（可在 `Sources/clafteruninstall/AppState.swift` 的 `AppMeta.repoURL` 中修改）。
