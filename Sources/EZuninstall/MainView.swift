import AppKit
import SwiftUI

struct MainView: View {
    @EnvironmentObject private var state: AppState
    let onQuit: () -> Void

    @State private var githubHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            MonitorSummaryCard(
                runningCount: runningMonitoringCount,
                enabledCount: state.activeMonitoringCount
            )

            VStack(alignment: .leading, spacing: 9) {
                EZSectionTitle(title: "监测功能")
                VStack(spacing: 0) {
                    FeatureRow(
                        symbol: "magnifyingglass",
                        tint: EZTheme.accent,
                        title: "聚焦搜索助手",
                        detail: "在 Spotlight 的唯一 App 结果旁显示「卸载」按钮。",
                        statusText: spotlightStatusText,
                        statusColor: spotlightStatusColor,
                        isOn: $state.spotlightEnabled
                    )
                    insetDivider
                    FeatureRow(
                        symbol: "trash",
                        tint: EZTheme.teal,
                        title: "废纸篓监测",
                        detail: "应用被移到废纸篓后，找出残留配置与缓存并询问是否清理。",
                        statusText: state.trashMonitoringEnabled ? "运行中" : "已关闭",
                        statusColor: state.trashMonitoringEnabled ? EZTheme.success : EZTheme.secondaryText,
                        isOn: $state.trashMonitoringEnabled
                    )
                }
                .ezCard(padding: 0)
            }

            VStack(alignment: .leading, spacing: 9) {
                EZSectionTitle(title: "权限与启动")
                VStack(spacing: 0) {
                    accessibilityRow
                    insetDivider
                    loginRow
                    insetDivider
                    fullDiskAccessRow
                }
                .ezCard(padding: 0)
            }

