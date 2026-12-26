import AppKit
import CoreServices

struct AppInfo: Hashable, Sendable {
    let bundleID: String
    let displayName: String
    /// 文件名（不含 .app）
    let fileBase: String
    /// 用于匹配残留文件的名称集合
    let names: [String]
    let path: String
    var trashedPath: String?
}

/// 通过 FSEvents 监听 /Applications 与 ~/Applications，
/// 发现 .app 被移走（移入废纸篓 / 删除）时回调。
/// 不需要“完全磁盘访问权限”即可工作。
@MainActor
final class AppRemovalMonitor {
    var onAppRemoved: ((AppInfo, NSImage?) -> Void)?

    private var stream: FSEventStreamRef?
    private var cache: [String: AppInfo] = [:]
    private var iconCache: [String: NSImage] = [:]
    private var pending: Set<String> = []

    private var watchRoots: [String] {
        ["/Applications", NSHomeDirectory() + "/Applications"]
    }

    func start() {
        guard stream == nil else { return }
        rebuildCache()

        let roots = watchRoots.filter { FileManager.default.fileExists(atPath: $0) }
        var ctx = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, eventPaths, _, _ in
            guard let info else { return }
            let monitor = Unmanaged<AppRemovalMonitor>.fromOpaque(info).takeUnretainedValue()
            let cfPaths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
            let paths = (cfPaths as NSArray).compactMap { $0 as? String }
            MainActor.assumeIsolated { monitor.handle(paths: paths) }
        }
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer
        )
        guard let s = FSEventStreamCreate(
            kCFAllocatorDefault, callback, &ctx, roots as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, flags
        ) else { return }
        FSEventStreamSetDispatchQueue(s, DispatchQueue.main)
        FSEventStreamStart(s)
        stream = s
    }

    func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }

    // MARK: - 事件处理

    private func handle(paths: [String]) {
        let fm = FileManager.default
        for p in paths {
            guard let appPath = Self.appBundlePath(in: p) else { continue }
            if fm.fileExists(atPath: appPath) {
                if cache[appPath] == nil, let info = Self.readInfo(appPath) {
                    cache[appPath] = info
                    iconCache[appPath] = Self.rasterizeIcon(for: appPath)
                }
            } else if cache[appPath] != nil, !pending.contains(appPath) {
                pending.insert(appPath)
                // 等待一会儿，排除应用自更新（先删后建）的情况
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    self?.confirmRemoval(appPath)
                }
            }
        }
    }

    private func confirmRemoval(_ appPath: String) {
        pending.remove(appPath)
        let fm = FileManager.default
        guard var info = cache[appPath], !fm.fileExists(atPath: appPath) else { return }
        cache.removeValue(forKey: appPath)
        let cachedIcon = iconCache.removeValue(forKey: appPath)

        if let trashed = findInTrash(info) {
            info.trashedPath = trashed
        } else {
            // 无法确认在废纸篓时：若同 Bundle ID 的应用仍存在于其他位置，视为“移动”而非卸载
            let elsewhere = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: info.bundleID)
                .map { $0.resolvingSymlinksInPath().path }
                .filter { $0 != appPath && !$0.contains("/.Trash/") && !$0.hasPrefix("/Volumes/") && fm.fileExists(atPath: $0) }
            if !elsewhere.isEmpty { return }
            if cache.values.contains(where: { $0.bundleID == info.bundleID }) { return }
        }
        onAppRemoved?(info, cachedIcon)
    }

    /// 尝试在 ~/.Trash 中找到该应用（无权限时返回 nil）
    private func findInTrash(_ info: AppInfo) -> String? {
        let trash = NSHomeDirectory() + "/.Trash"
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: trash) else { return nil }
        let base = info.fileBase.lowercased()
        guard let hit = items.first(where: {
            let l = $0.lowercased()
            return l.hasSuffix(".app") && l.hasPrefix(base)
        }) else { return nil }
        return trash + "/" + hit
    }

    // MARK: - 应用缓存

    private func rebuildCache() {
        var c: [String: AppInfo] = [:]
        var ic: [String: NSImage] = [:]
        for root in watchRoots { Self.scan(root, depth: 0, into: &c, icons: &ic) }
        cache = c
        iconCache = ic
    }

    private static func scan(_ dir: String, depth: Int, into c: inout [String: AppInfo], icons: inout [String: NSImage]) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: dir) else { return }
        for item in items where !item.hasPrefix(".") {
            let p = (dir as NSString).appendingPathComponent(item)
            if item.lowercased().hasSuffix(".app") {
                if let info = readInfo(p) {
                    c[p] = info
                    icons[p] = rasterizeIcon(for: p)
                }
            } else if depth < 2 {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue {
                    scan(p, depth: depth + 1, into: &c, icons: &icons)
                }
            }
        }
    }

    /// 立即将应用图标栅格化到内存，避免移入废纸篓后因无 ~/.Trash 权限导致无法读取图标
    static func rasterizeIcon(for appPath: String, size: CGFloat = 128) -> NSImage {
        let src = NSWorkspace.shared.icon(forFile: appPath)
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocus()
        src.draw(in: NSRect(x: 0, y: 0, width: size, height: size),
                 from: .zero, operation: .copy, fraction: 1.0)
        img.unlockFocus()
        return img
    }

    static func appBundlePath(in path: String) -> String? {
        var acc: [String] = []
        for comp in (path as NSString).pathComponents {
            acc.append(comp)
            if comp.lowercased().hasSuffix(".app") { return NSString.path(withComponents: acc) }
        }
        return nil
    }

    static func readInfo(_ appPath: String) -> AppInfo? {
        guard let dict = NSDictionary(contentsOfFile: appPath + "/Contents/Info.plist") as? [String: Any],
              let bid = dict["CFBundleIdentifier"] as? String, !bid.isEmpty else { return nil }
        let fileBase = ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
        let bundleName = dict["CFBundleName"] as? String
        let displayName = (dict["CFBundleDisplayName"] as? String) ?? bundleName ?? fileBase
        var names: [String] = []
        for n in [fileBase, bundleName, dict["CFBundleDisplayName"] as? String].compactMap({ $0 })
        where !names.contains(n) {
            names.append(n)
        }
        return AppInfo(bundleID: bid, displayName: displayName, fileBase: fileBase, names: names, path: appPath)
    }
}
