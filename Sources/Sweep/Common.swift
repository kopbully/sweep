import Foundation
import AppKit

// MARK: - 字节/时间格式化

extension Int64 {
    var bytesText: String {
        if self < 1024 && self >= 0 { return "\(self) B" }
        return ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }

    /// 0 字节时显示占位符，避免出现 "Zero KB" 这种不自然的读数
    var sizeText: String {
        self <= 0 ? "—" : bytesText
    }
}

func relativeDate(_ date: Date) -> String {
    let f = RelativeDateTimeFormatter()
    f.unitsStyle = .abbreviated
    f.locale = Locale(identifier: "zh_CN")
    return f.localizedString(for: date, relativeTo: Date())
}

// MARK: - 危险路径保护清单

enum PathSafety {
    /// 绝对不允许触碰的路径（无论请求来自哪个模块）
    static let protected: [String] = [
        "/", "/System", "/Library", "/private", "/etc", "/var", "/usr", "/bin", "/sbin",
        "/Applications", "/Users", "/dev", "/cores", "/opt", "/Volumes",
        NSHomeDirectory() + "/Library",
        NSHomeDirectory() + "/Desktop",
        NSHomeDirectory() + "/Documents",
        NSHomeDirectory() + "/Movies",
        NSHomeDirectory() + "/Music",
        NSHomeDirectory() + "/Pictures",
        NSHomeDirectory() + "/Public",
        NSHomeDirectory() + "/.ssh",
        NSHomeDirectory() + "/.gnupg",
    ]

    /// 永久删除仅允许发生在这些白名单前缀之下（缓存/日志/开发工具/Trash）
    static let permanentAllowed: [String] = [
        NSHomeDirectory() + "/Library/Caches",
        NSHomeDirectory() + "/Library/Logs",
        NSHomeDirectory() + "/Library/Developer",
        NSHomeDirectory() + "/Library/HTTPStorages",
        NSHomeDirectory() + "/Library/WebKit",
        NSHomeDirectory() + "/Library/Saved Application State",
        NSHomeDirectory() + "/Library/Cookies",
        NSHomeDirectory() + "/.Trash",
        NSHomeDirectory() + "/.npm",
        NSHomeDirectory() + "/.cache",
        NSHomeDirectory() + "/.gradle",
        NSHomeDirectory() + "/.m2",
        NSHomeDirectory() + "/.cargo",
        // VS Code 只放行明确的缓存目录，设置/插件/工作区仍在保护范围内
        NSHomeDirectory() + "/Library/Application Support/Code/Cache",
        NSHomeDirectory() + "/Library/Application Support/Code/CachedData",
        NSHomeDirectory() + "/Library/Application Support/Code/GPUCache",
        NSHomeDirectory() + "/Library/Application Support/Code/Code Cache",
        // pnpm 内容寻址仓库（用户显式审阅后才可清理）
        NSHomeDirectory() + "/Library/pnpm/store",
        // AI 模型与 agent 数据（实战排查沉淀；模型缓存可再生，agent 数据需用户确认）
        NSHomeDirectory() + "/.codex/sessions",
        NSHomeDirectory() + "/.codex/thread_history_1.sqlite",
        NSHomeDirectory() + "/.workbuddy/logs",
        NSHomeDirectory() + "/.workbuddy/traces",
        // AI 工具缓存/由用户决定的数据（XicoClean 逆向取证的分类思路）
        NSHomeDirectory() + "/.claude/telemetry",
        NSHomeDirectory() + "/.claude/projects",
        NSHomeDirectory() + "/.codex/artifacts",
        NSHomeDirectory() + "/.codex/generated_images",
        NSHomeDirectory() + "/.codex/worktrees",
        NSHomeDirectory() + "/.lmstudio/models",
        NSHomeDirectory() + "/.ollama/models",
        // Docker Desktop 的 VM 磁盘（稀疏文件；删除即清空镜像/容器/卷）
        NSHomeDirectory() + "/Library/Containers/com.docker.docker/Data/vms/0/data",
        // 语音/模型运行引擎与工具链（删除后相关功能首次使用重新下载，需用户显式勾选）
        NSHomeDirectory() + "/Library/Application Support/VoiceStudio/runtime",
        NSHomeDirectory() + "/Library/Application Support/Doubao/sandbox_runtime",
        NSHomeDirectory() + "/Library/Application Support/Doubao/sdk_storage",
        NSHomeDirectory() + "/.rustup",
        "/private/var/log",
    ]

