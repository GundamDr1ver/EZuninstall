import AppKit
import ApplicationServices
import ServiceManagement

struct SpotlightSnapshot: Equatable, Sendable {
    let query: String
    let title: String
    let row: CGRect
    let window: CGRect
    let hintStart: CGFloat?
    let labelEnd: CGFloat

    var key: String { query + "\n" + title }
}

/// 读取系统 Spotlight 窗口的辅助功能结构。
/// 该结构属于系统私有界面；这里的 identifier 依赖当前 macOS，系统更新后可能需要适配。
enum SpotlightReader {
    private static let spotlightIDs = ["com.apple.Spotlight", "com.apple.campo"]

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func string(_ element: AXUIElement, _ name: String) -> String {
        attribute(element, name) as? String ?? ""
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func rect(_ element: AXUIElement) -> CGRect? {
        guard let position = attribute(element, kAXPositionAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(),
              let size = attribute(element, kAXSizeAttribute),
              CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: point, size: dimensions)
    }

    private static func descendants(_ root: AXUIElement) -> [AXUIElement]? {
        var nodes: [AXUIElement] = []
        var pending = [(root, 0)]
        while let (element, depth) = pending.popLast() {
            guard nodes.count < 1800, depth < 24 else { return nil }
            nodes.append(element)
            pending.append(contentsOf: children(element).map { ($0, depth + 1) })
        }
        return nodes
    }

    static func readSnapshot() -> SpotlightSnapshot? {
        guard AXIsProcessTrusted(),
              let windows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
              ) as? [[String: Any]] else { return nil }

        for identifier in spotlightIDs {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: identifier) {
                let visible = windows.filter {
                    ($0[kCGWindowOwnerPID as String] as? Int) == Int(app.processIdentifier)
                }
                guard !visible.isEmpty else { continue }

                let element = AXUIElementCreateApplication(app.processIdentifier)
                AXUIElementSetMessagingTimeout(element, 0.2)
                for window in attribute(element, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
                    guard let frame = rect(window), frame.width > 200, frame.height > 70,
                          visible.contains(where: { item in
                              guard let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                                    let actual = CGRect(dictionaryRepresentation: bounds) else { return false }
                              return abs(actual.minX - frame.minX) < 4 && abs(actual.minY - frame.minY) < 4
                          }),
                          let nodes = descendants(window),
                          let field = nodes.first(where: {
                              string($0, kAXIdentifierAttribute) == "SpotlightSearchField"
                                  || string($0, kAXSubroleAttribute) == kAXSearchFieldSubrole
                          }),
                          !(string(field, kAXValueAttribute).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    else { continue }

                    let appRows = nodes.filter {
                        let identifier = string($0, kAXIdentifierAttribute)
                        return string($0, kAXRoleAttribute) == kAXCellRole
                            && identifier.contains("ResultCell")
                            && identifier.contains("Bundle:com.apple.applications")
                    }
                    guard appRows.count == 1, let row = appRows.first, let rowFrame = rect(row),
                          frame.contains(rowFrame.insetBy(dx: 3, dy: 3)),
                          let contents = descendants(row),
                          let titleNode = contents.first(where: {
                              string($0, kAXRoleAttribute) == kAXStaticTextRole
                                  && !["tab", "⇥"].contains(string($0, kAXValueAttribute).lowercased())
                          }),
                          let titleRect = rect(titleNode) else { continue }
                    let title = string(titleNode, kAXValueAttribute)
                    guard !title.isEmpty else { continue }
                    let hint = contents.filter {
                        string($0, kAXIdentifierAttribute) == "inline-button"
                            || string($0, kAXValueAttribute).lowercased() == "tab"
                    }.compactMap { rect($0)?.minX }.min()
                    let textWidth = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 15)]).width
                    return SpotlightSnapshot(
                        query: string(field, kAXValueAttribute), title: title, row: rowFrame,
                        window: frame, hintStart: hint,
                        labelEnd: titleRect.minX + min(titleRect.width, textWidth)
                    )
                }
            }
        }
        return nil
    }
}

struct SpotlightMatch: Sendable {
    let snapshot: SpotlightSnapshot
    let url: URL?
}

