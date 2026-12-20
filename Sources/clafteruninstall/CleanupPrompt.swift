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

    var allSelected: Bool {
        get { !allItems.isEmpty && allItems.allSatisfy(\.selected) }
        set {
            for g in groups.indices {
                for i in groups[g].items.indices { groups[g].items[i].selected = newValue }
            }
        }
    }

    func setSize(_ size: Int64, for path: String) {
        for g in groups.indices {
            if let i = groups[g].items.firstIndex(where: { $0.path == path }) {
                groups[g].items[i].size = size
            }
        }
    }

    func reset() {
        groups = []
        phase = .choosing
    }
}

// MARK: - Panel Controller

/// 右上角（菜单栏下方）的浮动提示面板
@MainActor
final class CleanupPromptController {
    private let model = CleanupModel()
    private var panel: NSPanel?
    private var host: NSHostingView<CleanupView>?
    /// 演示模式：不实际删除
    var dryRun = false

    func enqueue(_ app: AppInfo, icon: NSImage? = nil) {
        Task.detached(priority: .userInitiated) {
            let paths = LeftoverScanner.scan(app)
            await self.present(app, paths: paths, cachedIcon: icon)
        }
    }

    private func present(_ app: AppInfo, paths: [String], cachedIcon: NSImage?) {
        guard !paths.isEmpty else { return }  // 没有残留则不打扰
        if model.phase != .choosing { model.reset() }
        guard !model.groups.contains(where: { $0.id == app.bundleID }) else { return }

        let icon: NSImage
        if let cachedIcon {
            icon = cachedIcon
        } else if let t = app.trashedPath, FileManager.default.fileExists(atPath: t) {
            icon = NSWorkspace.shared.icon(forFile: t)
        } else if #available(macOS 12.0, *) {
            icon = NSWorkspace.shared.icon(for: .applicationBundle)
        } else {
            icon = NSImage(named: NSImage.applicationIconName) ?? NSImage()
        }

        model.groups.append(.init(app: app, icon: icon, items: paths.map { .init(path: $0) }))
        for p in paths {
            Task.detached(priority: .utility) {
                let s = LeftoverScanner.size(of: p)
                await self.model.setSize(s, for: p)
            }
        }
        show()
    }

    private func show() {
        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 300),
                styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                backing: .buffered, defer: false
            )
            p.titlebarAppearsTransparent = true
            p.titleVisibility = .hidden
            for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                p.standardWindowButton(b)?.isHidden = true
            }
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isMovableByWindowBackground = true
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.becomesKeyOnlyIfNeeded = false

            let visual = NSVisualEffectView()
            visual.material = .popover
            visual.blendingMode = .behindWindow
            visual.state = .active

            let h = NSHostingView(rootView: CleanupView(
                model: model,
                onConfirm: { [weak self] in self?.confirm() },
                onCancel: { [weak self] in self?.close() },
                onOpenFDA: {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                        NSWorkspace.shared.open(url)
                    }
                }
            ))
            h.translatesAutoresizingMaskIntoConstraints = false
            visual.addSubview(h)
            NSLayoutConstraint.activate([
                h.leadingAnchor.constraint(equalTo: visual.leadingAnchor),
                h.trailingAnchor.constraint(equalTo: visual.trailingAnchor),
                h.topAnchor.constraint(equalTo: visual.topAnchor),
                h.bottomAnchor.constraint(equalTo: visual.bottomAnchor),
            ])
            p.contentView = visual
            panel = p
            host = h
        }
        relayout()
        panel?.orderFrontRegardless()
        panel?.makeKey()
    }

    /// 固定在当前屏幕右上角、菜单栏下方
    private func relayout() {
        guard let p = panel, let h = host else { return }
        h.layoutSubtreeIfNeeded()
        let size = h.fittingSize
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let vf = screen.visibleFrame  // 已排除菜单栏
        let origin = NSPoint(x: vf.maxX - size.width - 12, y: vf.maxY - size.height - 8)
        p.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    private func confirm() {
        let paths = model.selectedPaths
        guard !paths.isEmpty else { return }
        model.phase = .working
        let result = dryRun ? (removed: paths.count, failures: [String]()) : Cleaner.remove(paths)
        model.phase = .done(removed: result.removed, failures: result.failures)
        relayout()
        if result.failures.isEmpty {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if case .done = self?.model.phase { self?.close() }
            }
        }
    }

    private func close() {
        panel?.orderOut(nil)
        model.reset()
        if dryRun { NSApp.terminate(nil) }
    }
}

// MARK: - Views

struct CleanupView: View {
    @ObservedObject var model: CleanupModel
    let onConfirm: () -> Void
    let onCancel: () -> Void
    let onOpenFDA: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            switch model.phase {
            case .choosing, .working:
                chooser
            case let .done(removed, failures):
                result(removed: removed, failures: failures)
            }
        }
        .padding(16)
        .padding(.top, 4)
        .frame(width: 460)
        .ignoresSafeArea()
    }

    private var title: String {
        if model.groups.count == 1 { return "“\(model.groups[0].app.displayName)” 已被移到废纸篓" }
        return "\(model.groups.count) 个应用已被移到废纸篓"
    }

    private var header: some View {
        HStack(spacing: 12) {
            if let g = model.groups.first {
                Image(nsImage: g.icon).resizable().frame(width: 44, height: 44)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).lineLimit(1)
                Text("是否清理以下残留的配置文件？").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var listHeight: CGFloat {
        let rows = CGFloat(model.allItems.count) * 26
        let headers = model.groups.count > 1 ? CGFloat(model.groups.count) * 26 : 0
        return min(rows + headers + 8, 300)
    }

    private var chooser: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $model.allSelected) {
                Text("全选").fontWeight(.medium)
                    + Text("   已选 \(model.selectedPaths.count) / \(model.allItems.count)").foregroundColor(.secondary)
            }
            .toggleStyle(.checkbox)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach($model.groups) { $group in
                        if model.groups.count > 1 {
                            HStack(spacing: 6) {
                                Image(nsImage: group.icon).resizable().frame(width: 16, height: 16)
                                Text(group.app.displayName).font(.subheadline.bold())
                                Text(group.app.bundleID).font(.caption2).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8).padding(.top, 4)
                        }
                        ForEach($group.items) { $item in
                            ItemRow(item: $item)
                        }
                    }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: listHeight)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))

            HStack {
                Text("共 \(ByteCountFormatter.string(fromByteCount: model.selectedSize, countStyle: .file))，将移到废纸篓")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("取消", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("确定", action: onConfirm)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.selectedPaths.isEmpty || model.phase == .working)
            }
        }
    }

    @ViewBuilder
    private func result(removed: Int, failures: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("已清理 \(removed) 项", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
            if !failures.isEmpty {
                Text("\(failures.count) 项清理失败（可能需要授予“完全磁盘访问权限”）：")
                    .font(.caption)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(failures, id: \.self) {
                            Text($0).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(CGFloat(failures.count) * 32, 140))
                HStack {
                    Button("打开完全磁盘访问设置", action: onOpenFDA)
                    Spacer()
                    Button("关闭", action: onCancel).keyboardShortcut(.defaultAction)
                }
            }
        }
    }
}

private struct ItemRow: View {
    @Binding var item: CleanupModel.Item

    var body: some View {
        HStack(spacing: 6) {
            Toggle(isOn: $item.selected) {
                Text((item.path as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .toggleStyle(.checkbox)
            .layoutPriority(1)
            Spacer(minLength: 4)
            Text(item.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize()
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("在访达中显示")
        }
        .padding(.horizontal, 8)
        .frame(height: 22)
        .help(item.path)
    }
}