    /// Chromium/Electron 及常见运行时的可再生缓存目录名（小写，用于通配识别）。
    static let cacheLeafNames: Set<String> = Set([
        "cache", "code cache", "gpucache", "cacheddata", "cachedextensionvsixs",
        "dawnGraphiteCache", "dawnwebgpucache", "graphitedawncache", "grshadercache",
        "shadercache", "blob_storage", "cachestorage", "component_crx_cache",
        "crashpad", "crashreporter",
    ].map { $0.lowercased() })

    /// 沙盒应用的缓存/临时目录：~/Library/Containers/<bundle>/Data/Library/Caches 或 /Data/tmp。
    static func isContainerCache(_ path: String) -> Bool {
        let seg = path.split(separator: "/").map(String.init)
        guard let i = seg.firstIndex(of: "Containers"), i >= 1, seg[i - 1] == "Library",
              i + 2 < seg.count, seg[i + 2] == "Data" else { return false }
        if i + 4 < seg.count, seg[i + 3] == "Library", seg[i + 4] == "Caches" { return true }
        if i + 3 < seg.count, seg[i + 3] == "tmp" { return true }
        return false
    }

    /// 应用支持目录里以缓存目录名结尾的叶子（~/Library/Application Support/<app>/…/Cache 等）。
    static func isAppSupportCacheLeaf(_ path: String) -> Bool {
        let seg = path.split(separator: "/").map(String.init)
        guard let i = seg.firstIndex(of: "Application Support"), i >= 1, seg[i - 1] == "Library" else { return false }
        return cacheLeafNames.contains((path as NSString).lastPathComponent.lowercased())
    }

    /// 是否属于「应用缓存」这一放宽项：沙盒缓存/临时目录，或支持目录里的标准缓存叶子。
    static func isAppCache(_ path: String) -> Bool {
        isContainerCache(path) || isAppSupportCacheLeaf(path)
    }

    /// 该路径是否允许永久删除（严格白名单）。父目录 symlink 必须先解析，
    /// 防止形如 ~/Library/Caches/link -> ~/Documents 的路径逃出白名单。
    static func canDelete(_ path: String) -> Bool {
        let p = canonicalPathPreservingFinalSymlink(path)
        if isProtected(p) { return false }
        if isAppCache(p) { return true }
        return permanentAllowed.contains {
            isSameOrDescendant(p, of: canonicalPathPreservingFinalSymlink($0))
        }
    }

    /// 需要连同后代一起保护的敏感目录。其余 protected 项只保护目录本身，
    /// 否则 ~/Library/Caches 与 /Applications/Foo.app 等合法目标会被整棵树拦截。
    static let protectedTrees: [String] = [
        NSHomeDirectory() + "/.ssh",
        NSHomeDirectory() + "/.gnupg",
        // 云与集群凭据：XicoClean 逆向取证确认 These 永久排除，任何模块都不得触碰
        NSHomeDirectory() + "/.aws",
        NSHomeDirectory() + "/.config/gcloud",
        NSHomeDirectory() + "/.kube",
        // Rake Guard 的 KEEP 清单：钥匙串、云盘、邮件、iOS 备份永不触碰
        NSHomeDirectory() + "/Library/Keychains",
        NSHomeDirectory() + "/Library/Mobile Documents",
        NSHomeDirectory() + "/Library/CloudStorage",
        NSHomeDirectory() + "/Library/Mail",
        NSHomeDirectory() + "/Library/Messages",
        NSHomeDirectory() + "/Library/Application Support/MobileSync",
    ]