            privacyNote
            footer
        }
        .padding(.horizontal, 26)
        .padding(.top, 4)
        .padding(.bottom, 18)
        .frame(width: 600)
        .background(background)
    }

    // MARK: - 顶部

    /// 已打开但仍缺少辅助功能授权的聚焦搜索助手不算正在运行。
    private var runningMonitoringCount: Int {
        (state.trashMonitoringEnabled ? 1 : 0)
            + (state.spotlightEnabled && state.accessibilityTrusted ? 1 : 0)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 58, height: 58)

            VStack(alignment: .leading, spacing: 3) {
                Text("EZuninstall")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                Text("Spotlight 一键卸载 · 废纸篓残留清理")
                    .font(.system(size: 12.5))
                    .foregroundStyle(EZTheme.secondaryText)
            }

            Spacer()

            Link(destination: AppMeta.repoURL) {
                HStack(spacing: 6) {
                    GitHubMark().frame(width: 14, height: 14)
                    Text("GitHub")
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(Color.primary.opacity(githubHovered ? 0.12 : 0.065))
                )
                .overlay(Capsule().strokeBorder(EZTheme.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .onHover { githubHovered = $0 }
            .help(AppMeta.repoURL.absoluteString)
            .accessibilityLabel("打开 GitHub 仓库")
        }
    }

    // MARK: - 功能

    private var spotlightStatusText: String {
        guard state.spotlightEnabled else { return "已关闭" }
        return state.accessibilityTrusted ? "运行中" : "等待辅助功能授权"
    }

    private var spotlightStatusColor: Color {
        guard state.spotlightEnabled else { return EZTheme.secondaryText }
        return state.accessibilityTrusted ? EZTheme.success : EZTheme.warning
    }

    private var accessibilityRow: some View {
        SettingsRow(
            symbol: "accessibility",
            tint: EZTheme.accent,
            title: "辅助功能",
            detail: state.accessibilityTrusted
                ? "已授权，聚焦搜索助手可以读取 Spotlight 结果。"
                : "聚焦搜索助手需要读取 Spotlight 的结果行和「卸载」按钮。"
        ) {
            if state.accessibilityTrusted {
                Label("已授权", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(EZTheme.success)
            } else {
                Button("去授权") { state.requestAccessibility() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(EZTheme.accent)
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
            return "已开启。登录后会静默运行，不弹出窗口。"
        case .requiresApproval:
            return "需要在系统设置的「登录项」中允许 EZuninstall。"
        case .notFound, .notRegistered:
            return "登录后自动启动，在后台继续监测。"
        case .unknown:
            return "系统返回了未知的登录项状态。"
        }
    }

    private var loginRow: some View {
        SettingsRow(
            symbol: "power",
            tint: EZTheme.teal,
            title: "登录时自动启动",
            detail: loginDetail
        ) {
            HStack(spacing: 9) {
                if state.loginItemState == .requiresApproval {
                    Button("打开设置") { state.openLoginItemSettings() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                Toggle("", isOn: loginBinding)
                    .labelsHidden()
                    .toggleStyle(EZSwitchToggleStyle())
                    .accessibilityLabel("登录时自动启动")
            }
        }
    }

    private var fullDiskAccessRow: some View {
        SettingsRow(
            symbol: "externaldrive.fill",
            tint: EZTheme.purple,
            title: "完全磁盘访问（可选）",
            detail: "清理其他应用的受保护容器时可授权；不是运行监测的必要条件。"
        ) {
            Button("打开设置") { state.openFullDiskAccessSettings() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    private var insetDivider: some View {
        Divider()
            .opacity(0.55)
            .padding(.leading, 68)
    }

    // MARK: - 底部

    private var privacyNote: some View {
        HStack(spacing: 7) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 12))
                .foregroundStyle(EZTheme.success)
            Text("不保存搜索内容，不连接网络；清理前始终由你勾选确认。")
                .font(.system(size: 11.5))
                .foregroundStyle(EZTheme.secondaryText)
        }
        .padding(.leading, 4)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Text("版本 \(AppMeta.version)")
                .font(.system(size: 11))
                .foregroundStyle(EZTheme.tertiaryText)
            Text("·")
                .font(.system(size: 11))
                .foregroundStyle(EZTheme.tertiaryText)
            Text(state.hasActiveMonitoring ? "关闭窗口后仍在后台监测" : "关闭窗口后将退出")
                .font(.system(size: 11))
                .foregroundStyle(EZTheme.secondaryText)
            Spacer()
            Button("退出 EZuninstall", action: onQuit)
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(EZTheme.secondaryText)
        }
    }

    private var background: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            RadialGradient(
                colors: [EZTheme.accent.opacity(0.13), Color.clear],
                center: .topLeading, startRadius: 20, endRadius: 520
            )
            RadialGradient(
                colors: [EZTheme.teal.opacity(0.07), Color.clear],
                center: .bottomTrailing, startRadius: 20, endRadius: 420
            )
        }
        .ignoresSafeArea()
    }
}

// MARK: - 状态概览

private struct MonitorSummaryCard: View {
    let runningCount: Int
    let enabledCount: Int

    private var title: String {
        switch (runningCount, enabledCount) {
        case (2, _): return "双路监测运行中"
        case (1, 2): return "废纸篓监测运行中"
        case (1, _): return "1 项监测运行中"
        case (0, 2), (0, 1): return "等待辅助功能授权"
        default: return "监测已暂停"
        }
    }

    private var subtitle: String {
        switch (runningCount, enabledCount) {
        case (2, _): return "聚焦搜索与废纸篓都在正常工作。"
        case (1, 2): return "聚焦搜索待授权；废纸篓监测已就绪。"
        case (1, _): return "还有一项监测未开启，可在下方开启。"
        case (0, 2), (0, 1): return "为聚焦搜索助手授予辅助功能权限后即可使用。"
        default: return "打开下方任一开关即可继续守护。"
        }
    }

    private var gradient: LinearGradient {
        runningCount > 0
            ? EZTheme.heroGradient
            : LinearGradient(
                colors: [Color(nsColor: .secondaryLabelColor).opacity(0.85), Color(nsColor: .tertiaryLabelColor).opacity(0.72)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
    }

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white.opacity(0.17))
                    .frame(width: 52, height: 52)
                Image(systemName: iconName)
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.white.opacity(0.86))
                    .lineLimit(1)
            }

            Spacer(minLength: 10)

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(runningCount)")
                    .font(.system(size: 31, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                Text("/ 2")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .opacity(0.72)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 17)
        .foregroundStyle(.white)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(gradient)
                Circle().fill(Color.white.opacity(0.10)).frame(width: 220).offset(x: 235, y: -74)
                Circle().fill(Color.white.opacity(0.07)).frame(width: 135).offset(x: -245, y: 65)
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: EZTheme.accent.opacity(runningCount > 0 ? 0.19 : 0.08), radius: 12, x: 0, y: 6)
    }

    private var iconName: String {
        if runningCount > 0 { return "checkmark.shield.fill" }
        if enabledCount > 0 { return "hourglass" }
        return "pause.circle.fill"
    }
}

// MARK: - 功能行

private struct FeatureRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    let statusText: String
    let statusColor: Color
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 13) {
            EZIconTile(symbol: symbol, tint: tint, dimension: 42)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 14.5, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(EZTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 6, height: 6)
                    Text(statusText)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(statusColor)
                }
            }

            Spacer(minLength: 12)

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(EZSwitchToggleStyle())
                .accessibilityLabel("开启\(title)")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 15)
    }
}

// MARK: - 设置行

private struct SettingsRow<Trailing: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            EZIconTile(symbol: symbol, tint: tint, dimension: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(EZTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)
            trailing()
                .fixedSize()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
    }
}
