import SwiftUI
import AppKit
import Foundation

// MARK: - 数据模型

/// 一个被识别为「项目根」的目录（含源码）。删除时整体移入废纸篓。
struct ProjectFolder: Identifiable, Hashable {
    let id: String          // = path
    let name: String
    let path: String
    let size: Int64
    let lastModified: Date
    var hasCache: Bool      // 该项目下是否检测到了可清理的构建缓存
}

// MARK: - 引擎

/// 开发项目残留：扫描用户指定的项目根目录，找出两类可清理对象：
/// 1. 构建缓存（node_modules / .build / dist / .venv …）——可重建，删了重新安装/编译会再生。
/// 2. 疑似废弃的项目目录——按最久未修改排序，逐条确认后才整体移入废纸篓（可恢复）。
///
/// 所有删除都走 `Remover.remove(mode: .trash)`，即系统废纸篓，可恢复；
/// 且 `Remover` 会拦截受保护目录（~/Desktop、~/Documents、~/Library 等），不会越界。
final class DevLeftoverEngine: ObservableObject {

    // MARK: 可识别的构建缓存目录名（高置信度、可重建，才会被纳入缓存清理）
    static let cacheDirNames: Set<String> = [
        "node_modules", ".build", "dist", ".next", ".nuxt", "out",
        ".turbo", ".venv", "venv", "__pycache__", ".gradle", "Pods",
        ".pytest_cache", ".mypy_cache", "target", ".dart_tool",
        ".svelte-kit", ".output", ".astro", "coverage", ".parcel-cache",
        ".rush",
    ]

    // 标记「这是一个项目根」的文件（字面匹配）
    private static let literalMarkers: Set<String> = [
        "package.json", "package-lock.json", "yarn.lock", "pnpm-lock.yaml",
        "Cargo.toml", "pyproject.toml", "requirements.txt", "setup.py",
        "go.mod", "go.sum", "Gemfile", "Gemfile.lock", "pom.xml",
        "build.gradle", "build.gradle.kts", "composer.json", "deno.json",
        "bun.lockb", "rust-toolchain.toml", "mix.exs", "pubspec.yaml",
        "CMakeLists.txt", "Makefile", "BUILD", "WORKSPACE", "justfile",
    ]

    /// 构建缓存目录的中文名，让用户一眼看懂这是什么、删了会怎样
    static func zhLabel(for dirName: String) -> String {
        switch dirName {
        case "node_modules": return "Node.js 依赖包（重新安装会再生）"
        case ".venv", "venv": return "Python 虚拟环境（重建即可）"
        case "target": return "Rust / Java 编译产物（重新编译会再生）"
        case ".build": return "SwiftPM / Xcode 编译产物（重新编译会再生）"
        case "dist", ".next", ".nuxt", "out", ".output", ".svelte-kit", ".astro":
            return "前端打包输出（重新构建会再生）"
        case "__pycache__": return "Python 字节码缓存（自动再生）"
        case ".gradle": return "Gradle 构建缓存"
        case "Pods": return "CocoaPods 依赖（pod install 会再生）"
        case ".pytest_cache", ".mypy_cache": return "Python 工具缓存（自动再生）"
        case ".dart_tool": return "Dart / Flutter 工具缓存"
        case ".turbo", ".parcel-cache", ".rush": return "前端工具缓存"
        case "coverage": return "测试覆盖率报告"
        case ".terraform": return "Terraform 工作目录（含状态文件，不自动清理）"
        default: return "构建缓存（可重建）"
        }
    }

    /// 建议：检测常见开发位置之外、真实含有项目的目录，供用户一键加入扫描根。
    /// 只读检测 ~ 与 ~/Documents 的下一层子目录，每个候选用轻量探针（只走目录
    /// 名找项目标记、不算体积）统计命中项目数，不自动添加。
    static func suggestedRoots(existing: [String]) -> [(path: String, projects: Int)] {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let skipNames: Set<String> = [
            "Library", "Desktop", "Pictures", "Music", "Movies", "Public",
            "Applications", "Downloads",
        ]
        // APFS 默认大小写不敏感，路径比较统一按小写处理，避免 ~/Projects 与 ~/projects 互不认账
        let knownRoots = Set(existing.map { (($0 as NSString).standardizingPath).lowercased() })
        var suggestions: [(path: String, projects: Int)] = []

        for base in [home, home + "/Documents"] {
            guard let kids = try? fm.contentsOfDirectory(atPath: base) else { continue }
            for kid in kids where !kid.hasPrefix(".") && !skipNames.contains(kid) {
                let full = base + "/" + kid
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue else { continue }
                let std = (full as NSString).standardizingPath
                guard !knownRoots.contains(std.lowercased()) else { continue }
                let hits = countProjectRoots(root: full)
                if hits > 0 { suggestions.append((std, hits)) }
            }
        }
        return suggestions.sorted { $0.projects > $1.projects }
    }