    /// 按路径组件后缀保护：任何位置的照片库都不允许删除，
    /// 即使它落在某项通配扫描名单里（Rake Guard 的 componentSuffix 档）。
    static let protectedComponentSuffixes = [".photoslibrary"]

    /// 废纸篓入口额外拒绝再次处理 ~/.Trash；永久清空废纸篓仍走严格白名单。
    static let trashProtectedTrees: [String] = protectedTrees + [
        NSHomeDirectory() + "/.Trash",
    ]

    /// 解析父目录别名，但保留最后一段 symlink 本身，避免误移动链接目标。
    static func canonicalURLPreservingFinalSymlink(_ url: URL) -> URL {
        let normalized = url.standardizedFileURL
        return normalized.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(normalized.lastPathComponent)
    }

    static func canonicalPathPreservingFinalSymlink(_ path: String) -> String {
        canonicalURLPreservingFinalSymlink(URL(fileURLWithPath: path)).path
    }

    private static func canonicalProtectedTreePaths() -> [String] {
        protectedTrees.flatMap { root in
            let lexical = (root as NSString).standardizingPath
            let resolved = URL(fileURLWithPath: lexical).resolvingSymlinksInPath().path
            return lexical == resolved ? [lexical] : [lexical, resolved]
        }
    }

    static func isSameOrDescendant(_ path: String, of root: String) -> Bool {
        let p = (path as NSString).standardizingPath
        let r = (root as NSString).standardizingPath
        return p == r || p.hasPrefix(r + "/")
    }

    static func isStrictDescendant(_ path: String, of root: String) -> Bool {
        let p = (path as NSString).standardizingPath
        let r = (root as NSString).standardizingPath
        return p.hasPrefix(r + "/")
    }

    static func isTrashProtected(_ path: String) -> Bool {
        let p = canonicalPathPreservingFinalSymlink(path)
        let roots = trashProtectedTrees.flatMap { root in
            let lexical = (root as NSString).standardizingPath
            let resolved = URL(fileURLWithPath: lexical).resolvingSymlinksInPath().path
            return lexical == resolved ? [lexical] : [lexical, resolved]
        }
        return roots.contains { isSameOrDescendant(p, of: $0) }
    }

    /// 该路径是否允许移入废纸篓。extraAllow 只扩大位置范围，绝不绕过敏感目录保护。
    static func canTrash(_ path: String, extraAllow: [String] = []) -> Bool {
        let p = canonicalPathPreservingFinalSymlink(path)
        if isProtected(p) || isTrashProtected(p) { return false }
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path
        if isStrictDescendant(p, of: home) { return true }
        return extraAllow.contains {
            isSameOrDescendant(p, of: canonicalPathPreservingFinalSymlink($0))
        }
    }

    static func isProtected(_ path: String) -> Bool {
        let p = canonicalPathPreservingFinalSymlink(path)
        if protected.contains(where: {
            let lexical = ($0 as NSString).standardizingPath
            return p == lexical || p == URL(fileURLWithPath: lexical).resolvingSymlinksInPath().path
        }) { return true }
        if p.split(separator: "/").contains(where: { component in
            protectedComponentSuffixes.contains { component.hasSuffix($0) }
        }) { return true }
        return canonicalProtectedTreePaths().contains { isSameOrDescendant(p, of: $0) }
    }
}

// MARK: - 删除帮助（把删除策略集中在一处）

enum Remover {
    enum Mode {
        case trash      // 进废纸篓，可恢复
        case permanent  // 永久删除
    }

    struct AdminRemovalInvocation {
        let executableURL: URL
        let arguments: [String]
    }

    private static let adminRemovalScript = """
    on run argv
        if (count of argv) is not 1 then error "missing target path"
        set targetPath to item 1 of argv
        do shell script "/bin/rm -rf -- " & quoted form of targetPath with administrator privileges
    end run
    """

