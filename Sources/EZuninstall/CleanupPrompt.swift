import AppKit
import SwiftUI

// MARK: - Model

@MainActor
final class CleanupModel: ObservableObject {
    struct Item: Identifiable {
        var id: String { path }
        let path: String
        var selected = true
        var size: Int64?
    }

    struct Group: Identifiable {
        var id: String { app.bundleID }
        let app: AppInfo
        let icon: NSImage
        var items: [Item]
    }

    enum Phase: Equatable {
        case choosing
        case working
        case done(removed: Int, failures: [String])
    }

    @Published var groups: [Group] = []
    @Published var phase: Phase = .choosing

    var allItems: [Item] { groups.flatMap(\.items) }
    var selectedPaths: [String] { allItems.filter(\.selected).map(\.path) }
    var selectedSize: Int64 { allItems.filter(\.selected).compactMap(\.size).reduce(0, +) }
    var sizesLoading: Bool { allItems.contains(where: { $0.size == nil }) }

    var allSelected: Bool {
        get { !allItems.isEmpty && allItems.allSatisfy(\.selected) }
        set {
            for groupIndex in groups.indices {
                for itemIndex in groups[groupIndex].items.indices {
                    groups[groupIndex].items[itemIndex].selected = newValue
                }
            }
        }
    }

    func setSize(_ size: Int64, for path: String) {
        for groupIndex in groups.indices {
            if let itemIndex = groups[groupIndex].items.firstIndex(where: { $0.path == path }) {
                groups[groupIndex].items[itemIndex].size = size
            }
        }
    }

    func reset() {
        groups = []
        phase = .choosing
    }
}

/// 桌面确认面板的统一宽度。比主窗口略窄，给完整路径和大小留出足够空间。
private let cleanupPanelWidth: CGFloat = 580

// MARK: - Panel controller

final class CleanupPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 废纸篓残留确认面板。它是一扇标准标题栏窗口，居中显示在当前屏幕上方。
@MainActor
final class CleanupPromptController: NSObject, NSWindowDelegate {
    private let model = CleanupModel()
    private var panel: CleanupPanel?
    private var host: NSHostingView<CleanupView>?
    private var session = 0
    /// 两个监测入口可能先后报告同一次卸载；用户关闭面板后，短时间内不再重复打扰。
    private var recentlyClosed: [String: Date] = [:]
    /// 演示模式：不实际删除。
    var dryRun = false

    func enqueue(_ app: AppInfo, icon: NSImage? = nil) {
        Task { [weak self] in
            let paths = await Task.detached(priority: .userInitiated) {
                LeftoverScanner.scan(app)
            }.value
            self?.present(app, paths: paths, cachedIcon: icon)
        }
    }

    private func present(_ app: AppInfo, paths: [String], cachedIcon: NSImage?) {
        guard !paths.isEmpty else { return }  // 没有残留则不打扰。
        let now = Date()
        recentlyClosed = recentlyClosed.filter { now.timeIntervalSince($0.value) < 20 }
        guard recentlyClosed[app.bundleID] == nil else { return }
        guard !model.groups.contains(where: { $0.app.bundleID == app.bundleID }) else { return }
        if model.phase != .choosing { resetSession() }

        let icon: NSImage
        if let cachedIcon {
            icon = cachedIcon
        } else if let trashed = app.trashedPath,
                  FileManager.default.fileExists(atPath: trashed) {
            icon = NSWorkspace.shared.icon(forFile: trashed)
        } else {
            icon = NSImage(named: NSImage.applicationIconName) ?? NSImage()
        }

        model.groups.append(.init(app: app, icon: icon, items: paths.map { .init(path: $0) }))
        for path in paths {
            Task { [weak self] in
                let size = await Task.detached(priority: .utility) {
                    LeftoverScanner.size(of: path)
                }.value
                self?.model.setSize(size, for: path)
            }
        }
        show()
    }

    private func show() {
        if panel == nil {
            makePanel()
        }
        relayout()
        // 清理确认需要用户立刻处理，因此把应用和面板带到前台，按钮也才会显示标准激活态。
        NSApp.activate(ignoringOtherApps: true)
        panel?.orderFrontRegardless()
        panel?.makeKey()
        scheduleRelayout()
    }

