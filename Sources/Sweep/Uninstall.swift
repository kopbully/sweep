import SwiftUI
import AppKit

// MARK: - 数据模型

struct InstalledApp: Identifiable, Hashable {
    let id: String                  // = path
    let name: String                // 去掉 .app 的显示名
    let path: String
    let bundleID: String
    let version: String
    let size: Int64
    let lastModified: Date
    /// 所在目录不可写（多数是 /Applications 下的装机应用），删除时要过一次系统授权
    let needsAuth: Bool
}

struct AppObject: Identifiable, Hashable {
    var id: String { path }
    let path: String
    let size: Int64
}

/// 已卸载应用（孤儿）的残留聚合：一个 bundle id 对应若干 ~/Library 残留项。
struct OrphanApp: Identifiable, Hashable {
    let id: String            // bundle id；通用发现时为 generic:<位置>/<目录名>
    let name: String
    let subtitle: String      // 中文说明，帮用户辨认这是什么
    let items: [AppObject]
    var size: Int64 { items.reduce(0) { $0 + $1.size } }
}

// MARK: - 引擎

final class UninstallEngine: ObservableObject {
    @Published var apps: [InstalledApp] = []
    @Published var loading = false
    @Published var selectedPaths: Set<String> = []
    @Published var kept: Set<String> = []
    @Published var leftoversForApp: [AppObject] = []
    @Published var leftoverAppName: String? = nil
    @Published var scanningLeftovers = false
    @Published var lastMessage: String? = nil
    @Published var lastMessageIsWarning = false

    private let lock = NSLock()

    /// 残留的候选目录：全部在用户域内，删除只需进废纸篓，不动系统目录
    static let leftoverDirs: [String] = [
        "Library/Application Support",
        "Library/Caches",
        "Library/Containers",
        "Library/Group Containers",
        "Library/Application Scripts",
        "Library/HTTPStorages",
        "Library/WebKit",
        "Library/Logs",
        "Library/Saved Application State",
        "Library/Preferences",
        "Library/Cookies",
        "Library/LaunchAgents",
    ]

    var selectedApps: [InstalledApp] { apps.filter { selectedPaths.contains($0.id) } }
    var totalSelected: Int64 { selectedApps.reduce(0) { $0 + $1.size } }
    var installedTotal: Int64 { apps.reduce(0) { $0 + $1.size } }

    // MARK: 选择

    func toggle(_ id: String) {
        if selectedPaths.contains(id) {
            selectedPaths.remove(id)
        } else {
            selectedPaths.insert(id)
            kept.remove(id)
        }
    }

    func selectAll(_ list: [InstalledApp]) {
        selectedPaths.formUnion(list.filter { !kept.contains($0.id) }.map(\.id))
    }

    func clearSelection() { selectedPaths.removeAll() }

    /// 左滑保留：取消选中并标记「已保留」，不会被批量卸载带走。
    func keep(_ app: InstalledApp) {
        selectedPaths.remove(app.id)
        kept.insert(app.id)
        lastMessage = "已保留「\(app.name)」，不会参与卸载。"
        lastMessageIsWarning = false
    }

    // MARK: 扫描

