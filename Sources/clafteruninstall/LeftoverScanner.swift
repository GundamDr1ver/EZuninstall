import AppKit

/// 检索应用残留的配置 / 缓存文件
enum LeftoverScanner {
    static func scan(_ app: AppInfo) -> [String] {
        let home = NSHomeDirectory()
        let userDirs = [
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
        ].map { home + "/" + $0 }

        let systemDirs = [
            "/Library/Application Support",
            "/Library/Caches",
            "/Library/Preferences",
            "/Library/Logs",
            "/Library/LaunchAgents",
            "/Library/LaunchDaemons",
            "/Library/PrivilegedHelperTools",
        ]

        let tempDirs = [darwinDir(_CS_DARWIN_USER_CACHE_DIR), darwinDir(_CS_DARWIN_USER_TEMP_DIR)].compactMap { $0 }

        let bid = app.bundleID.lowercased()
        let names = Set(app.names.map { $0.lowercased() }.filter { $0.count >= 3 })
        let fm = FileManager.default
        var results: [String] = []

        for dir in userDirs + systemDirs + tempDirs {
            guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            let isGroup = dir.hasSuffix("Group Containers")
            let isTemp = tempDirs.contains(dir)
            for entry in entries {
                let l = entry.lowercased()
                var hit = l == bid || l.hasPrefix(bid + ".")
                if !hit && isGroup { hit = l.hasSuffix("." + bid) || l.contains(bid + ".") }
                if !hit && !isTemp {
                    let stem = (l as NSString).deletingPathExtension
                    hit = names.contains(l) || names.contains(stem)
                }
                if hit {
                    let full = (dir as NSString).appendingPathComponent(entry)
                    if !results.contains(full) { results.append(full) }
                }
            }
        }

        // 厂商子目录，例如 ~/Library/Application Support/Google/Chrome
        let comps = bid.split(separator: ".").map(String.init)
        if comps.count >= 3, comps[1].count >= 3 {
            let vendor = comps[1]
            for sub in ["Library/Application Support", "Library/Caches", "Library/Logs"] {
                let dir = home + "/" + sub
                guard let entries = try? fm.contentsOfDirectory(atPath: dir),
                      let vendorDir = entries.first(where: { $0.lowercased() == vendor }) else { continue }
                let vpath = dir + "/" + vendorDir
                for e in (try? fm.contentsOfDirectory(atPath: vpath)) ?? [] where names.contains(e.lowercased()) {
                    let full = vpath + "/" + e
                    if !results.contains(full) { results.append(full) }
                }
            }
        }

        // ~/.config/<name>
        let configDir = home + "/.config"
        for e in (try? fm.contentsOfDirectory(atPath: configDir)) ?? [] where names.contains(e.lowercased()) || e.lowercased() == bid {
            results.append(configDir + "/" + e)
        }
        return results
    }

    private static func darwinDir(_ name: Int32) -> String? {
        let len = confstr(name, nil, 0)
        guard len > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: len)
        confstr(name, &buf, len)
        let s = String(cString: buf)
        return s.isEmpty ? nil : (s as NSString).standardizingPath
    }

    static func size(of path: String) -> Int64 {
        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isDirectoryKey]
        guard let rv = try? url.resourceValues(forKeys: keys) else { return 0 }
        if rv.isDirectory != true { return Int64(rv.totalFileAllocatedSize ?? 0) }
        var total: Int64 = 0
        if let e = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true }
        ) {
            while let u = e.nextObject() as? URL {
                total += Int64((try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
            }
        }
        return total
    }
}

/// 删除（优先通过访达移到废纸篓，保留「放回原处」信息）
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

        // 先尝试通过访达批量移到废纸篓（访达会写入 Put Back 元数据）
        let finderOK = moveToTrashWithFinder(existing)
        var remaining: [String] = []
        for p in existing {
            if exists(p) {
                remaining.append(p)
            } else {
                removed += 1
            }
        }
        if !finderOK && !remaining.isEmpty && existing.count > 1 {
            // 批量失败时逐个尝试访达（避免单个无权限文件阻塞其他文件）
            var stillRemaining: [String] = []
            for p in remaining {
                _ = moveToTrashWithFinder([p])
                if exists(p) {
                    stillRemaining.append(p)
                } else {
                    removed += 1
                }
            }
            remaining = stillRemaining
        }

        // 访达未能处理的文件（例如无权限、自动化被拒绝或系统目录），回退到 FileManager / 管理员删除
        for p in remaining {
            do {
                if p.hasPrefix("/private/var/folders") || p.hasPrefix("/var/folders") {
                    try fm.removeItem(atPath: p)
                } else {
                    try fm.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil)
                }
                removed += 1
            } catch {
                if p.hasPrefix(home + "/") {
                    failures.append("\((p as NSString).abbreviatingWithTildeInPath)：\(error.localizedDescription)")
                } else {
                    adminPaths.append(p)
                }
            }
        }

        if !adminPaths.isEmpty {
            let authorized = runPrivilegedRemove(adminPaths)
            for p in adminPaths {
                if exists(p) {
                    failures.append("\(p)：\(authorized ? "删除失败" : "未获得管理员授权")")
                } else {
                    removed += 1
                }
            }
        }
        return (removed, failures)
    }

    private static func escapeAppleScriptString(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// 通过访达删除到废纸篓，确保「放回原处」可用
    private static func moveToTrashWithFinder(_ paths: [String]) -> Bool {
        let items = paths.map { "POSIX file \"\(escapeAppleScriptString($0))\"" }.joined(separator: ", ")
        let source = "tell application \"Finder\" to delete {\(items)}"
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil
    }

    private static func exists(_ p: String) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: p)) != nil
    }

    /// 系统目录下的文件需要管理员权限
    private static func runPrivilegedRemove(_ paths: [String]) -> Bool {
        let args = paths.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
        let cmd = "/bin/rm -rf " + args
        let escaped = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil
    }
}