    /// 轻量探针：只遍历目录结构（≤4 层，跳过 .git 与构建缓存内部），统计项目根命中数。
    /// 不调用 Sizer，开销远小于完整扫描，专供「建议目录」检测。
    static func countProjectRoots(root: String) -> Int {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root),
              let enumerator = fm.enumerator(at: URL(fileURLWithPath: root),
                                             includingPropertiesForKeys: nil,
                                             options: [.skipsPackageDescendants]) else { return 0 }
        var hits = 0
        while let url = enumerator.nextObject() as? URL {
            let level = enumerator.level
            if level > 4 { enumerator.skipDescendants(); continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let name = url.lastPathComponent
            if name == ".git" || name == ".svn" || name == ".hg" {
                enumerator.skipDescendants(); continue
            }
            if cacheDirNames.contains(name) { enumerator.skipDescendants(); continue }
            guard let kids = try? fm.contentsOfDirectory(atPath: url.path) else { continue }
            if isProjectRoot(url, kids: kids) { hits += 1 }
        }
        return hits
    }

    // MARK: 状态

    @Published var roots: [String] {
        didSet { UserDefaults.standard.set(roots, forKey: "sweep.devRoots") }
    }
    @Published var cacheItems: [AppObject] = []
    @Published var selectedCaches: Set<String> = []
    /// 左滑保留：标记后不参与批量清理
    @Published private(set) var keptCaches: Set<String> = []
    @Published var projects: [ProjectFolder] = []
    @Published var selectedProjects: Set<String> = []
    /// 左滑保留：标记后不参与批量删除
    @Published private(set) var keptProjects: Set<String> = []
    @Published var scanning = false
    /// 仅展示「超过 N 天未修改」的项目，作为「废弃」的启发式阈值
    @Published var minAgeDays: Int = 90
    @Published var lastMessage: String? = nil
    @Published var lastMessageIsWarning = false
    /// 最近一次扫描完成时间，空结果时向用户证明"扫过了、确实没有"
    @Published var scannedAt: Date? = nil

    init() {
        if let saved = UserDefaults.standard.array(forKey: "sweep.devRoots") as? [String],
           !saved.isEmpty {
            roots = saved
        } else {
            roots = Self.defaultRoots()
        }
    }

    /// 常见开发目录，仅保留本机真实存在的作为默认扫描根
    static func defaultRoots() -> [String] {
        let candidates = [
            "~/Developer", "~/Projects", "~/code", "~/dev", "~/src",
            "~/repos", "~/git", "~/Documents/GitHub", "~/Documents/Developer",
            "~/Documents/projects",
        ]
        let fm = FileManager.default
        return candidates.compactMap { candidate in
            let expanded = (candidate as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: expanded, isDirectory: &isDir) && isDir.boolValue
                ? candidate : nil
        }
    }

    // MARK: 选择

    func toggleCache(_ id: String) {
        if selectedCaches.contains(id) { selectedCaches.remove(id) }
        else { selectedCaches.insert(id) }
    }

    func toggleProject(_ id: String) {
        if selectedProjects.contains(id) { selectedProjects.remove(id) }
        else { selectedProjects.insert(id) }
    }

    // MARK: 滑动保留

    /// 左滑保留：取消选中并标记「已保留」，不会被批量清理/删除带走。
    func keepCache(_ id: String) {
        selectedCaches.remove(id)
        keptCaches.insert(id)
        if let item = cacheItems.first(where: { $0.id == id }) {
            lastMessage = "已保留「\((item.path as NSString).lastPathComponent)」，不会参与清理。"
            lastMessageIsWarning = false
        }
    }

    func keepProject(_ id: String) {
        selectedProjects.remove(id)
        keptProjects.insert(id)
        if let item = projects.first(where: { $0.id == id }) {
            lastMessage = "已保留项目「\(item.name)」，不会参与删除。"
            lastMessageIsWarning = false
        }
    }

    // MARK: 单项删除（右滑）

    /// 右滑删除单个构建缓存：移入废纸篓（可恢复），本地即时移出列表，不触发全量重扫。
    func removeOneCache(_ id: String) {
        guard let item = cacheItems.first(where: { $0.id == id }) else { return }
        let res = Remover.remove([item.path], mode: .trash)
        if res.removed > 0 {
            cacheItems.removeAll { $0.id == id }
            selectedCaches.remove(id)
            keptCaches.remove(id)
            OperationHistory.record(kind: .uninstall,
                                    summary: "清理开发项目构建缓存 1 项",
                                    bytes: item.size, count: 1)
            lastMessage = "已把「\((item.path as NSString).lastPathComponent)」移入废纸篓，约 \(item.size.bytesText)。"
            lastMessageIsWarning = false
        } else {
            lastMessage = "「\((item.path as NSString).lastPathComponent)」未能移入废纸篓：受保护或已被占用。"
            lastMessageIsWarning = true
        }
    }