    private func makePanel() {
        let newPanel = CleanupPanel(
            contentRect: NSRect(x: 0, y: 0, width: cleanupPanelWidth, height: 420),
            styleMask: [.titled, .closable, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        newPanel.title = "清理残留文件"
        newPanel.titleVisibility = .visible
        newPanel.titlebarAppearsTransparent = false
        newPanel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        newPanel.standardWindowButton(.zoomButton)?.isHidden = true
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.isMovableByWindowBackground = false
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.becomesKeyOnlyIfNeeded = false
        newPanel.delegate = self

        let hostingView = NSHostingView(rootView: CleanupView(
            model: model,
            onConfirm: { [weak self] in self?.confirm() },
            onCancel: { [weak self] in self?.close() },
            onOpenFDA: {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    NSWorkspace.shared.open(url)
                }
            }
        ))
        hostingView.frame = NSRect(x: 0, y: 0, width: cleanupPanelWidth, height: 420)
        newPanel.contentView = hostingView

        panel = newPanel
        host = hostingView
    }

    /// 放在当前屏幕水平居中、菜单栏下方，符合 macOS 对话框的位置习惯。
    private func relayout() {
        guard let panel, let host else { return }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        guard size.width > 0, size.height > 0 else { return }
        let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let visibleFrame = screen?.visibleFrame else { return }
        panel.setContentSize(size)

        let frameSize = panel.frame.size
        let origin = NSPoint(
            x: (visibleFrame.midX - frameSize.width / 2).rounded(),
            y: (visibleFrame.maxY - frameSize.height - 12).rounded()
        )
        panel.setFrameOrigin(origin)
    }

    private func scheduleRelayout() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 50_000_000)
            self?.relayout()
        }
    }

    private func confirm() {
        guard model.phase == .choosing else { return }
        let paths = model.selectedPaths
        guard !paths.isEmpty else { return }

        model.phase = .working
        scheduleRelayout()
        let dryRun = self.dryRun
        let startingSession = session
        Task { [weak self] in
            await Task.yield()
            let result = await Task.detached(priority: .userInitiated) { () -> (removed: Int, failures: [String]) in
                dryRun ? (removed: paths.count, failures: []) : Cleaner.remove(paths)
            }.value
            guard let self, self.session == startingSession else { return }
            self.model.phase = .done(removed: result.removed, failures: result.failures)
            self.scheduleRelayout()
        }
    }

    /// 标准标题栏关闭按钮：与“暂不清理”走同一路径，并记录本次会话。
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard model.phase != .working else { return false }
        close()
        return false
    }

    private func close() {
        let now = Date()
        for group in model.groups {
            recentlyClosed[group.app.bundleID] = now
        }
        panel?.orderOut(nil)
        resetSession()
        if dryRun { NSApp.terminate(nil) }
    }

    private func resetSession() {
        session += 1
        model.reset()
    }
}

// MARK: - Views