    static func adminRemovalInvocation(for path: String) -> AdminRemovalInvocation {
        AdminRemovalInvocation(executableURL: URL(fileURLWithPath: "/usr/bin/osascript"),
                               arguments: ["-e", adminRemovalScript, "--", path])
    }

    static func pathExistsUsingLstat(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    @discardableResult
    static func trashItem(at url: URL,
                          extraAllow: [String] = [],
                          fileManager: FileManager = .default) throws -> URL? {
        let target = PathSafety.canonicalURLPreservingFinalSymlink(url)
        guard PathSafety.canTrash(target.path, extraAllow: extraAllow) else {
            throw NSError(domain: "Sweep.PathSafety", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "此位置受保护，未移入废纸篓"])
        }
        var destination: NSURL?
        try fileManager.trashItem(at: target, resultingItemURL: &destination)
        OperationsLog.write("TRASH \(target.path)")
        return destination as URL?
    }

    /// 返回是否有失败项。调用方负责先确认。
    /// extraAllow 只放行调用方声明的位置范围，不会绕过敏感目录保护。
    @discardableResult
    static func remove(_ paths: [String], mode: Mode, extraAllow: [String] = []) -> (removed: Int, failed: Int) {
        var removed = 0
        var failed = 0
        let allow = extraAllow.map { ($0 as NSString).standardizingPath }
        for path in paths {
            let std = (path as NSString).standardizingPath
            let canonical = PathSafety.canonicalPathPreservingFinalSymlink(std)
            // 调用方白名单必须与原始路径和解析后的真实路径一致；父 symlink 逃出声明范围时拒绝。
            let explicitlyAllowed = allow.contains {
                PathSafety.isSameOrDescendant(std, of: $0)
                    && PathSafety.isSameOrDescendant(canonical, of: $0)
            }
            let url = URL(fileURLWithPath: canonical)
            switch mode {
            case .trash:
                do {
                    _ = try trashItem(at: url, extraAllow: allow)
                    removed += 1
                } catch {
                    failed += 1
                    OperationsLog.write("FAIL(trash) \(url.path): \(error.localizedDescription)")
                }
            case .permanent:
                let allowed = (PathSafety.canDelete(std) || explicitlyAllowed) && !PathSafety.isProtected(std)
                guard allowed else {
                    OperationsLog.write("SKIP(protected) \(path)")
                    failed += 1
                    continue
                }
                do {
                    try FileManager.default.removeItem(at: url)
                    removed += 1
                    OperationsLog.write("DELETE \(url.path)")
                } catch {
                    failed += 1
                    OperationsLog.write("FAIL(delete) \(url.path): \(error.localizedDescription)")
                }
            }
        }
        return (removed, failed)
    }

    static func adminRemove(_ path: String,
                            run: (AdminRemovalInvocation) throws -> Int32,
                            exists: (String) -> Bool = pathExistsUsingLstat) throws {
        guard exists(path) else {
            throw NSError(domain: "Sweep.AdminRemove", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "目标已不存在"])
        }
        let invocation = adminRemovalInvocation(for: path)
        let status = try run(invocation)
        guard status == 0 else {
            throw NSError(domain: "Sweep.AdminRemove", code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: "管理员删除失败（退出码 \(status)）"])
        }
        guard !exists(path) else {
            throw NSError(domain: "Sweep.AdminRemove", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "授权命令完成，但目标仍然存在"])
        }
        OperationsLog.write("ADMIN-DELETE \(path)")
    }

    /// 需要管理员权限的永久删除。路径只通过 argv 传递，不拼接进脚本或 shell 源码。
    static func adminRemove(_ path: String) throws {
        try adminRemove(path, run: { invocation in
            let process = Process()
            process.executableURL = invocation.executableURL
            process.arguments = invocation.arguments
            let stderr = Pipe()
            process.standardError = stderr
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                let data = stderr.fileHandleForReading.readDataToEndOfFile()
                let message = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if !message.isEmpty {
                    OperationsLog.write("FAIL(admin) \(path): \(message)")
                }
            }
            return process.terminationStatus
        })
    }
}

