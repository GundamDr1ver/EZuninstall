import AppKit
import Carbon

func isLoginLaunch(_ event: NSAppleEventDescriptor?) -> Bool {
    event?.eventID == AEEventID(kAEOpenApplication)
        && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
}

func nameKey(_ name: String) -> String {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let value = trimmed.precomposedStringWithCanonicalMapping.lowercased()
    return value.hasSuffix(".app") ? String(value.dropLast(4)) : value
}

/// 只有位于可写应用目录、非符号链接、非嵌套包、也不是我们自己的 App 才允许卸载。
func allowedApp(_ url: URL, roots: [URL], ownURL: URL? = nil) -> Bool {
    let path = url.standardizedFileURL
    guard path.pathExtension.lowercased() == "app",
          path == path.resolvingSymlinksInPath(),
          path != ownURL?.standardizedFileURL else { return false }
    return roots.contains { root in
        let prefix = root.standardizedFileURL.path + "/"
        guard path.path.hasPrefix(prefix) else { return false }
        let relative = String(path.path.dropFirst(prefix.count))
        return !relative.split(separator: "/").dropLast().contains {
            $0.lowercased().hasSuffix(".app")
        }
    }
}

enum AppRoots {
    static var writable: [URL] {
        [URL(fileURLWithPath: "/Applications"),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    }

    static var search: [URL] {
        writable + [URL(fileURLWithPath: "/System/Applications"),
                    URL(fileURLWithPath: "/System/Library/CoreServices")]
    }
}

/// 扫描 Spotlight 可解析的应用名称。只有唯一匹配才认为是安全的卸载目标。
struct AppCatalog {
    var names: [String: Set<URL>] = [:]

    init(roots: [URL]) {
        let fm = FileManager.default
        for root in roots {
            guard let files = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                             options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in files where url.pathExtension.lowercased() == "app" {
                files.skipDescendants()
                guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                let bundle = Bundle(url: url)
                let localized = bundle?.localizedInfoDictionary
                let labels = [url.lastPathComponent, fm.displayName(atPath: url.path),
                              localized?["CFBundleDisplayName"] as? String,
                              localized?["CFBundleName"] as? String,
                              bundle?.infoDictionary?["CFBundleDisplayName"] as? String,
                              bundle?.infoDictionary?["CFBundleName"] as? String].compactMap { $0 }
                for label in labels {
                    names[nameKey(label), default: []].insert(url.standardizedFileURL)
                }
            }
        }
    }

    func resolve(_ name: String) -> URL? {
        guard let matches = names[nameKey(name)], matches.count == 1 else { return nil }
        return matches.first
    }
}

/// 优先把按钮放在 Spotlight 结果行内；空间不足时放到窗口下沿。
func buttonFrame(row: CGRect, labelEnd: CGFloat, hintStart: CGFloat?, window: CGRect) -> CGRect {
    let width: CGFloat = 68
    let height: CGFloat = 26
    let right = min(hintStart ?? row.maxX - 12, row.maxX - 12) - 10
    if right - width > labelEnd + 16 && row.height >= height {
        return CGRect(x: right - width, y: row.midY - height / 2, width: width, height: height)
    }
    return CGRect(x: window.maxX - 154, y: window.maxY + 8, width: 154, height: 30)
}
