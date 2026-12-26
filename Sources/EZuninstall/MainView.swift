import AppKit
import SwiftUI

/// The control room is deliberately a single, top-to-bottom reading flow.
/// It uses the system grouped form so spacing, row insets, separators and
/// materials follow the current macOS appearance instead of a custom skin.
struct MainView: View {
    @EnvironmentObject private var state: AppState

    private var summary: MonitoringSummary {
        MonitoringSummary(
            trashEnabled: state.trashMonitoringEnabled,
            spotlightEnabled: state.spotlightEnabled,
            accessibilityTrusted: state.accessibilityTrusted
        )
    }

    var body: some View {
        Form {
            Section {
                StatusSummaryRow(summary: summary)
            }

            Section {
                MonitorRow(
                    symbol: "magnifyingglass",
                    title: "聚焦搜索助手",
                    detail: "Spotlight 仅显示一个应用结果时，在结果旁显示“卸载”按钮。",
                    statusText: spotlightStatusText,
                    statusColor: spotlightStatusColor,
                    isOn: $state.spotlightEnabled
                )
                MonitorRow(
                    symbol: "trash",
                    title: "废纸篓监测",
                    detail: "应用被移到废纸篓后，查找残留配置与缓存并询问是否清理。",
                    statusText: state.trashMonitoringEnabled ? "运行中" : "已关闭",
                    statusColor: state.trashMonitoringEnabled ? .green : .secondary,
                    isOn: $state.trashMonitoringEnabled
                )
            } header: {
                Text("监测")
            } footer: {
                Text("任一监测开启时，关闭窗口只会退到后台，监测仍会继续。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section {
                accessibilityRow
                loginRow
                fullDiskAccessRow
            } header: {
                Text("权限与启动")
            } footer: {
                Text("辅助功能授权只用于读取 Spotlight 结果。权限变更后可能需要重新打开应用。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section {
                aboutRow
            } footer: {
                Text("EZuninstall \(AppMeta.version)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 680)
        .frame(
            minWidth: 540, idealWidth: 640, maxWidth: .infinity,
            minHeight: 520, idealHeight: 740
        )
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - 状态

    private var spotlightStatusText: String {
        guard state.spotlightEnabled else { return "已关闭" }
        return state.accessibilityTrusted ? "运行中" : "等待辅助功能授权"
    }

    private var spotlightStatusColor: Color {
        guard state.spotlightEnabled else { return .secondary }
        return state.accessibilityTrusted ? .green : .orange
    }

    // MARK: - 权限

    private var accessibilityRow: some View {
        PermissionRow(
            title: "辅助功能",
            detail: "读取 Spotlight 的搜索结果，并定位结果旁的卸载按钮。"
        ) {
            if state.accessibilityTrusted {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("已授权")
                        .foregroundStyle(.secondary)
                }
                .font(.callout.weight(.medium))
                .accessibilityElement(children: .combine)
            } else {
                Button("去授权…") { state.requestAccessibility() }
                    .buttonStyle(.bordered)
            }
        }
    }

    private var loginBinding: Binding<Bool> {
        Binding(get: { state.launchAtLogin },
                set: { state.setLaunchAtLogin($0) })
    }

    private var loginDetail: String {
        if let error = state.loginItemError {
            return "设置失败：\(error)"
        }
        switch state.loginItemState {
        case .enabled:
            return "登录后在后台静默运行，不显示窗口。"
        case .requiresApproval:
            return "请在系统设置的“登录项”中允许 EZuninstall。"
        case .notFound, .notRegistered:
            return "登录后在后台运行，不显示窗口。"
        case .unknown:
            return "系统返回了未知的登录项状态。"
        }
    }

    private var loginRow: some View {
        PermissionRow(title: "登录时自动启动", detail: loginDetail) {
            HStack(spacing: 10) {
                if state.loginItemState == .requiresApproval {
                    Button("打开设置…") { state.openLoginItemSettings() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                Toggle("", isOn: loginBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityLabel("登录时自动启动")
            }
        }
    }

    private var fullDiskAccessRow: some View {
        PermissionRow(
            title: "完全磁盘访问",
            detail: "仅清理受系统保护的内容时需要，不影响两项监测运行。"
        ) {
            Button("打开设置…") { state.openFullDiskAccessSettings() }
                .buttonStyle(.bordered)
        }
    }

    // MARK: - 关于

    private var aboutRow: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("仅在本机处理")
                    .font(.body.weight(.semibold))
                Text("不保存搜索内容，不连接网络；清理前始终由你勾选确认。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            Link(destination: AppMeta.repoURL) {
                HStack(spacing: 3) {
                    Text("GitHub")
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .semibold))
                }
            }
            .font(.callout.weight(.medium))
            .buttonStyle(.link)
            .help("在浏览器中打开 EZuninstall 仓库")
            .accessibilityLabel("打开 GitHub 仓库")
        }
        .padding(.vertical, 3)
    }
}

// MARK: - 状态概览

/// Pure presentation of the two monitor switches. Keeping it independent of
/// the views makes the wording predictable in every configuration.
struct MonitoringSummary: Equatable {
    let trashEnabled: Bool
    let spotlightEnabled: Bool
    let accessibilityTrusted: Bool

    enum Tone: Equatable {
        case active
        case partial
        case waiting
        case paused
    }

    var enabledCount: Int {
        (trashEnabled ? 1 : 0) + (spotlightEnabled ? 1 : 0)
    }

    /// 已打开但仍缺少辅助功能授权的聚焦搜索助手不算正在运行。
    var runningCount: Int {
        (trashEnabled ? 1 : 0) + (spotlightEnabled && accessibilityTrusted ? 1 : 0)
    }

    var tone: Tone {
        if runningCount == 2 { return .active }
        if runningCount > 0 { return .partial }
        if enabledCount == 0 { return .paused }
        return .waiting
    }

    var title: String {
        switch tone {
        case .active:
            return "两项监测正在运行"
        case .partial:
            return trashEnabled ? "废纸篓监测正在运行" : "聚焦搜索助手正在运行"
        case .waiting:
            return "等待辅助功能授权"
        case .paused:
            return "监测已暂停"
        }
    }

    var detail: String {
        switch tone {
        case .active:
            return "聚焦搜索助手和废纸篓监测均已就绪。"
        case .partial:
            if trashEnabled && spotlightEnabled {
                return "聚焦搜索助手已开启，正在等待辅助功能授权。"
            }
            return trashEnabled
                ? "聚焦搜索助手已关闭，可在下方开启。"
                : "废纸篓监测已关闭，可在下方开启。"
        case .waiting:
            return "为聚焦搜索助手授予辅助功能权限后即可使用。"
        case .paused:
            return "在下方开启任一监测即可继续。"
        }
    }

    var symbolName: String {
        switch tone {
        case .active: return "checkmark.shield.fill"
        case .partial: return "shield.fill"
        case .waiting: return "exclamationmark.triangle.fill"
        case .paused: return "pause.circle.fill"
        }
    }

    var symbolColor: Color {
        switch tone {
        case .active: return .green
        case .partial: return .accentColor
        case .waiting: return .orange
        case .paused: return .secondary
        }
    }

    var counterCaption: String {
        switch tone {
        case .active, .partial: return "运行中"
        case .waiting: return "待授权"
        case .paused: return "已暂停"
        }
    }
}

private struct StatusSummaryRow: View {
    let summary: MonitoringSummary

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: summary.symbolName)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(summary.symbolColor)
                .frame(width: 32)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(summary.title)
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(summary.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            VStack(alignment: .trailing, spacing: 0) {
                Text("\(summary.runningCount) / 2")
                    .font(.title3.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text(summary.counterCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .fixedSize()
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(summary.runningCount) 项监测运行中，共 2 项；\(summary.counterCaption)")
        }
        .padding(.vertical, 5)
    }
}

// MARK: - 功能与设置行

private struct MonitorRow: View {
    let symbol: String
    let title: String
    let detail: String
    let statusText: String
    let statusColor: Color
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(.semibold))
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(statusText)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 12)

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel(title)
        }
        .padding(.vertical, 6)
    }
}

private struct PermissionRow<Trailing: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(.semibold))
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            trailing()
                .fixedSize()
        }
        .padding(.vertical, 3)
    }
}