struct CleanupView: View {
    @ObservedObject var model: CleanupModel
    let onConfirm: () -> Void
    let onCancel: () -> Void
    let onOpenFDA: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            switch model.phase {
            case .choosing, .working:
                chooser
            case let .done(removed, failures):
                result(removed: removed, failures: failures)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 20)
        .frame(width: cleanupPanelWidth, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Header

    private var headerIcon: NSImage {
        model.groups.first?.icon ?? NSApp.applicationIconImage
    }

    private var title: String {
        if model.groups.count == 1 {
            return "要清理“\(model.groups[0].app.displayName)”的残留文件吗？"
        }
        return "要清理这 \(model.groups.count) 个应用的残留文件吗？"
    }

    private var subtitle: String {
        let total = model.allItems.count
        if model.groups.count == 1 {
            return "应用已移到废纸篓。找到 \(total) 项配置与缓存，取消勾选即可保留。"
        }
        return "这 \(model.groups.count) 个应用已移到废纸篓。找到 \(total) 项残留，取消勾选即可保留。"
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                Image(nsImage: headerIcon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 48, height: 48)
                Image(systemName: "trash.fill")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Color.red))
                    .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                    .offset(x: 4, y: 4)
            }
            .frame(width: 54, height: 54)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
    }

    // MARK: Choosing

    private var isWorking: Bool { model.phase == .working }

    private var listHeight: CGFloat {
        let rows = CGFloat(model.allItems.count) * 30
        let headers = model.groups.count > 1 ? CGFloat(model.groups.count) * 30 : 0
        return min(max(rows + headers + 16, 48), 310)
    }

    private var sizeSummary: String {
        if model.sizesLoading { return "正在计算大小…" }
        return "共 " + ByteCountFormatter.string(fromByteCount: model.selectedSize, countStyle: .file)
    }

    private var primaryButtonTitle: String {
        let count = model.selectedPaths.count
        return count > 0 ? "移到废纸篓（\(count)）" : "移到废纸篓"
    }

    private var chooser: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Toggle(isOn: $model.allSelected) {
                    Text("全选").fontWeight(.medium)
                }
                .toggleStyle(.checkbox)
                .disabled(isWorking)

                Spacer()

                Text("已选 \(model.selectedPaths.count) / \(model.allItems.count)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach($model.groups) { $group in
                        if model.groups.count > 1 {
                            CleanupGroupHeader(group: group)
                        }
                        ForEach($group.items) { $item in
                            CleanupItemRow(item: $item)
                            if item.id != group.items.last?.id {
                                Divider()
                                    .opacity(0.55)
                                    .padding(.leading, 34)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: listHeight)
            .background(
                Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.7), lineWidth: 1)
            )
            .disabled(isWorking)
            .opacity(isWorking ? 0.55 : 1)

            HStack(spacing: 6) {
                Image(systemName: "arrow.uturn.backward.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text("将移到废纸篓，可在废纸篓中放回原处。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(sizeSummary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            HStack(spacing: 8) {
                if isWorking {
                    ProgressView().controlSize(.small)
                    Text("正在移到废纸篓…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("暂不清理", action: onCancel)
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button(primaryButtonTitle, action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isWorking || model.selectedPaths.isEmpty)
            }
        }
        .padding(.top, 16)
    }

    // MARK: Result

    @ViewBuilder
    private func result(removed: Int, failures: [String]) -> some View {
        let succeeded = failures.isEmpty
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(succeeded ? Color.green : Color.orange)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(succeeded ? "已清理 \(removed) 项" : "已清理 \(removed) 项，\(failures.count) 项未完成")
                        .font(.title3.weight(.semibold))
                    Text(succeeded
                         ? "选中的文件已移到废纸篓，可在其中放回原处。"
                         : "未能清理的项目仍保留在原位；授权后可以重新清理。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !failures.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(failures, id: \.self) { failure in
                            Text(failure)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(10)
                }
                .frame(height: min(CGFloat(failures.count) * 30 + 20, 130))
                .background(
                    Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.7), lineWidth: 1)
                )
            }

            HStack(spacing: 10) {
                Spacer()
                if succeeded {
                    Button("完成", action: onCancel)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("关闭", action: onCancel)
                        .buttonStyle(.bordered)
                    Button("打开完全磁盘访问设置…", action: onOpenFDA)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(.top, 16)
    }
}

private struct CleanupGroupHeader: View {
    let group: CleanupModel.Group

    var body: some View {
        HStack(spacing: 7) {
            Image(nsImage: group.icon)
                .resizable()
                .frame(width: 18, height: 18)
            Text(group.app.displayName)
                .font(.callout.weight(.semibold))
            Text(group.app.bundleID)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 7)
        .padding(.bottom, 3)
    }
}

private struct CleanupItemRow: View {
    @Binding var item: CleanupModel.Item
    @State private var hovered = false

    private var displayPath: String {
        (item.path as NSString).abbreviatingWithTildeInPath
    }

    private var symbol: String {
        let path = item.path.lowercased()
        if path.contains("/group containers/") || path.contains("/containers/") { return "shippingbox" }
        if path.contains("/caches/") || path.contains("/cache/") { return "shippingbox" }
        if path.contains("/preferences") { return "slider.horizontal.3" }
        if path.contains("/launchagents") || path.contains("/launchdaemons") { return "gearshape.2" }
        if path.contains("/webkit") || path.contains("/httpstorages") || path.contains("/cookies") { return "globe" }
        if path.contains("/saved application state") { return "macwindow" }
        if path.contains("/application scripts") { return "applescript" }
        if path.contains("/logs") { return "doc.text" }
        if path.contains("/application support") || path.contains("/.config/") { return "folder" }
        return "doc"
    }

    private var sizeText: String {
        guard let size = item.size else { return "…" }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    var body: some View {
        HStack(spacing: 7) {
            Toggle("", isOn: $item.selected)
                .labelsHidden()
                .toggleStyle(.checkbox)
                .accessibilityLabel("选择 \(displayPath)")

            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 15)

            Text(displayPath)
                .font(.system(size: 11.5, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
                .help(item.path)

            Spacer(minLength: 6)

            Text(sizeText)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(minWidth: 52, alignment: .trailing)
                .fixedSize(horizontal: true, vertical: false)

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("在访达中显示")
            .accessibilityLabel("在访达中显示 \(displayPath)")
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.primary.opacity(hovered ? 0.055 : 0))
        )
        .onHover { hovered = $0 }
    }
}
