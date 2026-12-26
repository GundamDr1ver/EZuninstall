import Foundation
import ServiceManagement

/// 全局配置
enum AppMeta {
    /// 仓库地址
    static let repoURL = URL(string: "https://github.com/GundamDr1ver/clafteruninstall")!

    static var name: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? "clafteruninstall"
    }

    static var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        if let b, b != v { return "\(v) (\(b))" }
        return v
    }
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()
    private static let key = "monitoringEnabled"

    @Published var monitoringEnabled: Bool = true {
        didSet {
            onMonitoringChanged?(monitoringEnabled)
        }
    }

    var onMonitoringChanged: ((Bool) -> Void)?

    private init() {}
}

/// 开机自启（监控开启时注册为登录项，保证后台常驻）
enum LoginItem {
    static func set(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                if service.status != .enabled { try service.register() }
            } else if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            }
        } catch {
            NSLog("[clafteruninstall] LoginItem error: \(error.localizedDescription)")
        }
    }
}
