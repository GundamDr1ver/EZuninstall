import AppKit
import CoreServices
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private let monitor = AppRemovalMonitor()
    private let prompt = CleanupPromptController()
    private var launchedAsLoginItem = false
    private var systemIsQuitting = false
    private var shouldQuit = false

    // MARK: - 生命周期

    func applicationWillFinishLaunching(_ notification: Notification) {
        if let ev = NSAppleEventManager.shared().currentAppleEvent,
           ev.eventID == AEEventID(kAEOpenApplication),
           ev.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem) {
            launchedAsLoginItem = true
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = buildMenu()

        // 调试参数：
        //   --scan <App.app>             打印检索到的残留文件后退出
        //   --preview-cleanup <App.app>  弹出清理面板（演示模式，不会真的删除）
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--scan"), i + 1 < args.count,
           let info = AppRemovalMonitor.readInfo(args[i + 1]) {
            print("\(info.displayName) [\(info.bundleID)] names=\(info.names)")
            LeftoverScanner.scan(info).forEach { print("  " + $0) }
            exit(0)
        }
        if let i = args.firstIndex(of: "--preview-cleanup"), i + 1 < args.count,
           var info = AppRemovalMonitor.readInfo(args[i + 1]) {
            info.trashedPath = args[i + 1]
            prompt.dryRun = true
            prompt.enqueue(info)
            if let s = args.firstIndex(of: "--snapshot"), s + 1 < args.count {
                showMainWindow()
                snapshotWindows(to: args[s + 1])
            }
            return
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemIsQuitting = true }
        }

        monitor.onAppRemoved = { [weak self] info in self?.prompt.enqueue(info) }
        AppState.shared.onMonitoringChanged = { [weak self] on in self?.applyMonitoring(on) }
        applyMonitoring(AppState.shared.monitoringEnabled)

        // 作为登录项后台启动时不弹窗口
        if !(launchedAsLoginItem && AppState.shared.monitoringEnabled) {
            showMainWindow()
        }
    }

    /// 再次从 Dock 历史 / Spotlight / 访达打开时触发
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if shouldQuit || systemIsQuitting || !AppState.shared.monitoringEnabled || isSystemQuitEvent() {
            return .terminateNow
        }
        // 监控开启时，“退出”只是退到后台
        hideToBackground()
        return .terminateCancel
    }

    private func isSystemQuitEvent() -> Bool {
        guard let ev = NSAppleEventManager.shared().currentAppleEvent,
              ev.eventID == AEEventID(kAEQuitApplication) else { return false }
        let key = AEKeyword(kAEQuitReason)
        return ev.paramDescriptor(forKeyword: key) != nil || ev.attributeDescriptor(forKeyword: key) != nil
    }

    // MARK: - 调试：把自身窗口渲染为 PNG

    private func snapshotWindows(to dir: String) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            for (i, w) in NSApp.windows.enumerated() where w.isVisible {
                guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                v.cacheDisplay(in: v.bounds, to: rep)
                let f = w.frame, vf = w.screen?.visibleFrame ?? .zero
                print("window \(i) frame=\(f) screenVisible=\(vf)")
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: "\(dir)/window\(i).png"))
            }
            exit(0)
        }
    }

    // MARK: - 监控

    private func applyMonitoring(_ on: Bool) {
        if on {
            monitor.start()
            LoginItem.set(true)
        } else {
            monitor.stop()
            LoginItem.set(false)
            shouldQuit = true
            window?.orderOut(nil)
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
    }

    // MARK: - 窗口

    func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        if window == nil {
            let host = NSHostingController(rootView: MainView().environmentObject(AppState.shared))
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.title = AppMeta.name
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.setContentSize(host.view.fittingSize)
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        activate()
        // 从 accessory 切回 regular 时，菜单栏有时需要再激活一次
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.activate()
                self?.window?.makeKeyAndOrderFront(nil)
            }
        }
    }

    private func activate() {
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
    }

    /// 隐藏窗口，移除 Dock 图标，保持后台运行（无菜单栏图标）
    private func hideToBackground() {
        window?.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        closeWindow()
        return false
    }

    @objc private func closeWindow() {
        if AppState.shared.monitoringEnabled {
            hideToBackground()
        } else {
            NSApp.terminate(nil)
        }
    }

    @objc private func showWindowAction() { showMainWindow() }

    private func buildMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let menu = NSMenu()
        let about = NSMenuItem(title: "关于 \(AppMeta.name)", action: #selector(showWindowAction), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        menu.addItem(.separator())
        let close = NSMenuItem(title: "关闭窗口", action: #selector(closeWindow), keyEquivalent: "w")
        close.target = self
        menu.addItem(close)
        let quit = NSMenuItem(title: "退出 \(AppMeta.name)", action: #selector(closeWindow), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        appItem.submenu = menu
        return main
    }
}