    func load() {
        guard !loading else { return }
        loading = true
        let ownPath = Bundle.main.bundlePath
        let ownID = Bundle.main.bundleIdentifier ?? "com.sweep.macos"

        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            var bundles: [String] = []
            for root in ["/Applications", NSHomeDirectory() + "/Applications"] {
                guard let kids = try? fm.contentsOfDirectory(atPath: root) else { continue }
                for kid in kids.sorted() {
                    let full = root + "/" + kid
                    if kid.hasSuffix(".app") { bundles.append(full); continue }
                    // Utilities、厂商目录里再翻一层；父目录必须是真实目录，不能跟随 symlink。
                    var st = stat()
                    guard lstat(full, &st) == 0, st.st_mode & S_IFMT == S_IFDIR,
                          let sub = try? fm.contentsOfDirectory(atPath: full) else { continue }
                    for s in sub.sorted() where s.hasSuffix(".app") { bundles.append(full + "/" + s) }
                }
            }

            var list: [InstalledApp] = []
            DispatchQueue.concurrentPerform(iterations: bundles.count) { i in
                let full = bundles[i]
                if let app = Self.inspect(path: full) {
                    self.lock.lock()
                    list.append(app)
                    self.lock.unlock()
                }
            }
            // 自己不能被列进卸载清单：删掉自己的进程正跑在它上面
            let cleaned = list.filter { $0.path != ownPath && $0.bundleID != ownID }

            DispatchQueue.main.async {
                self.apps = cleaned.sorted { $0.size > $1.size }
                self.selectedPaths = self.selectedPaths.filter { id in cleaned.contains { $0.id == id } }
                self.loading = false
            }
        }
    }

    static func isApplicationPathAllowed(_ path: String) -> Bool {
        let lexical = (path as NSString).standardizingPath
        let canonical = PathSafety.canonicalPathPreservingFinalSymlink(lexical)
        let roots = ["/Applications", NSHomeDirectory() + "/Applications"]
        return roots.contains { root in
            PathSafety.isStrictDescendant(lexical, of: root)
                && PathSafety.isStrictDescendant(canonical, of: root)
        }
    }

    /// 读取单个 .app 的元信息。为了验证脚本能复用，这里不做 private。
    /// 最终 symlink 只作为“已安装签名”读取，不会被卸载列表选中；它的目标也必须留在应用目录内。
    static func inspect(path full: String, allowFinalSymlink: Bool = false) -> InstalledApp? {
        let fm = FileManager.default
        guard isApplicationPathAllowed(full) else { return nil }
        var st = stat()
        guard lstat(full, &st) == 0 else { return nil }
        let kind = st.st_mode & S_IFMT
        if kind == S_IFLNK {
            guard allowFinalSymlink else { return nil }
            let resolved = URL(fileURLWithPath: full).resolvingSymlinksInPath().path
            guard isApplicationPathAllowed(resolved) else { return nil }
            var target = stat()
            guard stat(resolved, &target) == 0, target.st_mode & S_IFMT == S_IFDIR else { return nil }
        } else if kind != S_IFDIR {
            return nil
        }

        var bundleID = ""
        var version = ""
        if let data = fm.contents(atPath: full + "/Contents/Info.plist"),
           let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            bundleID = (dict["CFBundleIdentifier"] as? String) ?? ""
            version = (dict["CFBundleShortVersionString"] as? String)
                ?? (dict["CFBundleVersion"] as? String) ?? ""
        }
        let attrs = try? fm.attributesOfItem(atPath: full)
        let modified = (attrs?[.modificationDate] as? Date) ?? .distantPast
        let parent = (full as NSString).deletingLastPathComponent
        let writable = fm.isWritableFile(atPath: parent)

        return InstalledApp(
            id: full,
            name: ((full as NSString).lastPathComponent as NSString).deletingPathExtension,
            path: full,
            bundleID: bundleID,
            version: version,
            size: Sizer.footprint(full),
            lastModified: modified,
            needsAuth: !writable
        )
    }

    // MARK: 残留

    func loadLeftovers(for app: InstalledApp) {
        leftoverAppName = app.name
        leftoversForApp = []
        scanningLeftovers = true
        DispatchQueue.global(qos: .userInitiated).async {
            let list = Self.findLeftovers(app: app)
            DispatchQueue.main.async {
                self.leftoversForApp = list
                self.scanningLeftovers = false
            }
        }
    }

    /// 残留匹配：Bundle ID 精确或按 `.` 分段；应用名只接受完全同名或以分隔符续写的目录，
    /// 避免 "Code" 命中 "Code Cache" 这类无辜目录
    static func matches(_ kid: String, bundleID: String, baseName: String) -> Bool {
        let k = kid.lowercased()
        let b = bundleID.lowercased()
        if b.count >= 4 {
            if k == b || k.hasPrefix(b + ".") || k.hasPrefix(b + "-") { return true }
        }
        let n = baseName.lowercased()
        guard n.count >= 3 else { return false }
        if k == n { return true }
        for sep in [".", " ", "-", "_"] where k.hasPrefix(n + sep) { return true }
        return false
    }

    static func findLeftovers(app: InstalledApp) -> [AppObject] {
        let baseName = (app.name as NSString).deletingPathExtension
        var found: [AppObject] = []
        var seen = Set<String>()
        for rel in leftoverDirs {
            let dir = NSHomeDirectory() + "/" + rel
            guard let kids = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
            for kid in kids where matches(kid, bundleID: app.bundleID, baseName: baseName) {
                let full = dir + "/" + kid
                guard seen.insert(full).inserted else { continue }
                // 0 字节的空目录/空 plist 也算残留：留着比清掉更碍事
                found.append(AppObject(path: full, size: Sizer.footprint(full)))
            }
        }
        return found.sorted { $0.size > $1.size }
    }

    // MARK: 卸载

    /// 卸载结果的账本
    struct Summary {
        var trashed = 0
        var adminRemoved = 0
        var failed: [String] = []
        var appBytes: Int64 = 0
        var leftoverCount = 0
        var leftoverBytes: Int64 = 0
        var leftoverFailed = 0

        var total: Int64 { appBytes + leftoverBytes }
        var isWarning: Bool { adminRemoved > 0 || !failed.isEmpty || leftoverFailed > 0 }

        var message: String {
            var parts: [String] = []
            if trashed > 0 { parts.append("\(trashed) 个应用已进废纸篓，可恢复") }
            if adminRemoved > 0 { parts.append("\(adminRemoved) 个需要管理员授权，已永久删除") }
            if !failed.isEmpty {
                parts.append("\(failed.count) 个没能删掉：\(failed.prefix(2).joined(separator: "、"))")
            }
            if leftoverCount > 0 { parts.append("带走残留 \(leftoverCount) 项 · \(leftoverBytes.bytesText)") }
            if leftoverFailed > 0 { parts.append("另有 \(leftoverFailed) 项残留未能移动，已保留原位") }
            return parts.isEmpty ? "没有需要处理的应用。" : parts.joined(separator: "；") + "。"
        }
    }

    /// 真正的删除动作，同步执行；调用方负责放到后台队列。
    /// 应用本体优先进废纸篓；只有应用本体移除成功后才处理残留。
    /// 依赖参数用于无副作用回归测试，生产调用使用默认实现。
    static func perform(
        _ targets: [InstalledApp],
        terminate: (InstalledApp) -> Void = { app in
            guard !app.bundleID.isEmpty else { return }
            NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
                .first?.terminate()
        },
        trashApp: (InstalledApp) -> Bool = { app in
            guard isApplicationPathAllowed(app.path) else { return false }
            return Remover.remove([app.path], mode: .trash,
                                  extraAllow: ["/Applications", NSHomeDirectory() + "/Applications"]).removed == 1
        },
        adminRemove: (String) throws -> Void = Remover.adminRemove,
        leftoversFinder: (InstalledApp) -> [AppObject] = findLeftovers,
        trashLeftover: (String) -> Bool = { path in
            Remover.remove([path], mode: .trash).removed == 1
        },
        recordHistory: Bool = true
    ) -> Summary {
        var s = Summary()

        for app in targets {
            terminate(app)

            var appRemoved = false
            if trashApp(app) {
                s.trashed += 1
                s.appBytes += app.size
                appRemoved = true
                OperationsLog.write("TRASH(app) \(app.path)")
            } else if isApplicationPathAllowed(app.path) {
                // 废纸篓失败就尝试管理员删除。不能只看 needsAuth 预检：
                // /Applications 父目录对用户可写会使 needsAuth=false，但
                // root:wheel 的应用本体依然无法 trash（Office、百度网盘等）。
                do {
                    try adminRemove(app.path)
                    s.adminRemoved += 1
                    s.appBytes += app.size
                    appRemoved = true
                } catch {
                    s.failed.append(app.name)
                    OperationsLog.write("FAIL(uninstall) \(app.path): \(error.localizedDescription)")
                }
            } else {
                s.failed.append(app.name)
                OperationsLog.write("FAIL(uninstall) \(app.path): 位置不在应用目录内，已拒绝")
            }

            guard appRemoved else { continue }
            for leftover in leftoversFinder(app) {
                if trashLeftover(leftover.path) {
                    s.leftoverCount += 1
                    s.leftoverBytes += leftover.size
                } else {
                    s.leftoverFailed += 1
                }
            }
        }

        if recordHistory {
            let successfulApps = s.trashed + s.adminRemoved
            OperationHistory.record(kind: .uninstall,
                                    summary: "成功移除 \(successfulApps)/\(targets.count) 个应用：\(targets.map(\.name).prefix(4).joined(separator: "、"))",
                                    bytes: s.total,
                                    count: successfulApps)
        }
        return s
    }

    func uninstallSelected() {
        OperationsLog.write("UI 卸载确认已触发，目标数=\(selectedApps.count)")
        guard !loading else {
            OperationsLog.write("UI 卸载被跳过：正在扫描")
            return
        }
        loading = true
        lastMessage = nil
        let targets = selectedApps

        DispatchQueue.global(qos: .userInitiated).async {
            let summary = Self.perform(targets)

            DispatchQueue.main.async {
                self.loading = false
                self.selectedPaths.removeAll()
                self.leftoversForApp = []
                self.leftoverAppName = nil
                self.lastMessage = summary.message
                self.lastMessageIsWarning = summary.isWarning
                self.load()
            }
        }
    }

    /// 右滑删除后的单项卸载：与批量卸载走同一条 perform 链路（本体进废纸篓 + 残留清理）。
    func uninstallOne(_ app: InstalledApp) {
        guard !loading else { return }
        loading = true
        lastMessage = nil
        OperationsLog.write("UI 滑动卸载确认：\(app.name)")
        DispatchQueue.global(qos: .userInitiated).async {
            let summary = Self.perform([app])
            DispatchQueue.main.async {
                self.loading = false
                self.selectedPaths.remove(app.id)
                self.kept.remove(app.id)
                self.leftoversForApp = []
                self.leftoverAppName = nil
                self.lastMessage = summary.message
                self.lastMessageIsWarning = summary.isWarning
                self.load()
            }
        }
    }

    // MARK: 已卸载应用残留（孤儿）

    @Published var orphanBundles: [OrphanApp] = []
    @Published var selectedOrphans: Set<String> = []
    @Published var scanningOrphans = false
    /// 最近一次孤儿扫描完成时间，用于空态时向用户证明"扫过了、确实没有"
    @Published var orphansScannedAt: Date? = nil
    @Published var includeGenericOrphans = false

    private struct AppSignature { let bundleID: String; let name: String }

    /// 已知「已卸载但可能仍有残留」的应用（清单模式，立即可用、安全可控）。
    /// zh 是给用户看的中文说明；extraPaths 是 app 家目录下的扩展残留位置：
    /// CLI agent 常把数据放在 ~/.<name>、~/.cache/<name>、~/.local/bin/<name> 等点目录里，
    /// 这些不在 leftoverDirs（~/Library）覆盖范围内，单独枚举。
    private static let knownOrphanApps: [(bundleID: String, names: [String], zh: String, extraPaths: [String])] = [
        (bundleID: "ai.openclaw.mac", names: ["OpenClaw", "openclaw"],
         zh: "OpenClaw · AI 编程 agent，残留含网关日志、缓存与配置",
         extraPaths: [
            ".openclaw", ".clawdbot",
            ".cache/openclaw", ".config/openclaw", ".local/share/openclaw", ".local/state/openclaw",
            ".local/bin/openclaw", ".local/bin/openclaw-gateway",
        ]),
        (bundleID: "com.nousresearch.hermes", names: ["Hermes", "hermes-desktop"],
         zh: "Hermes · AI 桌面助手，残留含会话数据、缓存与命令行启动 shim",
         extraPaths: [
            ".hermes",
            ".cache/hermes", ".config/hermes", ".local/share/hermes", ".local/state/hermes",
            ".local/bin/hermes",
        ]),
    ]

    /// 已收录应用的中文名单（供「残留清理」空态展示，让用户知道覆盖了哪些）
    static var knownOrphanDescriptions: [String] {
        knownOrphanApps.map { "\($0.names.first ?? $0.bundleID) —— \($0.zh)" }
    }

    /// 检查一个家目录相对路径是否作为残留存在（含悬空符号链接）。
    /// FileManager.fileExists 对悬空 symlink 返回 false，所以用 attributesOfItem（lstat 语义）。
    private static func extraResidue(atRelative rel: String) -> AppObject? {
        let full = NSHomeDirectory() + "/" + rel
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: full) else { return nil }
        guard let type = attrs[.type] as? FileAttributeType else { return nil }
        let size: Int64
        switch type {
        case .typeDirectory:
            size = Sizer.footprint(full)
        default:
            // 普通文件与符号链接（含悬空）都按自身字节计
            size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        }
        guard size > 0 else { return nil }
        return AppObject(path: full, size: size)
    }

    /// 该 bundle id / 名称对应的 app 是否仍存在于本机（已安装或正在运行）。
    private static func appStillPresent(bundleID: String, names: [String]) -> Bool {
        if !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty { return true }
        let roots = ["/Applications", NSHomeDirectory() + "/Applications"]
        let fm = FileManager.default
        for root in roots {
            guard let kids = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for kid in kids {
                let full = root + "/" + kid
                if kid.hasSuffix(".app") {
                    if let app = inspect(path: full, allowFinalSymlink: true), app.bundleID == bundleID { return true }
                    if names.contains(where: { kid.lowercased().contains($0.lowercased()) }) { return true }
                } else {
                    var isDir: ObjCBool = false
                    guard fm.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue,
                          let sub = try? fm.contentsOfDirectory(atPath: full) else { continue }
                    for s in sub where s.hasSuffix(".app") {
                        if let app = inspect(path: full + "/" + s, allowFinalSymlink: true), app.bundleID == bundleID { return true }
                    }
                }
            }
        }
        return false
    }

    /// 用只有 bundleID / 名称的占位 app 复用 findLeftovers，匹配该 app 的 ~/Library 残留。
    private static func orphanLeftovers(for bundleID: String, names: [String]) -> [AppObject] {
        let placeholder = InstalledApp(id: "orphan:" + bundleID, name: names.first ?? bundleID,
                                       path: "", bundleID: bundleID, version: "", size: 0,
                                       lastModified: .distantPast, needsAuth: false)
        return findLeftovers(app: placeholder)
    }

    /// 清单模式的孤儿残留：仅当 app 已确认不在本机时才呈现。
    /// 命中范围 = ~/Library 各标准位置 + 该 app 的家目录扩展路径（点目录 / 死链 shim）。
    fileprivate static func knownOrphans() -> [OrphanApp] {
        knownOrphanApps.compactMap { entry in
            guard !appStillPresent(bundleID: entry.bundleID, names: entry.names) else { return nil }
            var items = orphanLeftovers(for: entry.bundleID, names: entry.names)
            items.append(contentsOf: entry.extraPaths.compactMap { extraResidue(atRelative: $0) })
            guard !items.isEmpty else { return nil }
            return OrphanApp(id: entry.bundleID, name: entry.names.first ?? entry.bundleID,
                             subtitle: entry.zh, items: items)
        }
    }

    /// 通用自动发现：扫描 ~/Library 各标准位置，反向匹配「已安装 app 签名」找出孤儿目录。
    /// 实验性，由 UI 开关开启；即便有误判，删除也走废纸篓可恢复。
    fileprivate static func discoverGenericOrphans(excluding knownIDs: Set<String>) -> [OrphanApp] {
        let installed = installedSignatures()
        let fm = FileManager.default
        let protected = Set([
            "Sweep", "com.sweep.macos",
            "CloudDocs", "com.apple.CloudDocs",
            "CallHistory", "Knowledge", "PersonalInformation", "IdentityServices",
        ])
        var collected: [OrphanApp] = []
        for rel in leftoverDirs {
            let dir = NSHomeDirectory() + "/" + rel
            guard let kids = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for kid in kids {
                guard !protected.contains(kid) else { continue }
                let full = dir + "/" + kid
                let matched = installed.contains { matches(kid, bundleID: $0.bundleID, baseName: $0.name) }
                guard !matched else { continue }
                let size = Sizer.footprint(full)
                guard size > 0 else { continue }
                collected.append(OrphanApp(id: "generic:" + rel + "/" + kid,
                                           name: kid,
                                           subtitle: "通用发现 · 位于 ~/Library/" + rel + "，未匹配到任何已安装应用",
                                           items: [AppObject(path: full, size: size)]))
            }
        }
        return collected.filter { !knownIDs.contains($0.id) }
    }

    /// 已安装 app 的签名集合，供通用发现反向匹配。
    private static func installedSignatures() -> [AppSignature] {
        var sigs: [AppSignature] = []
        for root in ["/Applications", NSHomeDirectory() + "/Applications"] {
            guard let kids = try? FileManager.default.contentsOfDirectory(atPath: root) else { continue }
            for kid in kids {
                let full = root + "/" + kid
                if kid.hasSuffix(".app") {
                    if let app = inspect(path: full, allowFinalSymlink: true), !app.bundleID.isEmpty {
                        sigs.append(AppSignature(bundleID: app.bundleID, name: app.name))
                    }
                } else {
                    var isDir: ObjCBool = false
                    guard FileManager.default.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue,
                          let sub = try? FileManager.default.contentsOfDirectory(atPath: full) else { continue }
                    for s in sub where s.hasSuffix(".app") {
                        if let app = inspect(path: full + "/" + s, allowFinalSymlink: true), !app.bundleID.isEmpty {
                            sigs.append(AppSignature(bundleID: app.bundleID, name: app.name))
                        }
                    }
                }
            }
        }
        return sigs
    }

    /// 加载已卸载应用的残留（孤儿）。includeGenericOrphans 开启通用自动发现。
    func loadOrphans() {
        guard !scanningOrphans else { return }
        scanningOrphans = true
        let includeGeneric = includeGenericOrphans
        let known = Self.knownOrphans()
        let knownIDs = Set(known.map(\.id))
        DispatchQueue.global(qos: .userInitiated).async {
            let generic = includeGeneric ? Self.discoverGenericOrphans(excluding: knownIDs) : []
            let all = known + generic
            DispatchQueue.main.async {
                self.orphanBundles = all
                self.scanningOrphans = false
                self.orphansScannedAt = Date()
            }
        }
    }

    func toggleOrphan(_ id: String) {
        if selectedOrphans.contains(id) { selectedOrphans.remove(id) }
        else { selectedOrphans.insert(id) }
    }

    /// 清理选中的孤儿残留（全部进废纸篓，可恢复）。
    func removeSelectedOrphans() {
        var paths: [String] = []
        for id in selectedOrphans {
            if let orphan = orphanBundles.first(where: { $0.id == id }) {
                paths.append(contentsOf: orphan.items.map(\.path))
            }
        }
        guard !paths.isEmpty else { return }
        let bytes = orphanBundles.filter { selectedOrphans.contains($0.id) }
            .reduce(0) { $0 + $1.size }
        let res = Remover.remove(paths, mode: .trash)
        OperationHistory.record(kind: .uninstall,
                                summary: "清理已卸载应用残留 \(res.removed) 项",
                                bytes: bytes, count: res.removed)
        selectedOrphans.removeAll()
        loadOrphans()
    }
}