// MARK: - 目录/文件大小统计

enum Sizer {
    private struct FileIdentity: Hashable {
        let device: dev_t
        let inode: ino_t
    }

    /// 一次遍历同时得到的两种口径
    ///
    /// `logical` 是文件内容长度之和（st_size）；`allocated` 是实际占用的磁盘块
    /// （st_blocks × 512，与 `du` 同一口径）。稀疏文件、APFS 克隆、压缩文件
    /// 会让两者相差极大——Docker 的 Docker.raw 逻辑 228 GB、实际只占 0.23 GB，
    /// 拿逻辑值当"占用"会把一个目录虚报成比整块盘还大。
    struct Measure {
        var logical: Int64 = 0
        var allocated: Int64 = 0
    }

    /// 递归测量；不跟随符号链接；同一顶层树内硬链接只计一次
    static func measure(_ path: String) -> Measure {
        let root = (path as NSString).standardizingPath
        var rootStat = stat()
        guard lstat(root, &rootStat) == 0 else { return Measure() }
        let kind = rootStat.st_mode & S_IFMT
        if kind == S_IFREG {
            return Measure(logical: Int64(rootStat.st_size),
                           allocated: Int64(rootStat.st_blocks) * 512)
        }
        guard kind == S_IFDIR else { return Measure() }
        guard let en = FileManager.default.enumerator(at: URL(fileURLWithPath: root),
                                                      includingPropertiesForKeys: [],
                                                      options: []) else { return Measure() }
        var measure = Measure(allocated: Int64(rootStat.st_blocks) * 512)
        var seenInodes = Set<FileIdentity>()
        for case let url as URL in en {
            var st = stat()
            guard lstat(url.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { continue }
            if st.st_nlink > 1 {
                let identity = FileIdentity(device: st.st_dev, inode: st.st_ino)
                if !seenInodes.insert(identity).inserted { continue }
            }
            measure.logical += Int64(st.st_size)
            measure.allocated += Int64(st.st_blocks) * 512
        }
        return measure
    }

    /// 递归逻辑大小（若路径不存在返回 0）
    static func size(_ path: String) -> Int64 {
        measure(path).logical
    }

    /// 递归实际占用（若路径不存在返回 0）
    static func allocated(_ path: String) -> Int64 {
        measure(path).allocated
    }

    /// 同上，语义更明确：界面上凡是「占多少空间 / 能腾出多少」都取这个值
    static func footprint(_ path: String) -> Int64 {
        measure(path).allocated
    }

    /// 目录的递归大小（若路径不存在返回 0）
    static func sizeIfPresent(_ path: String) -> Int64 {
        size(path)
    }
}

// MARK: - 操作日志

/// 运行期路径：测试可以改写到临时目录，避免污染真实日志与历史
enum RuntimePaths {
    nonisolated(unsafe) static var logDirectoryOverride: String?

    static var logDirectory: String {
        logDirectoryOverride ?? NSHomeDirectory() + "/Library/Logs/Sweep"
    }
}

enum OperationsLog {
    private static var dir: String { RuntimePaths.logDirectory }
    static var logPath: String { dir + "/operations.log" }

    static func write(_ line: String) {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let ts = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .medium)
        try? ("[\(ts)] \(line)\n").append(to: URL(fileURLWithPath: logPath))
    }
}

extension String {
    func append(to url: URL) throws {
        if let fh = FileHandle(forWritingAtPath: url.path) {
            defer { try? fh.close() }
            _ = try? fh.seekToEnd()
            try fh.write(contentsOf: data(using: .utf8) ?? Data())
        } else {
            let body = hasSuffix("\n") ? self : self + "\n"
            try body.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - ~/ 展开

extension String {
    var expandingTilde: String {
        (self as NSString).expandingTildeInPath
    }
}
