import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let state = AppState.shared
    private let monitor = AppRemovalMonitor()
    private let prompt = CleanupPromptController()
    private let spotlight = SpotlightAssistant()

    private var window: NSWindow?
    private var statusTimer: Timer?
    private var launchedAsLoginItem = false

    // MARK: - 生命周期

    func applicationWillFinishLaunching(_ notification: Notification) {
        launchedAsLoginItem = isLoginLaunch(NSAppleEventManager.shared().currentAppleEvent)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = buildMenu()

        monitor.onAppRemoved = { [weak self] info, icon in
            self?.prompt.enqueue(info, icon: icon)
        }
        spotlight.onUninstalled = { [weak self] info, icon in
            self?.prompt.enqueue(info, icon: icon)
        }
        state.onSettingsChanged = { [weak self] in self?.applyMonitoring() }
        startStatusTimer()

        if handleCommandLine() { return }

        applyMonitoring()
        // 作为登录项后台启动时不弹窗口。
        if !(launchedAsLoginItem && state.hasActiveMonitoring) {
            showMainWindow()
        }
    }

    /// 再次从 Finder / Spotlight 打开时触发。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        closeWindow()
        return false
    }

    // MARK: - 监控与状态

    private func applyMonitoring() {
        if state.trashMonitoringEnabled {
            monitor.start()
        } else {
            monitor.stop()
        }
        spotlight.setEnabled(state.spotlightEnabled)
    }

    private func startStatusTimer() {
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.state.refreshStatus() }
        }
        RunLoop.main.add(timer, forMode: .common)
        statusTimer = timer
    }

    // MARK: - 窗口

    func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        if window == nil {
            let rootView = MainView(onQuit: { [weak self] in self?.quitApplication() })
                .environmentObject(state)
            let host = NSHostingController(rootView: rootView)
            let newWindow = NSWindow(contentViewController: host)
            newWindow.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            newWindow.titlebarAppearsTransparent = true
            newWindow.titleVisibility = .hidden
            newWindow.title = AppMeta.name
            newWindow.isMovableByWindowBackground = true
            newWindow.isReleasedWhenClosed = false
            newWindow.delegate = self
            newWindow.setContentSize(host.view.fittingSize)
            newWindow.center()
            window = newWindow
        }
        window?.makeKeyAndOrderFront(nil)
        activate()
        // 从 accessory 切回 regular 时，菜单栏有时需要再激活一次。
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.activate()
                self?.window?.makeKeyAndOrderFront(nil)
            }
        }
    }

    private func activate() {
        NSApp.activate()
    }

    /// 隐藏窗口，移除 Dock 图标，保持后台运行（无菜单栏图标）。
    private func hideToBackground() {
        window?.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
    }

    @objc private func closeWindow() {
        if state.hasActiveMonitoring {
            hideToBackground()
        } else {
            NSApp.terminate(nil)
        }
    }

    @objc private func showWindowAction() {
        showMainWindow()
    }

    @objc private func quitApplication() {
        NSApp.terminate(nil)
    }

    private func buildMenu() -> NSMenu {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        let about = NSMenuItem(
            title: "关于 \(AppMeta.name)", action: #selector(showWindowAction), keyEquivalent: ""
        )
        about.target = self
        appMenu.addItem(about)
        appMenu.addItem(.separator())
        let close = NSMenuItem(
            title: "关闭窗口", action: #selector(closeWindow), keyEquivalent: "w"
        )
        close.target = self
        appMenu.addItem(close)
        let quit = NSMenuItem(
            title: "退出 \(AppMeta.name)", action: #selector(quitApplication), keyEquivalent: "q"
        )
        quit.target = self
        appMenu.addItem(quit)
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        return mainMenu
    }

    // MARK: - 调试参数

    /// 返回 true 表示当前进程正在执行调试/截图命令，不应继续常规启动流程。
    private func handleCommandLine() -> Bool {
        let arguments = CommandLine.arguments

        // --scan <App.app>：打印该应用会被检索到的残留文件后退出。
        if let index = arguments.firstIndex(of: "--scan"), index + 1 < arguments.count {
            let path = arguments[index + 1]
            guard let info = AppInfo.read(from: path) else {
                commandLineError("无法读取应用信息：\(path)")
                exit(2)
            }
            print("\(info.displayName) [\(info.bundleID)] names=\(info.names)")
            LeftoverScanner.scan(info).forEach { print("  " + $0) }
            exit(0)
        }

        // --preview-cleanup <App.app>：演示清理面板，不会实际删除。
        if let index = arguments.firstIndex(of: "--preview-cleanup"), index + 1 < arguments.count {
            let path = arguments[index + 1]
            guard var info = AppInfo.read(from: path) else {
                commandLineError("无法读取应用信息：\(path)")
                exit(2)
            }
            info.trashedPath = path
            prompt.dryRun = true
            prompt.enqueue(info, icon: AppInfo.rasterizeIcon(for: path))
            if let snapshotIndex = arguments.firstIndex(of: "--snapshot"), snapshotIndex + 1 < arguments.count {
                showMainWindow()
                snapshotWindows(to: arguments[snapshotIndex + 1])
            }
            return true
        }

        // --snapshot <目录>：渲染主窗口（可配合 --preview-cleanup）后退出，用于 README 截图。
        if let snapshotIndex = arguments.firstIndex(of: "--snapshot"), snapshotIndex + 1 < arguments.count {
            showMainWindow()
            snapshotWindows(to: arguments[snapshotIndex + 1])
            return true
        }

        // --set-login on|off：测试登录项注册/移除后退出。
        if let index = arguments.firstIndex(of: "--set-login"), index + 1 < arguments.count {
            state.setLaunchAtLogin(arguments[index + 1] == "on")
            print("login item: \(state.loginItemState) error=\(state.loginItemError ?? "none")")
            exit(state.loginItemError == nil ? 0 : 1)
        }

        return false
    }

    private func commandLineError(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    private func snapshotWindows(to directory: String) {
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            var manifest = ["index\ttitle\tframe\tfile"]
            for (index, window) in NSApp.windows.enumerated() where window.isVisible {
                guard let view = window.contentView,
                      let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: representation)
                let file = "window\(index).png"
                if let data = representation.representation(using: .png, properties: [:]) {
                    try? data.write(to: URL(fileURLWithPath: directory + "/" + file))
                }
                manifest.append("\(index)\t\(window.title)\t\(window.frame)\t\(file)")
                print("snapshot window \(index) title=\(window.title) frame=\(window.frame)")
            }
            try? manifest.joined(separator: "\n").write(
                toFile: directory + "/manifest.tsv", atomically: true, encoding: .utf8
            )
            exit(0)
        }
    }
}