// MARK: - 只读诊断
//
// SWEEP_UNINSTALL_PROBE=<.app 路径>：打印这台应用会被判定为残留的目录，不做任何删除。
// SWEEP_UNINSTALL_PROBE_APPLY=1：额外真的走一遍卸载（仅限 ~/Applications 下的应用），
// 用来在拿不到辅助功能权限的环境里核对匹配规则与删除链路。
// SWEEP_ORPHAN_PROBE=1：打印「已卸载应用残留」的清单模式命中，不做任何删除。
// SWEEP_ORPHAN_PROBE_GENERIC=1（配合上面）：额外打印通用自动发现命中。

enum UninstallDiagnostics {
    static func run(appPath: String, apply: Bool) {
        guard let app = UninstallEngine.inspect(path: appPath) else {
            print("PROBE: 不是 .app 包 — \(appPath)")
            return
        }
        print("PROBE app=\(app.name) bundle=\(app.bundleID) version=\(app.version) "
              + "size=\(app.size) needsAuth=\(app.needsAuth)")

        let leftovers = UninstallEngine.findLeftovers(app: app)
        print("PROBE leftovers=\(leftovers.count) bytes=\(leftovers.reduce(0) { $0 + $1.size })")
        for item in leftovers {
            print("PROBE   \(item.size)\t\(item.path)")
        }

        guard apply else { return }
        let userApps = NSHomeDirectory() + "/Applications/"
        guard app.path.hasPrefix(userApps) else {
            print("PROBE: 只对 \(userApps) 下的应用执行，已跳过")
            return
        }
        let summary = UninstallEngine.perform([app])
        print("PROBE applied trashed=\(summary.trashed) admin=\(summary.adminRemoved) "
              + "failed=\(summary.failed.count) leftovers=\(summary.leftoverCount) "
              + "bytes=\(summary.total)")
        print("PROBE message=\(summary.message)")
    }