/// 把耗时的 AX 读取和名称解析放到串行后台队列；catalog 只在这个队列上被修改。
final class SpotlightPollingEngine {
    private let queue = DispatchQueue(label: "com.vinasky.ezuninstall.spotlight-reader", qos: .utility)
    private let searchRoots: [URL]
    private var catalog = AppCatalog(roots: [])
    private var catalogDate = Date.distantPast
    private var busy = false

    init(searchRoots: [URL]) {
        self.searchRoots = searchRoots
    }

    /// 必须在主线程调用；completion 也会回到主线程。
    func poll(completion: @escaping (SpotlightMatch?) -> Void) {
        guard !busy else { return }
        busy = true
        queue.async { [self] in
            if Date().timeIntervalSince(catalogDate) > 30 {
                catalog = AppCatalog(roots: searchRoots)
                catalogDate = Date()
            }
            let found = SpotlightReader.readSnapshot()
            let match = found.map { SpotlightMatch(snapshot: $0, url: catalog.resolve($0.title)) }
            DispatchQueue.main.async { [self] in
                busy = false
                completion(match)
            }
        }
    }
}

final class SpotlightPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// 悬浮在 Spotlight 结果旁的红色胶囊按钮。
@MainActor
final class SpotlightButton: NSButton {
    private static let baseColor = NSColor(srgbRed: 0.87, green: 0.24, blue: 0.25, alpha: 1)
    private static let hoverColor = NSColor(srgbRed: 0.75, green: 0.16, blue: 0.18, alpha: 1)
    private static let pressedColor = NSColor(srgbRed: 0.62, green: 0.12, blue: 0.14, alpha: 1)

    private var hovered = false
    private var pressed = false
    private var tracking: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        setButtonType(.momentaryChange)
        imagePosition = .imageLeading
        imageHugsTitle = true
        focusRingType = .none
        contentTintColor = .white
        wantsLayer = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
        layer?.masksToBounds = true
        refreshColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        refreshColors()
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        refreshColors()
    }

    override func highlight(_ flag: Bool) {
        pressed = flag
        refreshColors()
    }

    func configure(title: String) {
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white,
        ])
        image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        setAccessibilityLabel("卸载此应用并移到废纸篓")
    }

    private func refreshColors() {
        let color: NSColor
        if pressed {
            color = Self.pressedColor
        } else if hovered {
            color = Self.hoverColor
        } else {
            color = Self.baseColor
        }
        layer?.backgroundColor = color.cgColor
    }
}

@MainActor
final class SpotlightAssistant: NSObject {
    var onUninstalled: ((AppInfo, NSImage?) -> Void)?

    private let writableRoots = AppRoots.writable
    private lazy var searchRoots = AppRoots.search
    private lazy var engine = SpotlightPollingEngine(searchRoots: searchRoots)
    private var panel: SpotlightPanel?
    private var button: SpotlightButton?
    private var timer: Timer?
    private var enabled = false
    private var generation = 0
    private var confirming = false
    private var previousKey = ""
    private var stableSince = Date()
    private var target: URL?
    private var snapshot: SpotlightSnapshot?

    func setEnabled(_ enabled: Bool) {
        guard self.enabled != enabled else { return }
        self.enabled = enabled
        generation += 1
        hide()
        if enabled {
            ensurePanel()
            startTimer()
        } else {
            stopTimer()
        }
    }

    private func ensurePanel() {
        guard panel == nil else { return }
        let panel = SpotlightPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let button = SpotlightButton(frame: .zero)
        button.target = self
        button.action = #selector(uninstall)
        button.autoresizingMask = [.width, .height]
        panel.contentView = button
        self.panel = panel
        self.button = button
    }

