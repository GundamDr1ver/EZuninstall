import AppKit
import ApplicationServices
import Combine
import ServiceManagement

enum AppMeta {
    static let repoURL = URL(string: "https://github.com/GundamDr1ver/EZuninstall")!

    static var name: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? "EZuninstall"
    }

    static var version: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        if let build, build != version { return "\(version) (\(build))" }
        return version
    }
}

enum LoginItemState: Equatable {
    case enabled
    case notRegistered
    case requiresApproval
    case notFound
    case unknown(Int)

    var isOn: Bool {
        self == .enabled || self == .requiresApproval
    }
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    private enum Key {
        static let trashMonitoring = "trashMonitoringEnabled"
        static let spotlightAssistant = "spotlightAssistantEnabled"
    }

    @Published var trashMonitoringEnabled: Bool {
        didSet {
            guard oldValue != trashMonitoringEnabled else { return }
            defaults.set(trashMonitoringEnabled, forKey: Key.trashMonitoring)
            onSettingsChanged?()
        }
    }

    @Published var spotlightEnabled: Bool {
        didSet {
            guard oldValue != spotlightEnabled else { return }
            defaults.set(spotlightEnabled, forKey: Key.spotlightAssistant)
            onSettingsChanged?()
        }
    }

    @Published private(set) var accessibilityTrusted: Bool
    @Published private(set) var loginItemState: LoginItemState = .notRegistered
    @Published private(set) var loginItemError: String?

    var onSettingsChanged: (() -> Void)?
    private let defaults: UserDefaults

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.trashMonitoringEnabled = defaults.object(forKey: Key.trashMonitoring) as? Bool ?? true
        self.spotlightEnabled = defaults.object(forKey: Key.spotlightAssistant) as? Bool ?? true
        self.accessibilityTrusted = AXIsProcessTrusted()
        refreshStatus()
    }

    var activeMonitoringCount: Int {
        (trashMonitoringEnabled ? 1 : 0) + (spotlightEnabled ? 1 : 0)
    }

    var hasActiveMonitoring: Bool { activeMonitoringCount > 0 }

    var launchAtLogin: Bool { loginItemState.isOn }

    /// 定时和授权回调都会调用，用来刷新系统权限及登录项状态。
    func refreshStatus() {
        let trusted = AXIsProcessTrusted()
        if accessibilityTrusted != trusted { accessibilityTrusted = trusted }

        let status = SMAppService.mainApp.status
        let newState: LoginItemState
        switch status {
        case .enabled: newState = .enabled
        case .notRegistered: newState = .notRegistered
        case .requiresApproval: newState = .requiresApproval
        case .notFound: newState = .notFound
        @unknown default: newState = .unknown(status.rawValue)
        }
        if loginItemState != newState { loginItemState = newState }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        loginItemError = nil
        let service = SMAppService.mainApp
        do {
            if enabled {
                switch service.status {
                case .enabled: break
                case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
                default: try service.register()
                }
                if service.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            } else if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            }
        } catch {
            NSLog("[EZuninstall] Login item error: \(error.localizedDescription)")
            loginItemError = "请在系统设置中检查「登录项」权限。"
        }
        refreshStatus()
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        refreshStatus()
        if !trusted { openAccessibilitySettings() }
    }

    func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    func openFullDiskAccessSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
    }

    func openLoginItemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private func open(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }
}