    /// SWEEP_ORPHAN_PROBE=1：打印已知清单与（开启 SWEEP_ORPHAN_PROBE_GENERIC=1 时）通用发现的孤儿残留，
    /// 不做任何删除。用于在不开 GUI 的情况下核对匹配规则与体积。
    static func runOrphans(generic: Bool) {
        let known = UninstallEngine.knownOrphans()
        print("ORPHAN_PROBE known=\(known.count)")
        for o in known {
            print("  \(o.name) [\(o.id)] bytes=\(o.size)")
            for it in o.items { print("    \(it.size)\t\(it.path)") }
        }
        guard generic else { return }
        let knownIDs = Set(known.map(\.id))
        let gen = UninstallEngine.discoverGenericOrphans(excluding: knownIDs)
        print("ORPHAN_PROBE generic=\(gen.count)")
        for o in gen {
            print("  \(o.name) [\(o.id)] bytes=\(o.size)")
            for it in o.items { print("    \(it.size)\t\(it.path)") }
        }
    }
}

// MARK: - 视图

struct UninstallView: View {
    @ObservedObject var engine: UninstallEngine
    @ObservedObject private var mole = MoleDiagnostics.shared
    @StateObject private var updater = AppUpdateChecker()
    @State private var search = ""
    @State private var confirmUninstall = false
    @State private var pendingSwipeApp: InstalledApp? = nil
    @State private var showUpdater = false

