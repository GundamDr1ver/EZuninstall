import AppKit
import CoreServices

/// 通过 FSEvents 监听 /Applications 与 ~/Applications，
/// 发现 .app 被移走（移入废纸篓 / 删除 / 移动）时回调。
/// 不需要「完全磁盘访问权限」即可工作。
@MainActor
final class AppRemovalMonitor {
    var onAppRemoved: ((AppInfo, NSImage?) -> Void)?

    private var stream: FSEventStreamRef?
    private var cache: [String: AppInfo] = [:]
    private var iconCache: [String: NSImage] = [:]
    private var pending: Set<String> = []
    private var generation = 0
    private var isRunning = false

    private let watchRoots: [String] = [
        "/Applications",
        NSHomeDirectory() + "/Applications",
    ]

    func start() {
        guard !isRunning else { return }
        isRunning = true
        generation += 1
        rebuildCache()

        let roots = watchRoots.filter { FileManager.default.fileExists(atPath: $0) }
        guard !roots.isEmpty else { return }

        var context = FSEventStreamContext(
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
        guard let newStream = FSEventStreamCreate(
            kCFAllocatorDefault, callback, &context, roots as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, flags
        ) else {
            isRunning = false
            return
        }
        FSEventStreamSetDispatchQueue(newStream, DispatchQueue.main)
        FSEventStreamStart(newStream)
        stream = newStream
    }

    func stop() {
        isRunning = false
        generation += 1
        pending.removeAll()
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    // MARK: - 事件处理

    private func handle(paths: [String]) {
        guard isRunning else { return }
        let fm = FileManager.default
        for path in paths {
            guard let appPath = AppInfo.appBundlePath(in: path) else { continue }
            if fm.fileExists(atPath: appPath) {
                if cache[appPath] == nil, let info = AppInfo.read(from: appPath) {
                    cache[appPath] = info
                    iconCache[appPath] = AppInfo.rasterizeIcon(for: appPath)
                }
            } else if cache[appPath] != nil, !pending.contains(appPath) {
                pending.insert(appPath)
                // 等待一会儿，排除应用自更新（先删后建）的情况。
                let token = generation
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    self?.confirmRemoval(appPath, generation: token)
                }
            }
        }
    }

    private func confirmRemoval(_ appPath: String, generation token: Int) {
        guard isRunning, token == generation else { return }
        pending.remove(appPath)
        let fm = FileManager.default
        guard var info = cache[appPath], !fm.fileExists(atPath: appPath) else { return }
        cache.removeValue(forKey: appPath)
        let cachedIcon = iconCache.removeValue(forKey: appPath)

        if let trashed = findInTrash(info) {
            info.trashedPath = trashed
        } else {
            // 无法确认在废纸篓时：若同 Bundle ID 的应用仍存在于其他位置，视为「移动」而非卸载。
            let elsewhere = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: info.bundleID)
                .map { $0.resolvingSymlinksInPath().path }
                .filter {
                    $0 != appPath && !$0.contains("/.Trash/") && !$0.hasPrefix("/Volumes/")
                        && fm.fileExists(atPath: $0)
                }
            if !elsewhere.isEmpty { return }
            if cache.values.contains(where: { $0.bundleID == info.bundleID }) { return }
        }
        onAppRemoved?(info, cachedIcon)
    }

    /// 尝试在 ~/.Trash 中找到该应用（无权限时返回 nil）。
    private func findInTrash(_ info: AppInfo) -> String? {
        let trash = NSHomeDirectory() + "/.Trash"
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: trash) else { return nil }
        let base = info.fileBase.lowercased()
        let candidates = items.filter { item in
            let lower = item.lowercased()
            guard lower.hasSuffix(".app") else { return false }
            let stem = String(lower.dropLast(4))
            return stem == base || stem.hasPrefix(base + " ") || stem.hasPrefix(base + ".")
        }
        for item in candidates {
            let path = trash + "/" + item
            if let candidate = AppInfo.read(from: path), candidate.bundleID == info.bundleID {
                return path
            }
        }
        // 读不到 Info.plist（例如权限不足）时保留旧版按文件名匹配的兜底。
        return candidates.first.map { trash + "/" + $0 }
    }

    // MARK: - 应用缓存

    private func rebuildCache() {
        var newCache: [String: AppInfo] = [:]
        var newIconCache: [String: NSImage] = [:]
        for root in watchRoots {
            Self.scan(root, depth: 0, into: &newCache, icons: &newIconCache)
        }
        cache = newCache
        iconCache = newIconCache
    }

    private static func scan(_ dir: String, depth: Int,
                             into cache: inout [String: AppInfo],
                             icons: inout [String: NSImage]) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: dir) else { return }
        for item in items where !item.hasPrefix(".") {
            let path = (dir as NSString).appendingPathComponent(item)
            if item.lowercased().hasSuffix(".app") {
                if let info = AppInfo.read(from: path) {
                    cache[path] = info
                    icons[path] = AppInfo.rasterizeIcon(for: path)
                }
            } else if depth < 2 {
                var isDirectory: ObjCBool = false
                if fm.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
                    scan(path, depth: depth + 1, into: &cache, icons: &icons)
                }
            }
        }
    }
}
