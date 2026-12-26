import AppKit

/// 检索应用残留的配置 / 缓存文件。
enum LeftoverScanner {
    /// 可注入的搜索环境，方便让扫描逻辑在临时目录上做单元测试。
    struct Environment {
        var home: String
        var systemLibrary: String
        var tempDirectories: [String]

        static var current: Environment {
            let temp = [darwinDir(_CS_DARWIN_USER_CACHE_DIR),
                        darwinDir(_CS_DARWIN_USER_TEMP_DIR)].compactMap { $0 }
            return Environment(home: NSHomeDirectory(), systemLibrary: "/Library", tempDirectories: temp)
        }

        private static func darwinDir(_ name: Int32) -> String? {
            let length = confstr(name, nil, 0)
            guard length > 0 else { return nil }
            var buffer = [CChar](repeating: 0, count: length)
            confstr(name, &buffer, length)
            let string = String(cString: buffer)
            return string.isEmpty ? nil : (string as NSString).standardizingPath
        }
    }

    static func scan(_ app: AppInfo, environment: Environment = .current) -> [String] {
        let userSubdirectories = [
            "Library/Application Support",
            "Library/Application Support/CrashReporter",
            "Library/Application Scripts",
            "Library/Caches",
            "Library/Containers",
            "Library/Group Containers",
            "Library/Preferences",
            "Library/Preferences/ByHost",
            "Library/Saved Application State",
            "Library/HTTPStorages",
            "Library/WebKit",
            "Library/Cookies",
            "Library/Logs",
            "Library/LaunchAgents",
        ]
        let userDirs = userSubdirectories.map {
            (environment.home as NSString).appendingPathComponent($0)
        }
        let systemSubdirectories = [
            "Application Support", "Caches", "Preferences", "Logs",
            "LaunchAgents", "LaunchDaemons", "PrivilegedHelperTools",
        ]
        let systemDirs = systemSubdirectories.map {
            (environment.systemLibrary as NSString).appendingPathComponent($0)
        }
        let tempDirs = environment.tempDirectories

        let bundleID = app.bundleID.lowercased()
        let names = Set(app.names.map { $0.lowercased() }.filter { $0.count >= 3 })
        let fm = FileManager.default
        var results: [String] = []

        func appendUnique(_ path: String) {
            if !results.contains(path) { results.append(path) }
        }

        for dir in userDirs + systemDirs + tempDirs {
            guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            let isGroup = (dir as NSString).lastPathComponent == "Group Containers"
            let isTemp = tempDirs.contains(dir)
            for entry in entries {
                let lower = entry.lowercased()
                var hit = lower == bundleID || lower.hasPrefix(bundleID + ".")
                if !hit && isGroup {
                    hit = lower.hasSuffix("." + bundleID) || lower.contains(bundleID + ".")
                }
                if !hit && !isTemp {
                    let stem = (lower as NSString).deletingPathExtension
                    hit = names.contains(lower) || names.contains(stem)
                }
                if hit {
                    appendUnique((dir as NSString).appendingPathComponent(entry))
                }
            }
        }

        // 厂商子目录，例如 ~/Library/Application Support/Google/Chrome
        let components = bundleID.split(separator: ".").map(String.init)
        if components.count >= 3, components[1].count >= 3 {
            let vendor = components[1]
            for subdirectory in ["Library/Application Support", "Library/Caches", "Library/Logs"] {
                let dir = (environment.home as NSString).appendingPathComponent(subdirectory)
                guard let entries = try? fm.contentsOfDirectory(atPath: dir),
                      let vendorEntry = entries.first(where: { $0.lowercased() == vendor }) else { continue }
                let vendorPath = (dir as NSString).appendingPathComponent(vendorEntry)
                for entry in (try? fm.contentsOfDirectory(atPath: vendorPath)) ?? []
                where names.contains(entry.lowercased()) || entry.lowercased() == bundleID {
                    appendUnique((vendorPath as NSString).appendingPathComponent(entry))
                }
            }
        }

        // ~/.config/<name>
        let configDir = (environment.home as NSString).appendingPathComponent(".config")
        for entry in (try? fm.contentsOfDirectory(atPath: configDir)) ?? []
        where names.contains(entry.lowercased()) || entry.lowercased() == bundleID {
            appendUnique((configDir as NSString).appendingPathComponent(entry))
        }
        return results
    }

    static func size(of path: String) -> Int64 {
        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isDirectoryKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        if values.isDirectory != true { return Int64(values.totalFileAllocatedSize ?? 0) }
        var total: Int64 = 0
        if let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true }
        ) {
            while let item = enumerator.nextObject() as? URL {
                total += Int64((try? item.resourceValues(forKeys: [.totalFileAllocatedSizeKey])
                    .totalFileAllocatedSize) ?? 0)
            }
        }
        return total
    }
}

/// 删除（优先通过访达移到废纸篓，保留「放回原处」信息）。
enum Cleaner {
    static func remove(_ paths: [String]) -> (removed: Int, failures: [String]) {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        var removed = 0
        var failures: [String] = []
        var adminPaths: [String] = []

        let existing = paths.filter { exists($0) }
        removed += paths.count - existing.count
        guard !existing.isEmpty else { return (removed, failures) }

        // 先尝试通过访达批量移到废纸篓（访达会写入 Put Back 元数据）。
        let finderOK = moveToTrashWithFinder(existing)
        var remaining: [String] = []
        for path in existing {
            if exists(path) { remaining.append(path) } else { removed += 1 }
        }
        if !finderOK && !remaining.isEmpty && existing.count > 1 {
            // 批量失败时逐个尝试访达（避免单个无权限文件阻塞其他文件）。
            var stillRemaining: [String] = []
            for path in remaining {
                _ = moveToTrashWithFinder([path])
                if exists(path) { stillRemaining.append(path) } else { removed += 1 }
            }
            remaining = stillRemaining
        }

        // 访达未能处理的文件（例如无权限、自动化被拒绝或系统目录），回退到 FileManager / 管理员删除。
        for path in remaining {
            do {
                if path.hasPrefix("/private/var/folders") || path.hasPrefix("/var/folders") {
                    try fm.removeItem(atPath: path)
                } else {
                    try fm.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
                }
                removed += 1
            } catch {
                if path.hasPrefix(home + "/") {
                    failures.append("\((path as NSString).abbreviatingWithTildeInPath)：\(error.localizedDescription)")
                } else {
                    adminPaths.append(path)
                }
            }
        }

        if !adminPaths.isEmpty {
            let authorized = runPrivilegedRemove(adminPaths)
            for path in adminPaths {
                if exists(path) {
                    failures.append("\(path)：\(authorized ? "删除失败" : "未获得管理员授权")")
                } else {
                    removed += 1
                }
            }
        }
        return (removed, failures)
    }

    private static func escapeAppleScriptString(_ string: String) -> String {
        string.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// 通过访达删除到废纸篓，确保「放回原处」可用。
    private static func moveToTrashWithFinder(_ paths: [String]) -> Bool {
        let items = paths.map { "POSIX file \"\(escapeAppleScriptString($0))\"" }.joined(separator: ", ")
        let source = "tell application \"Finder\" to delete {\(items)}"
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil
    }

    private static func exists(_ path: String) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: path)) != nil
    }

    /// 系统目录下的文件需要管理员权限。
    private static func runPrivilegedRemove(_ paths: [String]) -> Bool {
        let args = paths.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
        let command = "/bin/rm -rf " + args
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil
    }
}