    private func startTimer() {
        stopTimer()
        let timer = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func hide() {
        panel?.orderOut(nil)
        target = nil
        snapshot = nil
        previousKey = ""
    }

    private func poll() {
        guard enabled, !confirming else { return }
        guard AXIsProcessTrusted() else { hide(); return }
        let token = generation
        engine.poll { [weak self] match in
            self?.finishPoll(match, generation: token)
        }
    }

    private func finishPoll(_ match: SpotlightMatch?, generation token: Int) {
        guard enabled, token == generation, !confirming else { return }
        guard let match, let url = match.url,
              allowedApp(url, roots: writableRoots, ownURL: Bundle.main.bundleURL),
              FileManager.default.fileExists(atPath: url.path),
              let bundle = Bundle(url: url), bundle.bundleIdentifier != nil else {
            hide()
            return
        }

        let found = match.snapshot
        let key = found.key + url.path
        if previousKey != key {
            hide()
            previousKey = key
            stableSince = Date()
            return
        }
        guard Date().timeIntervalSince(stableSince) > 0.65 else { return }
        guard let panel, let button else { return }

        target = url
        snapshot = found
        var frame = buttonFrame(row: found.row, labelEnd: found.labelEnd,
                                hintStart: found.hintStart, window: found.window)
        button.configure(title: frame.width > 100 ? "卸载此应用…" : "卸载")
        button.toolTip = "将 \(found.title) 移到废纸篓\n\(url.path)"

        // AX 使用屏幕左上角为原点的全局坐标；窗口使用左下角为原点。
        let screenTop = NSScreen.screens.first?.frame.maxY ?? 0
        frame.origin.y = screenTop - frame.maxY
        guard NSScreen.screens.contains(where: { $0.visibleFrame.contains(frame) }) else {
            hide()
            return
        }
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }

    @objc private func uninstall() {
        guard enabled, !confirming, let url = target, let expected = snapshot else { return }
        // 弹框前重新读一次，避免在 Spotlight 改变后使用过期按钮。
        guard let current = SpotlightReader.readSnapshot(), current.key == expected.key,
              AppCatalog(roots: searchRoots).resolve(current.title) == url,
              allowedApp(url, roots: writableRoots, ownURL: Bundle.main.bundleURL),
              let preflightBundle = Bundle(url: url), let expectedID = preflightBundle.bundleIdentifier
        else {
            hide()
            return
        }

        confirming = true
        defer { confirming = false }
        hide()
        NSApp.activate()

        let alert = NSAlert()
        alert.messageText = "卸载“\(expected.title)”？"
        alert.informativeText = """
        应用会被移到废纸篓，之后 EZuninstall 会检查它的残留配置与缓存，并由你选择是否清理。

        \(url.path)
        """
        alert.alertStyle = .warning
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "移到废纸篓")
        guard alert.runModal() == .alertSecondButtonReturn else { return }

        guard allowedApp(url, roots: writableRoots, ownURL: Bundle.main.bundleURL),
              let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier,
              identifier == expectedID else {
            showError("应用路径已改变，请重新搜索。")
            return
        }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty else {
            showError("请先退出“\(expected.title)”，再重新搜索并卸载。")
            return
        }

        let icon = AppInfo.rasterizeIcon(for: url.path)
        let fallbackInfo = AppInfo(
            bundleID: identifier, displayName: expected.title,
            fileBase: url.deletingPathExtension().lastPathComponent,
            names: [url.deletingPathExtension().lastPathComponent], path: url.path
        )
        let info = AppInfo.read(from: url.path) ?? fallbackInfo
        var trashedInfo = info
        var trashedURL: NSURL?
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: &trashedURL)
            if let trashedURL = trashedURL as URL? { trashedInfo.trashedPath = trashedURL.path }
            onUninstalled?(trashedInfo, icon)
        } catch {
            showError("无法移动到废纸篓：\(error.localizedDescription)\n\n\(url.path)")
        }
    }

    private func showError(_ text: String) {
        let alert = NSAlert()
        alert.messageText = "未卸载应用"
        alert.informativeText = text
        alert.runModal()
    }

    nonisolated static func printDiagnostics() {
        print("Version:", AppMeta.version)
        print("Login item:", SMAppService.mainApp.status.rawValue)
        print("Accessibility:", AXIsProcessTrusted())
        let roots = AppRoots.search
        if let found = SpotlightReader.readSnapshot() {
            print("Unique app:", found.title, "row:", found.row, "window:", found.window)
            print("Resolved:", AppCatalog(roots: roots).resolve(found.title)?.path ?? "ambiguous or missing")
            print("Button:", buttonFrame(row: found.row, labelEnd: found.labelEnd,
                                         hintStart: found.hintStart, window: found.window))
        } else {
            print("No single visible app result")
        }
    }
}