    /// 右滑删除单个废弃项目：调用方已弹窗确认；整体移入废纸篓，可恢复。
    func removeOneProject(_ id: String) {
        guard let item = projects.first(where: { $0.id == id }) else { return }
        let res = Remover.remove([item.path], mode: .trash)
        if res.removed > 0 {
            projects.removeAll { $0.id == id }
            selectedProjects.remove(id)
            keptProjects.remove(id)
            OperationHistory.record(kind: .uninstall,
                                    summary: "删除废弃开发项目 1 个",
                                    bytes: item.size, count: 1)
            lastMessage = "已删除项目「\(item.name)」，约 \(item.size.bytesText)，可在废纸篓恢复。"
            lastMessageIsWarning = false
        } else {
            lastMessage = "项目「\(item.name)」未能移入废纸篓：受保护或已被占用。"
            lastMessageIsWarning = true
        }
    }

    func addRoot(_ path: String) {
        let std = (path as NSString).standardizingPath
        if !roots.contains(std) { roots.append(std) }
    }

    func removeRoot(_ path: String) {
        roots.removeAll { ($0 as NSString).standardizingPath == (path as NSString).standardizingPath }
    }

    /// 弹出系统选文件夹面板，添加扫描根
    func presentFolderPicker() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "选择要纳入扫描的开发目录"
        if panel.runModal() == .OK, let url = panel.url {
            addRoot(url.path)
        }
    }

    // MARK: 扫描（只读，不删除任何东西）

    /// 仅展示超过阈值未修改的项目（按最久未修改在前）
    var abandonedProjects: [ProjectFolder] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -minAgeDays, to: Date()) ?? .distantPast
        return projects.filter { $0.lastModified < cutoff }
            .sorted { $0.lastModified < $1.lastModified }
    }

    func scan() {
        guard !scanning else { return }
        scanning = true
        let rootsToScan = roots.map { ($0 as NSString).expandingTildeInPath }
        DispatchQueue.global(qos: .userInitiated).async {
            let (caches, foundProjects) = Self.collect(roots: rootsToScan)
            let cacheParents = Set(caches.map { ($0.path as NSString).deletingLastPathComponent })
            var projects = foundProjects
            for i in projects.indices { projects[i].hasCache = cacheParents.contains(projects[i].path) }
            DispatchQueue.main.async {
                self.cacheItems = caches
                self.projects = projects
                self.scanning = false
                self.scannedAt = Date()
            }
        }
    }

    /// 同步遍历：返回找到的构建缓存与项目根。供 scan() 与 CLI 探针共用。
    static func collect(roots: [String]) -> (caches: [AppObject], projects: [ProjectFolder]) {
        var caches: [AppObject] = []
        var projects: [ProjectFolder] = []
        let fm = FileManager.default
        let maxLevel = 4           // 项目根最多向下 4 层
        let hardCeiling = 6        // 防止异常深目录 runaway

        for root in roots {
            guard fm.fileExists(atPath: root),
                  let enumerator = fm.enumerator(at: URL(fileURLWithPath: root),
                       includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                       options: [.skipsPackageDescendants]) else { continue }
            while let url = enumerator.nextObject() as? URL {
                let level = enumerator.level
                if level > hardCeiling { enumerator.skipDescendants(); continue }
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
                let name = url.lastPathComponent

                // 跳过版本库内部目录，避免无意义的海量遍历
                if name == ".git" || name == ".svn" || name == ".hg" {
                    enumerator.skipDescendants(); continue
                }

                // 构建缓存：记录后不再向下遍历（其体积已计入）
                if cacheDirNames.contains(name) {
                    let size = Sizer.footprint(url.path)
                    if size > 0 { caches.append(AppObject(path: url.path, size: size)) }
                    enumerator.skipDescendants()
                    continue
                }

                // 项目根：检查该目录是否包含项目标记文件
                if level <= maxLevel {
                    guard let kids = try? fm.contentsOfDirectory(atPath: url.path) else { continue }
                    if isProjectRoot(url, kids: kids) {
                        let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                            .contentModificationDate ?? .distantPast
                        projects.append(ProjectFolder(id: url.path, name: name, path: url.path,
                                                      size: Sizer.footprint(url.path),
                                                      lastModified: mod, hasCache: false))
                    }
                }
            }
        }
        caches.sort { $0.size > $1.size }
        projects.sort { $0.lastModified < $1.lastModified }
        return (caches, projects)
    }

    private static func isProjectRoot(_ url: URL, kids: [String]) -> Bool {
        let set = Set(kids)
        if !set.isDisjoint(with: literalMarkers) { return true }
        for k in kids where k.hasSuffix(".xcodeproj") || k.hasSuffix(".sln") || k.hasSuffix(".xcworkspace") {
            return true
        }
        return false
    }

    // MARK: 删除（全部走废纸篓，可恢复）

    /// 清理选中的构建缓存（可重建，安全）
    func removeSelectedCaches() {
        var paths: [String] = []
        for id in selectedCaches {
            if let c = cacheItems.first(where: { $0.id == id }) { paths.append(c.path) }
        }
        guard !paths.isEmpty else { return }
        let bytes = cacheItems.filter { selectedCaches.contains($0.id) }.reduce(0) { $0 + $1.size }
        let res = Remover.remove(paths, mode: .trash)
        OperationHistory.record(kind: .uninstall,
                                summary: "清理开发项目构建缓存 \(res.removed) 项",
                                bytes: bytes, count: res.removed)
        selectedCaches.removeAll()
        scan()
    }

    /// 删除选中的整个项目目录（高危，调用方已逐条确认）。整体移入废纸篓，可恢复。
    func removeSelectedProjects() {
        var paths: [String] = []
        for id in selectedProjects {
            if let p = projects.first(where: { $0.id == id }) { paths.append(p.path) }
        }
        guard !paths.isEmpty else { return }
        let bytes = projects.filter { selectedProjects.contains($0.id) }.reduce(0) { $0 + $1.size }
        let res = Remover.remove(paths, mode: .trash)
        OperationHistory.record(kind: .uninstall,
                                summary: "删除废弃开发项目 \(res.removed) 个",
                                bytes: bytes, count: res.removed)
        selectedProjects.removeAll()
        scan()
    }

    // MARK: 只读诊断（CLI）

    /// SWEEP_DEV_PROBE=1：打印构建缓存与项目根的命中，不做任何删除。
    static func runProbe() {
        let engine = DevLeftoverEngine()
        let expanded = engine.roots.map { ($0 as NSString).expandingTildeInPath }
        let (caches, projects) = Self.collect(roots: expanded)
        let cacheBytes = caches.reduce(0) { $0 + $1.size }
        print("DEV_PROBE roots=\(expanded.count) caches=\(caches.count) cacheBytes=\(cacheBytes) projects=\(projects.count)")
        for c in caches.prefix(12) { print("  CACHE \(c.size)\t\(c.path)") }
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        for p in projects.prefix(12) {
            print("  PROJ \(p.size)\t\(formatter.string(from: p.lastModified))\t\(p.path)")
        }
        let suggestions = suggestedRoots(existing: engine.roots)
        print("DEV_PROBE suggestions=\(suggestions.count)")
        for s in suggestions { print("  SUGGEST \(s.projects)\t\(s.path)") }
    }
}

