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

// MARK: - Panel controller

final class CleanupPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 右上角（菜单栏下方）的浮动清理提示面板。
@MainActor
final class CleanupPromptController {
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
        panel?.orderFrontRegardless()
        panel?.makeKey()
        scheduleRelayout()
    }

    private func makePanel() {
        let newPanel = CleanupPanel(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 360),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        newPanel.title = "清理残留文件"
        newPanel.titlebarAppearsTransparent = true
        newPanel.titleVisibility = .hidden
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            newPanel.standardWindowButton(button)?.isHidden = true
        }
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.isMovableByWindowBackground = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.becomesKeyOnlyIfNeeded = false

        let visual = NSVisualEffectView()
        visual.material = .popover
        visual.blendingMode = .behindWindow
        visual.state = .active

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
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        visual.addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: visual.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: visual.trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: visual.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: visual.bottomAnchor),
        ])
        newPanel.contentView = visual
        panel = newPanel
        host = hostingView
    }

    /// 固定在当前屏幕右上角、菜单栏下方。
    private func relayout() {
        guard let panel, let host else { return }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        guard size.width > 0, size.height > 0 else { return }
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visibleFrame = screen.visibleFrame
        let origin = NSPoint(
            x: visibleFrame.maxX - size.width - 12,
            y: visibleFrame.maxY - size.height - 8
        )
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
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

            if result.failures.isEmpty {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 1_600_000_000)
                    guard let self, self.session == startingSession,
                          case .done = self.model.phase else { return }
                    self.close()
                }
            }
        }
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
        VStack(alignment: .leading, spacing: 15) {
            header
            switch model.phase {
            case .choosing, .working:
                chooser
            case let .done(removed, failures):
                result(removed: removed, failures: failures)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 20)
        .frame(width: 500)
        .ignoresSafeArea()
    }

    // MARK: Header

    private var headerIcon: NSImage {
        model.groups.first?.icon ?? NSApp.applicationIconImage
    }

    private var title: String {
        if model.groups.count == 1 {
            return "清理“\(model.groups[0].app.displayName)”的残留文件？"
        }
        return "清理这 \(model.groups.count) 个应用的残留文件？"
    }

    private var subtitle: String {
        let total = model.allItems.count
        if model.groups.count == 1 {
            return "应用已移到废纸篓。找到 \(total) 项配置与缓存，取消勾选可保留。"
        }
        return "这 \(model.groups.count) 个应用已移到废纸篓。找到 \(total) 项残留，取消勾选可保留。"
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 13) {
            ZStack(alignment: .bottomTrailing) {
                Image(nsImage: headerIcon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 48, height: 48)
                Image(systemName: "trash.fill")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(EZTheme.danger))
                    .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                    .offset(x: 4, y: 4)
            }
            .frame(width: 54, height: 54)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Circle().fill(EZTheme.success).frame(width: 6, height: 6)
                    Text("废纸篓监测")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(EZTheme.success)
                }
                Text(title)
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(EZTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(EZTheme.secondaryText)
                    .frame(width: 25, height: 25)
                    .background(Circle().fill(Color.primary.opacity(0.065)))
            }
            .buttonStyle(.plain)
            .disabled(model.phase == .working)
            .help("暂不清理")
            .accessibilityLabel("暂不清理")
        }
    }

    // MARK: Choosing

    private var isWorking: Bool { model.phase == .working }

    private var listHeight: CGFloat {
        let rows = CGFloat(model.allItems.count) * 28
        let headers = model.groups.count > 1 ? CGFloat(model.groups.count) * 30 : 0
        return min(max(rows + headers + 20, 50), 292)
    }

    private var sizeSummary: String {
        if model.sizesLoading { return "计算大小中…" }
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
                    Text("全选").font(.system(size: 12.5, weight: .semibold))
                }
                .toggleStyle(.checkbox)
                .disabled(isWorking)

                Spacer()

                Text("已选 \(model.selectedPaths.count) / \(model.allItems.count)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(EZTheme.secondaryText)
                    .monospacedDigit()
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach($model.groups) { $group in
                        if model.groups.count > 1 {
                            CleanupGroupHeader(group: group)
                        }
                        ForEach($group.items) { $item in
                            CleanupItemRow(item: $item)
                        }
                    }
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            .frame(height: listHeight)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(EZTheme.panelFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(EZTheme.hairline, lineWidth: 1)
            )
            .disabled(isWorking)
            .opacity(isWorking ? 0.62 : 1)

            HStack(spacing: 7) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(EZTheme.teal)
                Text("将移到废纸篓，可在废纸篓中放回原处")
                    .font(.system(size: 11.5))
                    .foregroundStyle(EZTheme.secondaryText)
                Spacer()
                Text(sizeSummary)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(EZTheme.secondaryText)
                    .monospacedDigit()
            }

            HStack(spacing: 10) {
                if isWorking {
                    ProgressView().controlSize(.small)
                    Text("正在移到废纸篓…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(EZTheme.secondaryText)
                }
                Spacer()
                Button("暂不清理", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                Button(primaryButtonTitle, action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .tint(EZTheme.danger)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isWorking || model.selectedPaths.isEmpty)
            }
        }
    }

    // MARK: Result

    @ViewBuilder
    private func result(removed: Int, failures: [String]) -> some View {
        let succeeded = failures.isEmpty
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center, spacing: 13) {
                ZStack {
                    Circle()
                        .fill((succeeded ? EZTheme.success : EZTheme.warning).opacity(0.15))
                        .frame(width: 46, height: 46)
                    Image(systemName: succeeded ? "checkmark" : "exclamationmark")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(succeeded ? EZTheme.success : EZTheme.warning)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(succeeded ? "已清理 \(removed) 项" : "已清理 \(removed) 项，\(failures.count) 项未完成")
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                    Text(succeeded
                         ? "选中的文件已移到废纸篓，可在其中放回原处。"
                         : "未能清理的项目仍保留在原位；授权后可再次尝试。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(EZTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !failures.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(failures, id: \.self) { failure in
                            Text(failure)
                                .font(.system(size: 10.5, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(10)
                }
                .frame(height: min(CGFloat(failures.count) * 32 + 20, 130))
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(EZTheme.panelFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(EZTheme.hairline, lineWidth: 1)
                )
            }

            HStack(spacing: 10) {
                if succeeded {
                    Text("即将自动关闭")
                        .font(.system(size: 11))
                        .foregroundStyle(EZTheme.tertiaryText)
                }
                Spacer()
                if !succeeded {
                    Button("打开完全磁盘访问设置", action: onOpenFDA)
                }
                Button(succeeded ? "完成" : "关闭", action: onCancel)
                    .buttonStyle(.borderedProminent)
                    .tint(succeeded ? EZTheme.accent : EZTheme.warning)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.vertical, 2)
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
                .font(.system(size: 12, weight: .semibold))
            Text(group.app.bundleID)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(EZTheme.secondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.top, 5)
        .padding(.bottom, 2)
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
        if path.contains("/group containers/") || path.contains("/containers/") { return "shippingbox.fill" }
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

    private var tint: Color {
        let path = item.path.lowercased()
        if path.contains("/group containers/") || path.contains("/containers/") { return EZTheme.teal }
        if path.contains("/caches/") || path.contains("/cache/") { return EZTheme.accent }
        if path.contains("/preferences") { return EZTheme.purple }
        if path.contains("/launchagents") || path.contains("/launchdaemons") { return EZTheme.warning }
        if path.contains("/application support") || path.contains("/.config/") { return EZTheme.accent }
        return EZTheme.secondaryText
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
                .foregroundStyle(tint)
                .frame(width: 15)

            Text(displayPath)
                .font(.system(size: 11.5, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
                .help(item.path)

            Spacer(minLength: 6)

            Text(sizeText)
                .font(.system(size: 10.5))
                .foregroundStyle(EZTheme.secondaryText)
                .monospacedDigit()
                .fixedSize()

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5, weight: .medium))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.primary.opacity(0.055)))
            }
            .buttonStyle(.plain)
            .foregroundStyle(EZTheme.secondaryText)
            .help("在访达中显示")
            .accessibilityLabel("在访达中显示 \(displayPath)")
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(hovered ? 0.055 : 0))
        )
        .onHover { hovered = $0 }
    }
}