    private var filtered: [InstalledApp] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return engine.apps }
        return engine.apps.filter {
            $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s200) {
                PageHeader("卸载", subtitle: "先移除应用本体；成功后再把发现的残留移入废纸篓") {
                    SweepButton(.quiet, title: "检查更新", systemImage: "sparkle.magnifyingglass") {
                        showUpdater = true
                    }
                    .disabled(engine.loading || updater.checking)
                    SweepButton(.secondary, title: "刷新应用", systemImage: "arrow.clockwise") {
                        engine.load()
                    }
                    .disabled(engine.loading)
                }

                controls
                if let message = engine.lastMessage { resultPanel(message) }
                listPanel
                MoleCrossCheckPanel(diag: mole, installed: engine.apps)
                if showUpdater { updaterPanel }
                if engine.leftoverAppName != nil { leftoverPanel }
            }
            .padding(Space.s300)
        }
        .onAppear {
            if engine.apps.isEmpty && !engine.loading { engine.load() }
        }
        .task { await mole.loadApps() }
        .alert("确认卸载？", isPresented: $confirmUninstall) {
            Button("卸载所选", role: .destructive) { engine.uninstallSelected() }
            Button("取消", role: .cancel) {}
        } message: {
            Text(confirmText)
        }
        .alert("卸载「\(pendingSwipeApp?.name ?? "")」？", isPresented: Binding(
            get: { pendingSwipeApp != nil },
            set: { if !$0 { pendingSwipeApp = nil } }
        )) {
            Button("卸载", role: .destructive) {
                if let app = pendingSwipeApp { engine.uninstallOne(app) }
                pendingSwipeApp = nil
            }
            Button("取消", role: .cancel) { pendingSwipeApp = nil }
        } message: {
            Text("应用本体会优先进废纸篓；若无法移入（如 root 权限应用），系统会请求管理员授权并永久删除本体。本体移除成功后，再把它发现的残留移入废纸篓。")
        }
    }

    private var confirmText: String {
        let names = engine.selectedApps.prefix(3).map(\.name).joined(separator: "、")
        let more = engine.selectedPaths.count > 3 ? "等 \(engine.selectedPaths.count) 个应用" : ""
        let auth = engine.selectedApps.contains { $0.needsAuth }
            ? "其中有应用位于受保护目录，会直接请求管理员授权。"
            : ""
        return "\(names)\(more)，合计 \(engine.totalSelected.bytesText)。应用本体会优先移入废纸篓；若无法移入（例如 root 权限应用），系统会请求管理员授权并永久删除应用本体（不可恢复，且不再尝试移入废纸篓）。只有本体移除成功后才处理残留，残留仍移入废纸篓。\(auth)"
    }

    // MARK: 顶部统计与操作

    private var controls: some View {
        Panel(lift: true) {
            HStack(alignment: .center, spacing: Space.s300) {
                selectionGauge

                Rectangle().fill(Theme.border).frame(width: 1, height: 30)

                metric(title: "已装应用", value: "\(engine.apps.count) 个")
                metric(title: "合计占用", value: engine.installedTotal.sizeText)

                Spacer(minLength: Space.s200)

                SweepButton(.quiet, title: "全选", systemImage: "checkmark.circle") {
                    engine.selectAll(filtered)
                }
                .disabled(filtered.isEmpty || engine.loading)
                SweepButton(.quiet, title: "清空", systemImage: "xmark.circle") {
                    engine.clearSelection()
                }
                .disabled(engine.selectedPaths.isEmpty)
                SweepButton(.danger, title: "卸载所选", systemImage: "trash") {
                    OperationsLog.write("UI 点击卸载所选：选中=\(engine.selectedPaths.count) loading=\(engine.loading)")
                    confirmUninstall = true
                }
                .pulseGlow(engine.loading, color: Theme.accentDanger)
                .disabled(engine.selectedPaths.isEmpty || engine.loading)
            }
        }
    }

    private func metric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s25) {
            Text(title)
                .font(Typo.f(Typo.xs))
                .foregroundStyle(Theme.textSecondary)
            TickerText(text: value, font: Typo.f(Typo.sm, .semibold), color: Theme.textPrimary)
        }
        .fixedSize()
    }

    /// 已选占比：一圈渐变环 + 数字，比单行文字更能看出“要清掉多少”
    private var selectionGauge: some View {
        let ratio = engine.installedTotal > 0
            ? Double(engine.totalSelected) / Double(engine.installedTotal) : 0
        return HStack(spacing: Space.s100) {
            ZStack {
                GaugeRing(value: ratio, color: Theme.accent, lineWidth: 4.5)
                    .frame(width: 38, height: 38)
                Text("\(Int((ratio * 100).rounded()))%")
                    .font(Typo.f(Typo.xs, .semibold).monospacedDigit())
                    .foregroundStyle(ratio > 0 ? Theme.textPrimary : Theme.textMuted)
            }
            VStack(alignment: .leading, spacing: Space.s25) {
                Text("已选")
                    .font(Typo.f(Typo.xs))
                    .foregroundStyle(Theme.textSecondary)
                TickerText(text: "\(engine.selectedPaths.count) 个 · \(engine.totalSelected.sizeText)",
                           font: Typo.f(Typo.sm, .semibold),
                           color: Theme.textPrimary)
            }
        }
        .fixedSize()
    }

    private func resultPanel(_ message: String) -> some View {
        Panel {
            HStack(alignment: .top, spacing: Space.s100) {
                Image(systemName: engine.lastMessageIsWarning ? "exclamationmark.triangle" : "checkmark.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(engine.lastMessageIsWarning ? Theme.accentWarn : Theme.success)
                Text(message)
                    .font(Typo.f(Typo.xs))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: 更新检查（只读、主动触发）

    private var updaterPanel: some View {
        Panel {
            VStack(alignment: .leading, spacing: Space.s100) {
                HStack {
                    Label("App 更新检查", systemImage: "sparkle.magnifyingglass")
                        .font(Typo.f(Typo.sm, .semibold))
                    Spacer()
                    if updater.checking {
                        ProgressView().controlSize(.small)
                    } else {
                        SweepButton(.primary, title: "开始检查", systemImage: "arrow.clockwise") {
                            Task { await updater.check(apps: engine.apps) }
                        }
                        .disabled(engine.apps.isEmpty)
                    }
                    SweepButton(.quiet, title: "收起", systemImage: "xmark") { showUpdater = false }
                }
                Text("读取各应用内的 Sparkle 更新源并比对版本；只检查、不安装、不联网上传任何本地数据。")
                    .font(Typo.f(Typo.xs)).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let summary = updater.summary {
                    Text(summary).font(Typo.f(Typo.xs)).foregroundStyle(Theme.textPrimary)
                }
                if !updater.results.isEmpty {
                    Divider()
                    ForEach(updater.results) { item in
                        HStack(alignment: .firstTextBaseline, spacing: Space.s75) {
                            Image(systemName: item.status == .updateAvailable
                                  ? "arrow.up.circle.fill"
                                  : (item.status == .failed ? "questionmark.circle" : "checkmark.circle"))
                                .foregroundStyle(item.status == .updateAvailable
                                                 ? Theme.accentWarn
                                                 : (item.status == .failed ? Theme.textMuted : Theme.success))
                            VStack(alignment: .leading, spacing: Space.s25) {
                                Text(item.name).font(Typo.f(Typo.xs, .semibold))
                                if let message = item.message {
                                    Text(message).font(Typo.f(Typo.xs)).foregroundStyle(Theme.textSecondary)
                                }
                            }
                            Spacer(minLength: 0)
                            Text(item.installedVersion.isEmpty ? "—" : item.installedVersion)
                                .font(Typo.f(Typo.xs)).foregroundStyle(Theme.textMuted)
                        }
                    }
                }
            }
        }
    }

    // MARK: 列表

    private var listPanel: some View {
        Panel(padding: Space.s75) {
            HStack(spacing: Space.s75) {
                HStack(spacing: Space.s50) {
                    Image(systemName: "magnifyingglass")
                        .font(Typo.f(Typo.xs))
                        .foregroundStyle(Theme.textMuted)
                    TextField("按应用名或 Bundle ID 搜索", text: $search)
                        .textFieldStyle(.plain)
                        .font(Typo.f(Typo.xs))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 240)
                }
                .padding(.horizontal, Space.s75)
                .padding(.vertical, Space.s50)
                .background(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).fill(Theme.surfaceRaised))

                Spacer()

                if engine.loading {
                    HStack(spacing: Space.s50) {
                        ProgressView().controlSize(.small)
                        Text("正在读取应用与体积…")
                            .font(Typo.f(Typo.xs))
                            .foregroundStyle(Theme.textSecondary)
                    }
                } else {
                    Text("\(filtered.count) 个应用")
                        .font(Typo.f(Typo.xs))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(.horizontal, Space.s100)
            .padding(.vertical, Space.s75)

            if engine.loading && engine.apps.isEmpty {
                VStack(alignment: .leading, spacing: Space.s100) {
                    ForEach(0..<6, id: \.self) { _ in
                        HStack(spacing: Space.s100) {
                            Skeleton(height: 24, width: 24)
                            VStack(alignment: .leading, spacing: Space.s50) {
                                Skeleton(height: 12, width: 160)
                                Skeleton(height: 10, width: 260)
                            }
                            Spacer()
                            Skeleton(height: 12, width: 64)
                        }
                    }
                }
                .padding(Space.s200)
            } else if filtered.isEmpty {
                EmptyState(icon: "xmark.bin",
                           title: engine.apps.isEmpty ? "没有找到可卸载的应用" : "没有匹配的应用",
                           message: engine.apps.isEmpty
                               ? "扫描范围是 /Applications 与 ~/Applications。"
                               : "换个关键词再试一次。")
                    .frame(height: 220)
            } else {
                VStack(spacing: 0) {
                    SwipeHintBar()
                        .padding(.bottom, Space.s75)
                    ForEach(Array(filtered.enumerated()), id: \.element.id) { index, app in
                        SwipeDecisionRow(
                            onDelete: { pendingSwipeApp = app },
                            onKeep: { engine.keep(app) },
                            onTap: { engine.toggle(app.id) }
                        ) {
                            row(app)
                        }
                        .staggerIn(index)
                        if index < filtered.count - 1 {
                            Rectangle().fill(Theme.border).frame(height: 1).padding(.leading, 40)
                        }
                    }
                }
            }
        }
    }

    private func row(_ app: InstalledApp) -> some View {
        let selected = engine.selectedPaths.contains(app.id)
        return HStack(spacing: Space.s100) {
            Button { engine.toggle(app.id) } label: {
                Image(systemName: selected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13))
                    .foregroundStyle(selected ? Theme.accent : Theme.textMuted)
            }
            .buttonStyle(.plain)

            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable()
                .frame(width: 26, height: 26)
                .scaleEffect(selected ? 1.06 : 1)
                .animation(Motion.quick, value: selected)

            VStack(alignment: .leading, spacing: Space.s25) {
                HStack(spacing: Space.s75) {
                    Text(app.name)
                        .font(Typo.f(Typo.sm, .medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if !app.version.isEmpty {
                        Text(app.version)
                            .font(Typo.f(Typo.xs))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Theme.surfaceRaised))
                    }
                    if app.needsAuth { Tag(text: "需授权") }
                    if engine.kept.contains(app.id) {
                        Tag(text: "已保留", tone: .accent, icon: "hand.raised")
                    }
                }
                Text(shortPath(app.path))
                    .font(Typo.mono(Typo.xs))
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: Space.s100)

            Text(app.lastModified == .distantPast ? "—" : relativeDate(app.lastModified))
                .font(Typo.f(Typo.xs))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 78, alignment: .trailing)

            Text(app.size.bytesText)
                .font(Typo.mono(Typo.sm, .medium))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 84, alignment: .trailing)

            SweepButton(.quiet, title: "残留", systemImage: "doc.text.magnifyingglass") {
                engine.loadLeftovers(for: app)
            }
        }
        .padding(.horizontal, Space.s100)
        .padding(.vertical, Space.s75)
        .rowBackground(selected: selected)
    }

    private func shortPath(_ path: String) -> String {
        path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    // MARK: 残留预览

    private var leftoverPanel: some View {
        Panel {
            VStack(alignment: .leading, spacing: Space.s100) {
                HStack(spacing: Space.s75) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.accent)
                    Text("\(engine.leftoverAppName ?? "") 的残留")
                        .font(Typo.f(Typo.base, .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    if engine.scanningLeftovers {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("\(engine.leftoversForApp.count) 项 · \(engine.leftoversForApp.reduce(0) { $0 + $1.size }.sizeText)")
                            .font(Typo.f(Typo.xs))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                if !engine.scanningLeftovers && engine.leftoversForApp.isEmpty {
                    Text("没有发现残留。应用可能直接写在容器里，或者之前已经清理过。")
                        .font(Typo.f(Typo.xs))
                        .foregroundStyle(Theme.textSecondary)
                }

                ForEach(engine.leftoversForApp) { item in
                    HStack(spacing: Space.s100) {
                        Image(systemName: "doc")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.textMuted)
                        Text(shortPath(item.path))
                            .font(Typo.mono(Typo.xs))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: Space.s100)
                        Text(item.size.bytesText)
                            .font(Typo.mono(Typo.xs))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 72, alignment: .trailing)
                        SweepButton(.quiet, title: "显示") {
                            NSWorkspace.shared.selectFile(item.path, inFileViewerRootedAtPath: "")
                        }
                    }
                    .padding(.vertical, 2)
                }

                Text("只有应用本体成功移除后，这些残留才会一起进入废纸篓。")
                    .font(Typo.f(Typo.xs))
                    .foregroundStyle(Theme.textMuted)
                    .padding(.top, Space.s25)
            }
        }
    }

}