// MARK: - 残留清理视图（独立侧栏模块）

/// 侧栏「应用 → 残留清理」：
/// 1. agent / 已卸载应用的 ~/Library 孤儿残留（来自 UninstallEngine，始终显示面板）
/// 2. 开发项目残留：构建缓存 + 疑似废弃项目（来自 DevLeftoverEngine）
struct LeftoversView: View {
    @ObservedObject var engine: UninstallEngine
    @ObservedObject var devEngine: DevLeftoverEngine
    @StateObject private var rake = RakeInsightEngine()
    @State private var confirmCacheClean = false
    @State private var confirmProjectDelete = false
    /// 右滑删除单个废弃项目前的逐项确认
    @State private var pendingSwipeProject: ProjectFolder?
    /// 「建议目录」：检测到的、还没加入扫描根的含项目目录
    @State private var suggestions: [(path: String, projects: Int)] = []

    private func shortPath(_ path: String) -> String {
        path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    /// 已收录 agent 的中文名单（空态时展示）
    private var knownListText: [String] { UninstallEngine.knownOrphanDescriptions }

    private func timeText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.setLocalizedDateFormatFromTemplate("MMMd HH:mm")
        return f.string(from: date)
    }

    private func loadSuggestions() {
        let existing = devEngine.roots
        DispatchQueue.global(qos: .utility).async {
            let found = DevLeftoverEngine.suggestedRoots(existing: existing)
            DispatchQueue.main.async { suggestions = found }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s200) {
                PageHeader("残留清理", subtitle: "agent / 已卸载应用的尾巴，加上项目里的构建缓存与废弃项目") {
                    SweepButton(.secondary, title: "全部重扫", systemImage: "arrow.clockwise") {
                        engine.loadOrphans()
                        devEngine.scan()
                        rake.scan()
                    }
                    .disabled(engine.scanningOrphans || devEngine.scanning || rake.scanning)
                }

                orphanSection
                orphanExtensionSection
                aiAssetsSection
                devSection
            }
            .padding(Space.s300)
        }
        .onAppear {
            if engine.orphanBundles.isEmpty && !engine.scanningOrphans { engine.loadOrphans() }
            if devEngine.cacheItems.isEmpty && devEngine.projects.isEmpty && !devEngine.scanning { devEngine.scan() }
            if suggestions.isEmpty { loadSuggestions() }
            if rake.orphanExtensions.isEmpty && rake.aiAssets.isEmpty && !rake.scanning { rake.scan() }
        }
        .alert("清理构建缓存？", isPresented: $confirmCacheClean) {
            Button("清理所选", role: .destructive) { devEngine.removeSelectedCaches() }
            Button("取消", role: .cancel) {}
        } message: {
            let bytes = devEngine.cacheItems.filter { devEngine.selectedCaches.contains($0.id) }
                .reduce(0) { $0 + $1.size }
            Text("将把 \(devEngine.selectedCaches.count) 个构建缓存（合计 \(bytes.sizeText)）移入废纸篓。这些都是可重建的产物，重新安装 / 编译会自动再生。")
        }
        .alert("删除废弃项目？", isPresented: $confirmProjectDelete) {
            Button("删除所选", role: .destructive) { devEngine.removeSelectedProjects() }
            Button("取消", role: .cancel) {}
        } message: {
            let selected = devEngine.projects.filter { devEngine.selectedProjects.contains($0.id) }
            let bytes = selected.reduce(0) { $0 + $1.size }
            let names = selected.prefix(3).map(\.name).joined(separator: "、")
            let more = selected.count > 3 ? "等 \(selected.count) 个项目" : ""
            Text("将把 \(names)\(more)（合计 \(bytes.sizeText)）整体移入废纸篓，可恢复。删除会连同源代码一起走，请确认你不再需要这些项目。")
        }
        .alert(item: Binding(get: { pendingSwipeProject }, set: { pendingSwipeProject = $0 })) { project in
            Alert(title: Text("删除项目「\(project.name)」？"),
                  message: Text("将把 \(shortPath(project.path))（\(project.size.bytesText)）整体移入废纸篓，可恢复。删除会连同源代码一起走，请确认你不再需要它。"),
                  primaryButton: .destructive(Text("移入废纸篓")) { devEngine.removeOneProject(project.id) },
                  secondaryButton: .cancel(Text("取消")))
        }
    }

    // MARK: 旧版编辑器扩展（参考 Rake 的孤儿扩展规则）

    private var orphanExtensionSection: some View {
        Panel {
            VStack(alignment: .leading, spacing: Space.s100) {
                HStack(spacing: Space.s75) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.accent)
                    Text("旧版编辑器扩展")
                        .font(Typo.f(Typo.base, .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    if rake.scanning {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("\(rake.orphanExtensions.count) 个 · \(rake.orphanExtensions.reduce(0) { $0 + $1.size }.sizeText)")
                            .font(Typo.f(Typo.xs))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Text("extensions.json 已不再引用、但版本号目录还留在磁盘上的旧扩展；手工安装的野生扩展不会列出。清理走废纸篓，可恢复。")
                    .font(Typo.f(Typo.xs))
                    .foregroundStyle(Theme.textMuted)

                ForEach(rake.orphanExtensions) { item in
                    HStack(spacing: Space.s100) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name)
                                .font(Typo.f(Typo.xs, .medium))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1).truncationMode(.middle)
                            Text("\(item.editor) · \(shortPath(item.path))")
                                .font(Typo.mono(Typo.xs))
                                .foregroundStyle(Theme.textMuted)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: Space.s100)
                        Text(item.size.sizeText)
                            .font(Typo.mono(Typo.xs))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 72, alignment: .trailing)
                        SweepButton(.quiet, title: "显示") {
                            NSWorkspace.shared.selectFile(item.path, inFileViewerRootedAtPath: "")
                        }
                        SweepButton(.quiet, title: "废纸篓") { _ = rake.trash(extension: item) }
                            .foregroundStyle(Theme.accentDanger)
                    }
                    .padding(.vertical, 1)
                }
            }
        }
    }

    // MARK: AI 资产（参考 Rake 的 manual 档：只识别，不提供删除）

    private var aiAssetsSection: some View {
        Panel {
            VStack(alignment: .leading, spacing: Space.s100) {
                HStack(spacing: Space.s75) {
                    Image(systemName: "cpu")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.accent)
                    Text("AI 资产（只统计，不清理）")
                        .font(Typo.f(Typo.base, .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Text("\(rake.aiAssets.count) 项 · \(rake.aiAssets.reduce(0) { $0 + $1.size }.sizeText)")
                        .font(Typo.f(Typo.xs))
                        .foregroundStyle(Theme.textSecondary)
                }
                Text("虚拟机镜像、agent 运行时与本地模型只认出来、量大小，不提供删除入口。要清理请到「清理」页按类别显式勾选。")
                    .font(Typo.f(Typo.xs))
                    .foregroundStyle(Theme.textMuted)

                ForEach(rake.aiAssets) { asset in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: Space.s75) {
                            Text(asset.name)
                                .font(Typo.f(Typo.xs, .medium))
                                .foregroundStyle(Theme.textPrimary)
                            Tag(text: asset.group, tone: .neutral)
                            Spacer()
                            Text(asset.size.sizeText)
                                .font(Typo.mono(Typo.xs))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Text(shortPath(asset.path))
                            .font(Typo.mono(Typo.xs))
                            .foregroundStyle(Theme.textMuted)
                            .lineLimit(1).truncationMode(.middle)
                        Text(asset.why)
                            .font(Typo.f(Typo.xs))
                            .foregroundStyle(Theme.textMuted)
                    }
                    .padding(.vertical, Space.s50)
                }
            }
        }
    }

    // MARK: agent / 已卸载应用残留（始终显示，空态也说明）

    private var orphanSection: some View {
        Panel {
            VStack(alignment: .leading, spacing: Space.s100) {
                HStack(spacing: Space.s75) {
                    Image(systemName: "tray.full")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.accent)
                    Text("已卸载应用残留（agent 等）")
                        .font(Typo.f(Typo.base, .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Toggle("通用发现（实验）", isOn: Binding(
                        get: { engine.includeGenericOrphans },
                        set: { engine.includeGenericOrphans = $0; engine.loadOrphans() }
                    ))
                    .font(Typo.f(Typo.xs))
                    .foregroundStyle(Theme.textSecondary)
                    if engine.scanningOrphans {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("\(engine.orphanBundles.count) 个 · \(engine.orphanBundles.reduce(0) { $0 + $1.size }.sizeText)")
                            .font(Typo.f(Typo.xs))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                if engine.orphanBundles.isEmpty {
                    if engine.scanningOrphans {
                        Text("正在扫描 ~/Library 各位置与家目录扩展路径的孤儿残留…")
                            .font(Typo.f(Typo.xs))
                            .foregroundStyle(Theme.textMuted)
                    } else if let at = engine.orphansScannedAt {
                        VStack(alignment: .leading, spacing: Space.s50) {
                            Text("已于 \(timeText(at)) 完成扫描，本机没有发现下面这些已收录应用的残留：")
                                .font(Typo.f(Typo.xs))
                                .foregroundStyle(Theme.textMuted)
                            ForEach(knownListText, id: \.self) { line in
                                Text("· " + line)
                                    .font(Typo.f(Typo.xs))
                                    .foregroundStyle(Theme.textMuted)
                            }
                            Text("装的 agent 不在清单里？打开「通用发现（实验）」开关，可按签名反向匹配扫描任意已卸载应用在 ~/Library 的尾巴。")
                                .font(Typo.f(Typo.xs))
                                .foregroundStyle(Theme.textMuted)
                        }
                    } else {
                        Text("尚未扫描。")
                            .font(Typo.f(Typo.xs))
                            .foregroundStyle(Theme.textMuted)
                    }
                } else {
                    Text("这些应用已不在 /Applications，但它们的缓存、日志、偏好与家目录数据仍占着空间。勾选后清理，全部进废纸篓，可恢复。")
                        .font(Typo.f(Typo.xs))
                        .foregroundStyle(Theme.textMuted)
                }

                ForEach(engine.orphanBundles) { orphan in
                    VStack(alignment: .leading, spacing: Space.s50) {
                        HStack(spacing: Space.s75) {
                            Button { engine.toggleOrphan(orphan.id) } label: {
                                Image(systemName: engine.selectedOrphans.contains(orphan.id) ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 13))
                                    .foregroundStyle(engine.selectedOrphans.contains(orphan.id) ? Theme.accent : Theme.textMuted)
                            }
                            .buttonStyle(.plain)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(orphan.name)
                                    .font(Typo.f(Typo.sm, .medium))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(orphan.subtitle)
                                    .font(Typo.f(Typo.xs))
                                    .foregroundStyle(Theme.textMuted)
                            }
                            Spacer()
                            Text(orphan.size.sizeText)
                                .font(Typo.mono(Typo.xs))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        ForEach(orphan.items) { item in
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
                            .padding(.vertical, 1)
                            .padding(.leading, Space.s200)
                        }
                    }
                    .padding(.vertical, Space.s50)
                }

                if !engine.selectedOrphans.isEmpty {
                    SweepButton(.danger, title: "清理所选残留", systemImage: "trash") {
                        engine.removeSelectedOrphans()
                    }
                    .padding(.top, Space.s50)
                }
            }
        }
    }

    // MARK: 开发项目残留

    private var devSection: some View {
        Panel {
            VStack(alignment: .leading, spacing: Space.s100) {
                HStack(spacing: Space.s75) {
                    Image(systemName: "folder")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.accent)
                    Text("开发项目残留")
                        .font(Typo.f(Typo.base, .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    if devEngine.scanning {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("\(devEngine.cacheItems.count) 个缓存 · \(devEngine.projects.count) 个项目")
                            .font(Typo.f(Typo.xs))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    SweepButton(.quiet, title: "重新扫描", systemImage: "arrow.clockwise") {
                        devEngine.scan()
                    }
                    .disabled(devEngine.scanning)
                }

                Text("扫描你指定的开发目录：缓存可放心清（会重新生成），整项目删除会连同源码进废纸篓，需逐条确认。")
                    .font(Typo.f(Typo.xs))
                    .foregroundStyle(Theme.textMuted)
                if !devEngine.scanning, let at = devEngine.scannedAt,
                   devEngine.cacheItems.isEmpty && devEngine.projects.isEmpty {
                    Text("已于 \(timeText(at)) 完成扫描，当前扫描目录下没有发现构建缓存或项目。")
                        .font(Typo.f(Typo.xs))
                        .foregroundStyle(Theme.textMuted)
                }

                rootsEditor
                devCacheSection
                devAbandonedSection
            }
        }
    }

    private var rootsEditor: some View {
        VStack(alignment: .leading, spacing: Space.s75) {
            HStack(spacing: Space.s75) {
                Text("扫描目录")
                    .font(Typo.f(Typo.xs, .medium))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                SweepButton(.quiet, title: "添加目录", systemImage: "plus") {
                    devEngine.presentFolderPicker()
                }
            }
            if devEngine.roots.isEmpty {
                Text("还没有添加任何扫描目录。点「添加目录」选择你的项目所在位置，或从下面的建议里一键加入。")
                    .font(Typo.f(Typo.xs))
                    .foregroundStyle(Theme.textMuted)
            } else {
                ForEach(devEngine.roots, id: \.self) { root in
                    HStack(spacing: Space.s75) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textMuted)
                        Text(shortPath(root))
                            .font(Typo.mono(Typo.xs))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: Space.s100)
                        Button {
                            devEngine.removeRoot(root)
                            devEngine.scan()
                            loadSuggestions()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.textMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // 建议：本机检测到的、还没纳入扫描的含项目目录
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: Space.s50) {
                    Text("检测到这些目录里有项目，建议加入扫描：")
                        .font(Typo.f(Typo.xs))
                        .foregroundStyle(Theme.textMuted)
                    ForEach(suggestions, id: \.path) { s in
                        HStack(spacing: Space.s75) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.accent)
                            Text(shortPath(s.path))
                                .font(Typo.mono(Typo.xs))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("（\(s.projects) 个项目）")
                                .font(Typo.f(Typo.xs))
                                .foregroundStyle(Theme.textMuted)
                            Spacer(minLength: Space.s100)
                            SweepButton(.quiet, title: "加入") {
                                devEngine.addRoot(s.path)
                                devEngine.scan()
                                loadSuggestions()
                            }
                        }
                    }
                }
                .padding(.top, Space.s25)
            }
        }
    }

    private var devCacheSection: some View {
        VStack(alignment: .leading, spacing: Space.s75) {
            SwipeHintBar()
            HStack(spacing: Space.s75) {
                Text("构建缓存（可重建，删了会重新下载 / 编译）")
                    .font(Typo.f(Typo.xs, .medium))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Text(devEngine.cacheItems.reduce(0) { $0 + $1.size }.sizeText)
                    .font(Typo.mono(Typo.xs))
                    .foregroundStyle(Theme.textSecondary)
            }

            if devEngine.cacheItems.isEmpty {
                Text(devEngine.scanning
                     ? "正在扫描构建缓存…"
                     : "没发现 node_modules / .build / dist / .venv 等构建缓存。")
                    .font(Typo.f(Typo.xs))
                    .foregroundStyle(Theme.textMuted)
            } else {
                ForEach(devEngine.cacheItems.prefix(200)) { item in
                    SwipeDecisionRow(
                        onDelete: { devEngine.removeOneCache(item.id) },
                        onKeep: { devEngine.keepCache(item.id) }
                    ) {
                        HStack(spacing: Space.s100) {
                            Button { devEngine.toggleCache(item.id) } label: {
                                Image(systemName: devEngine.selectedCaches.contains(item.id) ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 13))
                                    .foregroundStyle(devEngine.selectedCaches.contains(item.id) ? Theme.accent : Theme.textMuted)
                            }
                            .buttonStyle(.plain)
                            Image(systemName: "doc")
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.textMuted)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(shortPath(item.path))
                                    .font(Typo.mono(Typo.xs))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(DevLeftoverEngine.zhLabel(for: (item.path as NSString).lastPathComponent))
                                    .font(Typo.f(Typo.xs))
                                    .foregroundStyle(Theme.textMuted)
                            }
                            Spacer(minLength: Space.s100)
                            if devEngine.keptCaches.contains(item.id) {
                                Tag(text: "已保留", tone: .accent, icon: "hand.raised")
                            }
                            Text(item.size.bytesText)
                                .font(Typo.mono(Typo.xs))
                                .foregroundStyle(Theme.textSecondary)
                                .frame(width: 72, alignment: .trailing)
                            SweepButton(.quiet, title: "显示") {
                                NSWorkspace.shared.selectFile(item.path, inFileViewerRootedAtPath: "")
                            }
                        }
                        .padding(.vertical, 1)
                    }
                }
                if !devEngine.selectedCaches.isEmpty {
                    SweepButton(.danger, title: "清理所选缓存", systemImage: "trash") {
                        confirmCacheClean = true
                    }
                    .padding(.top, Space.s50)
                }
            }
        }
    }

    private var devAbandonedSection: some View {
        VStack(alignment: .leading, spacing: Space.s75) {
            HStack(spacing: Space.s75) {
                Text("疑似废弃项目（按最久未修改排序）")
                    .font(Typo.f(Typo.xs, .medium))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Picker("", selection: $devEngine.minAgeDays) {
                    Text("30 天").tag(30)
                    Text("90 天").tag(90)
                    Text("180 天").tag(180)
                    Text("365 天").tag(365)
                }
                .frame(width: 110)
                .font(Typo.f(Typo.xs))
            }

            let list = devEngine.abandonedProjects
            if list.isEmpty {
                Text(devEngine.scanning
                     ? "正在识别项目根…"
                     : "没有超过 \(devEngine.minAgeDays) 天未修改的项目。降低阈值或换个扫描目录试试。")
                    .font(Typo.f(Typo.xs))
                    .foregroundStyle(Theme.textMuted)
            } else {
                ForEach(list) { project in
                    SwipeDecisionRow(
                        onDelete: { pendingSwipeProject = project },
                        onKeep: { devEngine.keepProject(project.id) }
                    ) {
                        HStack(spacing: Space.s100) {
                            Button { devEngine.toggleProject(project.id) } label: {
                                Image(systemName: devEngine.selectedProjects.contains(project.id) ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 13))
                                    .foregroundStyle(devEngine.selectedProjects.contains(project.id) ? Theme.accent : Theme.textMuted)
                            }
                            .buttonStyle(.plain)
                            Image(systemName: "folder")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textMuted)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: Space.s50) {
                                    Text(project.name)
                                        .font(Typo.f(Typo.sm, .medium))
                                        .foregroundStyle(Theme.textPrimary)
                                    if project.hasCache { Tag(text: "含缓存") }
                                    if devEngine.keptProjects.contains(project.id) { Tag(text: "已保留", tone: .accent, icon: "hand.raised") }
                                }
                                Text(shortPath(project.path))
                                    .font(Typo.mono(Typo.xs))
                                    .foregroundStyle(Theme.textMuted)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: Space.s100)
                            Text(project.lastModified == .distantPast ? "—" : relativeDate(project.lastModified))
                                .font(Typo.f(Typo.xs))
                                .foregroundStyle(Theme.textSecondary)
                                .frame(width: 84, alignment: .trailing)
                            Text(project.size.bytesText)
                                .font(Typo.mono(Typo.xs))
                                .foregroundStyle(Theme.textSecondary)
                                .frame(width: 72, alignment: .trailing)
                            SweepButton(.quiet, title: "显示") {
                                NSWorkspace.shared.selectFile(project.path, inFileViewerRootedAtPath: "")
                            }
                        }
                        .padding(.vertical, Space.s50)
                    }
                }
                if !devEngine.selectedProjects.isEmpty {
                    SweepButton(.danger, title: "删除所选项目", systemImage: "trash") {
                        confirmProjectDelete = true
                    }
                    .padding(.top, Space.s50)
                }
                Text("删除会连同源码与缓存整体移入废纸篓，可恢复。请只勾选你确认不再需要的项目。")
                    .font(Typo.f(Typo.xs))
                    .foregroundStyle(Theme.textMuted)
                    .padding(.top, Space.s25)
            }
        }
    }
}
