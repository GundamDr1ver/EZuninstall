import AppKit
import Foundation

/// 一个应用程序包的基本信息。两个卸载入口共享这份模型。
struct AppInfo: Hashable, Sendable {
    let bundleID: String
    let displayName: String
    /// 文件名（不含 .app）
    let fileBase: String
    /// 用于匹配残留文件的名称集合
    let names: [String]
    let path: String
    var trashedPath: String?

    static func read(from appPath: String) -> AppInfo? {
        guard let dict = NSDictionary(contentsOfFile: appPath + "/Contents/Info.plist") as? [String: Any],
              let bundleID = dict["CFBundleIdentifier"] as? String, !bundleID.isEmpty else { return nil }

        let fileBase = ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
        var names: [String] = []
        func add(_ name: String?) {
            guard let name, !name.isEmpty, !names.contains(name) else { return }
            names.append(name)
        }

        let bundle = Bundle(path: appPath)
        let localized = bundle?.localizedInfoDictionary
        add(fileBase)
        add(dict["CFBundleName"] as? String)
        add(dict["CFBundleDisplayName"] as? String)
        add(localized?["CFBundleName"] as? String)
        add(localized?["CFBundleDisplayName"] as? String)

        func nonEmpty(_ value: Any?) -> String? {
            guard let value = value as? String, !value.isEmpty else { return nil }
            return value
        }
        let displayName = nonEmpty(localized?["CFBundleDisplayName"])
            ?? nonEmpty(localized?["CFBundleName"])
            ?? nonEmpty(dict["CFBundleDisplayName"])
            ?? nonEmpty(dict["CFBundleName"])
            ?? fileBase

        return AppInfo(bundleID: bundleID, displayName: displayName, fileBase: fileBase,
                       names: names, path: appPath)
    }

    /// 立即将应用图标栅格化到内存，避免移入废纸篓后因权限问题无法读取图标。
    static func rasterizeIcon(for appPath: String, size: CGFloat = 128) -> NSImage {
        let source = NSWorkspace.shared.icon(forFile: appPath)
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()
        source.draw(in: NSRect(x: 0, y: 0, width: size, height: size),
                    from: .zero, operation: .copy, fraction: 1.0)
        image.unlockFocus()
        return image
    }

    static func appBundlePath(in path: String) -> String? {
        var components: [String] = []
        for component in (path as NSString).pathComponents {
            components.append(component)
            if component.lowercased().hasSuffix(".app") {
                return NSString.path(withComponents: components)
            }
        }
        return nil
    }
}
