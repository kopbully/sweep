import SwiftUI
import AppKit
import Foundation

// MARK: - 智能体项目分析模型

struct AgentProject: Identifiable, Hashable {
    let id: String
    let name: String
    let path: String
    let frameworks: [String]
    let size: Int64
    let residualBytes: Int64
    let lastModified: Date
    let notes: [String]
}

enum AgentCleanCategory: String, CaseIterable, Identifiable {
    case residual, scatter, chats

    var id: String { rawValue }

    var title: String {
        switch self {
        case .residual: return "开发残留"
        case .scatter: return "项目散落文件"
        case .chats: return "聊天文件"
        }
    }

    var glyph: String {
        switch self {
        case .residual: return "shippingbox"
        case .scatter: return "doc.text.magnifyingglass"
        case .chats: return "bubble.left.and.bubble.right"
        }
    }

    var hint: String {
        switch self {
        case .residual:
            return "依赖目录、构建输出和测试缓存。删除后通常可通过安装依赖或重新构建再生。"
        case .scatter:
            return "项目里的系统垃圾、临时文件、编辑器备份和日志。默认不勾选，逐个核对后再清理。"
        case .chats:
            return "智能体会话、聊天附件和聊天工作目录。可能含提示词、代码或生成成果，默认不勾选。"
        }
    }
}

struct AgentCleanItem: Identifiable, Hashable {
    let id: String
    let path: String
    let source: String
    let detail: String
    let category: AgentCleanCategory
    let size: Int64
    let lastModified: Date
    let needsReview: Bool

    init(path: String, source: String, detail: String, category: AgentCleanCategory,
         size: Int64, lastModified: Date = .distantPast, needsReview: Bool = false) {
        self.id = path
        self.path = path
        self.source = source
        self.detail = detail
        self.category = category
        self.size = size
        self.lastModified = lastModified
        self.needsReview = needsReview
    }
}

// MARK: - 扫描与清理引擎

final class AgentProjectEngine: ObservableObject {
    @Published var roots: [String] {
        didSet { UserDefaults.standard.set(roots, forKey: "sweep.agentProjectRoots") }
    }
    @Published private(set) var projects: [AgentProject] = []
    @Published private(set) var items: [AgentCleanItem] = []
    @Published var selected: Set<String> = []
    /// 左滑保留：标记后不参与批量清理，也不会被「全选」重新勾上
    @Published var kept: Set<String> = []
    @Published private(set) var scanning = false
    @Published private(set) var scannedAt: Date?
    @Published private(set) var message: String?

    init() {
        if let saved = UserDefaults.standard.array(forKey: "sweep.agentProjectRoots") as? [String],
           !saved.isEmpty {
            roots = saved
        } else {
            roots = DevLeftoverEngine.defaultRoots()
        }
    }

    var totalProjectBytes: Int64 { projects.reduce(0) { $0 + $1.size } }
    var totalCleanableBytes: Int64 { items.reduce(0) { $0 + $1.size } }
    func selectedBytes(for category: AgentCleanCategory) -> Int64 {
        items(for: category).filter { selected.contains($0.id) }.reduce(0) { $0 + $1.size }
    }

    func selectedItems(for category: AgentCleanCategory) -> [AgentCleanItem] {
        items(for: category).filter { selected.contains($0.id) }
    }

    func items(for category: AgentCleanCategory) -> [AgentCleanItem] {
        items.filter { $0.category == category }
    }

    func bytes(for category: AgentCleanCategory) -> Int64 {
        items(for: category).reduce(0) { $0 + $1.size }
    }

    func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    /// 左滑保留：取消选中并标记「已保留」，不参与批量清理。
    func keep(_ item: AgentCleanItem) {
        selected.remove(item.id)
        kept.insert(item.id)
        message = "已保留「\(item.source)」，不会参与清理。"
    }

    /// 右滑删除单项：调用方已弹窗确认；移入废纸篓（可恢复），本地即时移出列表。
    func removeOne(_ item: AgentCleanItem) {
        let containsChats = item.category == .chats
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Remover.remove([item.path], mode: .trash)
            OperationHistory.record(
                kind: containsChats ? .privacy : .clean,
                summary: "智能体项目清理：单项移除「\(item.source)」",
                bytes: item.size,
                count: result.removed
            )
            DispatchQueue.main.async {
                if result.removed > 0 {
                    self.items.removeAll { $0.id == item.id }
                    self.selected.remove(item.id)
                    self.kept.remove(item.id)
                    self.message = "已把「\(item.source)」移入废纸篓，可恢复。"
                } else {
                    self.message = "「\(item.source)」未能移入废纸篓：受保护或已被占用，已保留原位。"
                }
            }
        }
    }

    func selectAll(_ category: AgentCleanCategory) {
        selected.formUnion(items(for: category).filter { !kept.contains($0.id) }.map(\.id))
    }

    func clearSelection(_ category: AgentCleanCategory) {
        selected.subtract(items(for: category).map(\.id))
    }

    func addRoot(_ path: String) {
        let standardized = (path as NSString).standardizingPath
        guard standardized != "/", standardized != NSHomeDirectory() else {
            message = "为避免扫描过宽，请添加具体项目目录，而不是磁盘根目录或整个用户目录。"
            return
        }
        if !roots.contains(where: { ($0 as NSString).standardizingPath == standardized }) {
            roots.append(standardized)
        }
    }

    func removeRoot(_ path: String) {
        roots.removeAll { ($0 as NSString).standardizingPath == (path as NSString).standardizingPath }
    }

    func presentFolderPicker() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "选择包含智能体项目的目录"
        if panel.runModal() == .OK, let url = panel.url { addRoot(url.path) }
    }

    func scan(keepMessage: Bool = false) {
        guard !scanning else { return }
        scanning = true
        if !keepMessage { message = nil }
        let rootsToScan = roots.map { ($0 as NSString).expandingTildeInPath }
        let home = NSHomeDirectory()
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Self.collect(roots: rootsToScan, home: home)
            DispatchQueue.main.async {
                self.projects = result.projects
                self.items = result.items
                let validIDs = Set(result.items.map(\.id))
                self.selected = self.selected.intersection(validIDs)
                self.kept = self.kept.intersection(validIDs)
                self.scanning = false
                self.scannedAt = Date()
                if result.projects.isEmpty && self.roots.isEmpty {
                    self.message = "尚未添加扫描目录。选择你的项目父目录后再开始分析。"
                }
            }
        }
    }

    func removeSelected(_ category: AgentCleanCategory) {
        let targets = items(for: category).filter { selected.contains($0.id) }
        guard !targets.isEmpty else { return }
        let bytes = targets.reduce(0) { $0 + $1.size }
        let paths = targets.map(\.path)
        let containsChats = targets.contains { $0.category == .chats }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Remover.remove(paths, mode: .trash)
            OperationHistory.record(
                kind: containsChats ? .privacy : .clean,
                summary: "智能体项目清理：成功 \(result.removed) 项，未完成 \(result.failed) 项",
                bytes: bytes,
                count: result.removed
            )
            DispatchQueue.main.async {
                self.message = result.failed == 0
                    ? "已将 \(result.removed) 项移入废纸篓，可恢复。"
                    : "已移入废纸篓 \(result.removed) 项；\(result.failed) 项受保护或无法移动，已保留原位。"
                self.selected.subtract(paths)
                self.scan(keepMessage: true)
            }
        }
    }

    // MARK: 项目识别

    private static let projectMarkers: Set<String> = [
        "package.json", "pyproject.toml", "requirements.txt", "cargo.toml",
        "go.mod", "gemfile", "pom.xml", "build.gradle", "build.gradle.kts",
        "composer.json", "deno.json", "mix.exs", "pubspec.yaml",
        "cmakelists.txt", "makefile", "package.swift", "project.yml",
    ]

    private static let dependencyFiles: Set<String> = [
        "package.json", "pyproject.toml", "requirements.txt", "cargo.toml", "go.mod",
    ]

    private static let agentDirectoryMarkers: Set<String> = [
        "node_modules", ".build", "dist", ".next", ".nuxt", "out", ".turbo",
        ".venv", "venv", "__pycache__", ".gradle", "Pods", ".pytest_cache",
        ".mypy_cache", ".ruff_cache", ".tox", ".nox", "target", ".dart_tool",
        ".svelte-kit", ".output", ".astro", "coverage", ".parcel-cache",
        ".rush", ".vercel", ".netlify", ".wrangler", "build", ".ipynb_checkpoints",
    ]

    private static let dependencySignatures: [(String, String)] = [
        ("@modelcontextprotocol", "MCP"), ("modelcontextprotocol", "MCP"),
        ("mcp-agent", "MCP Agent"), ("langgraph", "LangGraph"),
        ("langchain", "LangChain"), ("llama-index", "LlamaIndex"),
        ("llamaindex", "LlamaIndex"), ("crewai", "CrewAI"),
        ("autogen", "AutoGen"), ("semantic-kernel", "Semantic Kernel"),
        ("pydantic-ai", "Pydantic AI"), ("dify", "Dify"),
        ("@anthropic-ai", "Anthropic"), ("anthropic", "Anthropic"),
        ("@openai", "OpenAI"), ("openai", "OpenAI"), ("ollama", "Ollama"),
    ]

    static func isProjectDirectory(kids: [String]) -> Bool {
        let names = Set(kids.map { $0.lowercased() })
        if !names.isDisjoint(with: projectMarkers) { return true }
        return kids.contains {
            let lower = $0.lowercased()
            return lower.hasSuffix(".xcodeproj") || lower.hasSuffix(".xcworkspace") || lower.hasSuffix(".sln")
        }
    }

    static func agentFrameworks(at url: URL, kids: [String]) -> [String] {
        let names = Set(kids.map { $0.lowercased() })
        var frameworks: [String] = []
        func add(_ value: String) {
            if !frameworks.contains(value) { frameworks.append(value) }
        }

        if names.contains("agents.md") { add("Agent 指令") }
        if names.contains("claude.md") || names.contains(".claude") { add("Claude Code") }
        if names.contains(".cursor") || names.contains(".cursorrules") { add("Cursor") }
        if names.contains(".codex") { add("Codex") }
        if names.contains(".continue") { add("Continue") }
        if names.contains(".openclaw") { add("OpenClaw") }
        if names.contains(".dify") { add("Dify") }
        if names.contains("mcp.json") || names.contains(".mcp.json") { add("MCP") }
        if names.contains("agent.yaml") || names.contains("agent.yml")
            || names.contains("agents.yaml") || names.contains("agents.yml") {
            add("Agent 配置")
        }

        let lowerKids = kids.map { $0.lowercased() }
        let dependencyText = lowerKids.filter { dependencyFiles.contains($0) }.compactMap { name -> String? in
            guard let index = kids.firstIndex(where: { $0.lowercased() == name }) else { return nil }
            return readPrefix(at: url.appendingPathComponent(kids[index]), limit: 524_288)?.lowercased()
        }.joined(separator: "\n")
        for (signature, label) in dependencySignatures where dependencyText.contains(signature) {
            add(label)
        }
        return frameworks
    }

    private static func readPrefix(at url: URL, limit: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let data = handle.readData(ofLength: limit)
        return String(data: data, encoding: .utf8)
    }

    static func projectNotes(kids: [String], frameworks: [String]) -> [String] {
        let names = Set(kids.map { $0.lowercased() })
        var notes: [String] = []
        if !names.contains("readme.md") && !names.contains("readme.txt") && !names.contains("readme") {
            notes.append("缺少 README，项目用途与启动方式可能遗漏")
        }
        if !names.contains(".gitignore") {
            notes.append("缺少 .gitignore，依赖、产物与环境文件容易误提交")
        }
        if !names.contains(".git") {
            notes.append("未发现 Git 元数据，源码版本保护可能不足")
        }
        if names.contains("package.json"),
           names.isDisjoint(with: ["package-lock.json", "pnpm-lock.yaml", "yarn.lock", "bun.lock", "bun.lockb"]) {
            notes.append("Node.js 项目缺少依赖锁文件")
        }
        if names.contains(".env") && !names.contains(".env.example") {
            notes.append("存在 .env，但缺少 .env.example 配置模板")
        }
        if !names.contains("agents.md") && !names.contains("claude.md") && !frameworks.isEmpty {
            notes.append("未找到 AGENTS.md / CLAUDE.md，智能体协作规则可能遗漏")
        }
        return notes
    }

    // MARK: 文件分类

    static func isScatterFile(_ name: String) -> Bool {
        let lower = name.lowercased()
        if isProjectChatFile(lower) || lower.hasPrefix(".env") { return false }
        if lower.contains("credential") || lower.contains("secret") || lower.contains("token") { return false }
        if [".ds_store", "thumbs.db", "desktop.ini"].contains(lower) { return true }
        let suffixes = [
            ".tmp", ".temp", ".bak", ".orig", ".rej", ".swp", ".swo",
            ".log", ".pyc", ".pyo", ".coverage",
        ]
        return suffixes.contains { lower.hasSuffix($0) }
    }

    static func isProjectChatFile(_ name: String) -> Bool {
        let lower = name.lowercased()
        if [".aider.chat.history.md", ".aider.input.history", ".chat_history", ".conversation_history"].contains(lower) {
            return true
        }
        return lower.hasSuffix(".agent-chat.json") || lower.hasSuffix(".agent-chat.jsonl")
    }

    private static func modificationDate(_ path: String) -> Date {
        (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date ?? .distantPast
    }

    private static func cleanItem(path: String, source: String, detail: String,
                                  category: AgentCleanCategory,
                                  sizeOf: (String) -> Int64 = Sizer.footprint,
                                  needsReview: Bool = false) -> AgentCleanItem {
        AgentCleanItem(path: path, source: source, detail: detail, category: category,
                       size: sizeOf(path), lastModified: modificationDate(path), needsReview: needsReview)
    }

    static func collect(roots: [String], home: String,
                        sizeOf: (String) -> Int64 = Sizer.footprint)
        -> (projects: [AgentProject], items: [AgentCleanItem]) {
        let fm = FileManager.default
        var discovered: [(url: URL, kids: [String], frameworks: [String], notes: [String])] = []
        var itemsByPath: [String: AgentCleanItem] = [:]
        var visitedRoots = Set<String>()

        for root in roots {
            let standardized = (root as NSString).standardizingPath
            guard visitedRoots.insert(standardized.lowercased()).inserted,
                  fm.fileExists(atPath: standardized) else { continue }
            inspectProject(URL(fileURLWithPath: standardized), discovered: &discovered)
            guard let enumerator = fm.enumerator(
                at: URL(fileURLWithPath: standardized),
                includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                options: [.skipsPackageDescendants]
            ) else { continue }

            while let url = enumerator.nextObject() as? URL {
                if enumerator.level > 6 { enumerator.skipDescendants(); continue }
                let name = url.lastPathComponent
                var isDirectory: ObjCBool = false
                guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }

                if !isDirectory.boolValue {
                    if isProjectChatFile(name) {
                        itemsByPath[url.path] = cleanItem(
                            path: url.path, source: "项目内聊天",
                            detail: "智能体或结对编程工具的本地聊天记录",
                            category: .chats, sizeOf: sizeOf, needsReview: true
                        )
                    } else if isScatterFile(name) {
                        itemsByPath[url.path] = cleanItem(
                            path: url.path, source: "项目散落文件",
                            detail: scatterLabel(for: name), category: .scatter, sizeOf: sizeOf,
                            needsReview: true
                        )
                    }
                    continue
                }

                if [".git", ".svn", ".hg"].contains(name.lowercased()) {
                    enumerator.skipDescendants()
                    continue
                }
                if agentDirectoryMarkers.contains(name) || DevLeftoverEngine.cacheDirNames.contains(name) {
                    if name != ".terraform" {
                        itemsByPath[url.path] = cleanItem(
                            path: url.path, source: "开发残留",
                            detail: DevLeftoverEngine.zhLabel(for: name), category: .residual,
                            sizeOf: sizeOf
                        )
                    }
                    enumerator.skipDescendants()
                    continue
                }
                if enumerator.level <= 5 { inspectProject(url, discovered: &discovered) }
            }
        }

        let chatItems = collectChatItems(home: home, sizeOf: sizeOf)
        for item in chatItems { itemsByPath[item.path] = item }

        let projects = discovered.map { entry -> AgentProject in
            let residualBytes = itemsByPath.values.filter {
                $0.category == .residual && PathSafety.isStrictDescendant($0.path, of: entry.url.path)
            }.reduce(0) { $0 + $1.size }
            let modified = (try? entry.url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? modificationDate(entry.url.path)
            return AgentProject(
                id: entry.url.path,
                name: entry.url.lastPathComponent,
                path: entry.url.path,
                frameworks: entry.frameworks,
                size: sizeOf(entry.url.path),
                residualBytes: residualBytes,
                lastModified: modified,
                notes: entry.notes
            )
        }.sorted { lhs, rhs in
            if lhs.size == rhs.size { return lhs.path < rhs.path }
            return lhs.size > rhs.size
        }

        func inspectProject(_ url: URL,
                            discovered: inout [(url: URL, kids: [String], frameworks: [String], notes: [String])]) {
            guard !discovered.contains(where: { $0.url.path == url.path }),
                  let kids = try? fm.contentsOfDirectory(atPath: url.path),
                  isProjectDirectory(kids: kids) else { return }
            let frameworks = agentFrameworks(at: url, kids: kids)
            guard !frameworks.isEmpty else { return }
            discovered.append((url, kids, frameworks, projectNotes(kids: kids, frameworks: frameworks)))
        }

        let items = itemsByPath.values.sorted { lhs, rhs in
            if lhs.category.rawValue == rhs.category.rawValue {
                if lhs.size == rhs.size { return lhs.path < rhs.path }
                return lhs.size > rhs.size
            }
            return lhs.category.rawValue < rhs.category.rawValue
        }
        return (projects, items)
    }

    static func scatterLabel(for name: String) -> String {
        let lower = name.lowercased()
        if lower == ".ds_store" || lower == "thumbs.db" || lower == "desktop.ini" {
            return "系统生成的目录展示缓存，可重新生成"
        }
        if lower.hasSuffix(".log") { return "项目运行或调试日志，可能含排查信息，请复核" }
        if lower.hasSuffix(".pyc") || lower.hasSuffix(".pyo") { return "Python 字节码缓存，可重新生成" }
        if lower.hasSuffix(".swp") || lower.hasSuffix(".swo") { return "编辑器临时交换文件，请确认没有未保存内容" }
        return "临时、备份或合并遗留文件，请确认不再需要"
    }

    // MARK: 智能体聊天文件

    static func collectChatItems(home: String,
                                 sizeOf: (String) -> Int64 = Sizer.footprint) -> [AgentCleanItem] {
        let fm = FileManager.default
        var items: [String: AgentCleanItem] = [:]

        func addFiles(relativeRoot: String, source: String, detail: String,
                      extensions: Set<String>, recursive: Bool, review: Bool = true) {
            let root = home + "/" + relativeRoot
            guard fm.fileExists(atPath: root) else { return }
            if recursive {
                guard let enumerator = fm.enumerator(at: URL(fileURLWithPath: root),
                                                     includingPropertiesForKeys: [.isRegularFileKey],
                                                     options: [.skipsHiddenFiles]) else { return }
                for case let url as URL in enumerator {
                    guard extensions.contains(url.pathExtension.lowercased()) else { continue }
                    items[url.path] = cleanItem(path: url.path, source: source, detail: detail,
                                                category: .chats, sizeOf: sizeOf, needsReview: review)
                }
            } else if let kids = try? fm.contentsOfDirectory(atPath: root) {
                for kid in kids {
                    let path = root + "/" + kid
                    var isDirectory: ObjCBool = false
                    fm.fileExists(atPath: path, isDirectory: &isDirectory)
                    if isDirectory.boolValue || extensions.contains((kid as NSString).pathExtension.lowercased()) {
                        items[path] = cleanItem(path: path, source: source, detail: detail,
                                                category: .chats, sizeOf: sizeOf, needsReview: review)
                    }
                }
            }
        }

        addFiles(relativeRoot: ".claude/projects", source: "Claude Code",
                 detail: "Claude Code 项目会话 JSONL，不含配置与凭据", extensions: ["jsonl"], recursive: true)
        addFiles(relativeRoot: ".codex/sessions", source: "Codex",
                 detail: "Codex 会话记录，删除后无法在原位置继续查看", extensions: ["jsonl"], recursive: true)
        addFiles(relativeRoot: ".codex/archived_sessions", source: "Codex",
                 detail: "Codex 已归档会话记录", extensions: ["jsonl"], recursive: true)
        addFiles(relativeRoot: ".continue/sessions", source: "Continue",
                 detail: "Continue 智能体会话文件", extensions: ["json", "jsonl"], recursive: true)
        addFiles(relativeRoot: ".openclaw/sessions", source: "OpenClaw",
                 detail: "OpenClaw 会话文件", extensions: ["json", "jsonl"], recursive: true)
        addFiles(relativeRoot: ".config/openclaw/sessions", source: "OpenClaw",
                 detail: "OpenClaw 会话文件", extensions: ["json", "jsonl"], recursive: true)

        let codexHistory = home + "/.codex/thread_history_1.sqlite"
        if fm.fileExists(atPath: codexHistory) {
            items[codexHistory] = cleanItem(
                path: codexHistory, source: "Codex",
                detail: "Codex 本地线程索引数据库；仅删除此文件，不触碰登录与配置",
                category: .chats, sizeOf: sizeOf, needsReview: true
            )
        }

        addFiles(relativeRoot: "Library/Application Support/Doubao/ClipboardTemp",
                 source: "豆包", detail: "聊天粘贴附件的临时缓存，不是聊天正文",
                 extensions: ["png", "jpg", "jpeg", "gif", "webp", "pdf", "txt", "md"],
                 recursive: false, review: false)
        addFiles(relativeRoot: "Library/Application Support/Doubao/chats",
                 source: "豆包", detail: "聊天工作目录，可能包含生成的文档、代码、图片和其他成果，务必逐项复核",
                 extensions: [], recursive: false, review: true)

        let doubaoRoot = home + "/Library/Application Support/Doubao"
        if let profiles = try? fm.contentsOfDirectory(atPath: doubaoRoot) {
            for profile in profiles where profile.hasPrefix("Profile") || profile == "Default" {
                let sessions = doubaoRoot + "/" + profile + "/.doubao/agent_mode/workspace/.sessions"
                guard let kids = try? fm.contentsOfDirectory(atPath: sessions) else { continue }
                for kid in kids {
                    let path = sessions + "/" + kid
                    var isDirectory: ObjCBool = false
                    guard fm.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
                    items[path] = cleanItem(
                        path: path, source: "豆包智能体",
                        detail: "\(profile) 的会话工作记录，可能含运行轨迹、附件与项目文件",
                        category: .chats, sizeOf: sizeOf, needsReview: true
                    )
                }
            }
        }
        return Array(items.values)
    }

    static func runProbe() {
        let engine = AgentProjectEngine()
        let roots = engine.roots.map { ($0 as NSString).expandingTildeInPath }
        let result = collect(roots: roots, home: NSHomeDirectory())
        print("AGENT_PROBE roots=\(roots.count) projects=\(result.projects.count) items=\(result.items.count)")
        for project in result.projects.prefix(20) {
            print("  PROJECT \(project.size)\t\(project.frameworks.joined(separator: ","))\t\(project.path)")
        }
        for category in AgentCleanCategory.allCases {
            let list = result.items.filter { $0.category == category }
            print("  \(category.rawValue.uppercased()) count=\(list.count) bytes=\(list.reduce(0) { $0 + $1.size })")
        }
    }
}

// MARK: - 智能体项目视图

private enum AgentWorkspaceSection: String, CaseIterable, Identifiable {
    case analysis, residual, scatter, chats
    var id: String { rawValue }

    var title: String {
        switch self {
        case .analysis: return "项目分析"
        case .residual: return "开发残留"
        case .scatter: return "项目散落文件"
        case .chats: return "聊天文件"
        }
    }
}

struct AgentProjectsView: View {
    @ObservedObject var engine: AgentProjectEngine
    @State private var section: AgentWorkspaceSection = .analysis
    @State private var confirmCleanup = false
    @State private var pendingCategory: AgentCleanCategory = .residual
    /// 右滑删除单项前的逐项确认
    @State private var pendingSwipeItem: AgentCleanItem?

    private func shortPath(_ path: String) -> String {
        path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s200) {
                PageHeader("智能体项目", subtitle: "识别项目技术栈与遗漏，集中处理开发残留、散落文件和聊天文件。所有清理都先扫描、再勾选、最后移入废纸篓。") {
                    SweepButton(.primary, title: engine.scanning ? "正在扫描…" : "开始分析",
                                systemImage: engine.scanning ? "stopwatch" : "sparkles") {
                        engine.scan()
                    }
                    .disabled(engine.scanning)
                }
                summary
                rootsEditor
                SegmentedBar(items: AgentWorkspaceSection.allCases, title: { $0.title }, selection: $section)
                content
            }
            .padding(Space.s300)
        }
        .pageSurface()
        .onAppear {
            if engine.scannedAt == nil && !engine.scanning { engine.scan() }
        }
        .alert("清理所选项目？", isPresented: $confirmCleanup) {
            Button("移入废纸篓", role: .destructive) { engine.removeSelected(pendingCategory) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将从「\(pendingCategory.title)」移走 \(engine.selectedItems(for: pendingCategory).count) 项，合计 \(engine.selectedBytes(for: pendingCategory).bytesText)，其他分类的选择不会被执行。文件会移入废纸篓；聊天目录可能包含生成成果，请确认已经逐项核对。")
        }
        .alert(item: Binding(get: { pendingSwipeItem }, set: { pendingSwipeItem = $0 })) { item in
            let sensitive = item.category == .chats || item.needsReview
            return Alert(title: Text("移入废纸篓「\(item.source)」？"),
                  message: Text("\(shortPath(item.path))（\(item.size.sizeText)）会整体移入废纸篓，可恢复。\(sensitive ? "该项可能包含生成成果或聊天文件，请确认已核对内容。" : "请确认不再需要它。")"),
                  primaryButton: .destructive(Text("移入废纸篓")) { engine.removeOne(item) },
                  secondaryButton: .cancel(Text("取消")))
        }
    }

    private var summary: some View {
        Panel {
            HStack(spacing: Space.s300) {
                MetricSummary(title: "智能体项目", value: "\(engine.projects.count)")
                MetricSummary(title: "项目占用", value: engine.totalProjectBytes.sizeText)
                MetricSummary(title: "可复核清理", value: engine.totalCleanableBytes.sizeText)
                MetricSummary(title: "聊天文件", value: "\(engine.items(for: .chats).count) 项")
                Spacer()
                if engine.scanning { ProgressView().controlSize(.small) }
            }
            if let at = engine.scannedAt {
                Text("最近扫描：\(relativeDate(at)) · 项目分析只读，清理项默认不勾选")
                    .font(Typo.f(Typo.xs))
                    .foregroundStyle(Theme.textMuted)
                    .padding(.top, Space.s50)
            }
            if let message = engine.message {
                Text(message)
                    .font(Typo.f(Typo.xs))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.top, Space.s50)
            }
        }
    }

    private var rootsEditor: some View {
        Panel {
            VStack(alignment: .leading, spacing: Space.s75) {
                HStack {
                    Text("项目扫描目录").font(Typo.f(Typo.sm, .semibold))
                    Spacer()
                    SweepButton(.quiet, title: "添加目录", systemImage: "plus") {
                        engine.presentFolderPicker()
                    }
                }
                if engine.roots.isEmpty {
                    Text("尚未添加目录。请选择包含 Claude Code、Codex、MCP、LangChain 等项目的父目录。")
                        .font(Typo.f(Typo.xs))
                        .foregroundStyle(Theme.textMuted)
                } else {
                    ForEach(engine.roots, id: \.self) { root in
                        HStack(spacing: Space.s75) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.accent)
                            Text(shortPath(root))
                                .font(Typo.mono(Typo.xs))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button { engine.removeRoot(root) } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(Theme.textMuted)
                            }
                            .buttonStyle(.plain)
                            .help("从扫描范围移除，不删除目录")
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch section {
        case .analysis: analysisSection
        case .residual: cleanSection(.residual)
        case .scatter: cleanSection(.scatter)
        case .chats: cleanSection(.chats)
        }
    }

    private var analysisSection: some View {
        Panel {
            VStack(alignment: .leading, spacing: Space.s100) {
                HStack {
                    Text("项目画像与遗漏检查").font(Typo.f(Typo.base, .semibold))
                    Spacer()
                    Text("\(engine.projects.count) 个")
                        .font(Typo.f(Typo.xs))
                        .foregroundStyle(Theme.textSecondary)
                }
                Text("依据 AGENTS.md、CLAUDE.md、MCP 配置、智能体目录和依赖签名识别；只读取项目标记与依赖清单，不上传源码，也不读取 .env 内容。")
                    .font(Typo.f(Typo.xs))
                    .foregroundStyle(Theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if engine.projects.isEmpty {
                    Text(engine.scanning ? "正在分析项目…" : "当前目录没有识别到智能体项目。可添加其他项目父目录后重新分析。")
                        .font(Typo.f(Typo.sm))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.vertical, Space.s200)
                } else {
                    ForEach(Array(engine.projects.prefix(100))) { project in
                        VStack(alignment: .leading, spacing: Space.s75) {
                            HStack(spacing: Space.s75) {
                                Image(systemName: "sparkles")
                                    .foregroundStyle(Theme.accent)
                                Text(project.name).font(Typo.f(Typo.sm, .semibold))
                                ForEach(project.frameworks.prefix(5), id: \.self) { framework in
                                    Tag(text: framework, tone: .accent)
                                }
                                Spacer()
                                Text(project.size.sizeText)
                                    .font(Typo.mono(Typo.xs))
                                    .foregroundStyle(Theme.textSecondary)
                                SweepButton(.quiet, title: "显示") {
                                    NSWorkspace.shared.selectFile(project.path, inFileViewerRootedAtPath: "")
                                }
                            }
                            Text(shortPath(project.path))
                                .font(Typo.mono(Typo.xs))
                                .foregroundStyle(Theme.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            HStack(spacing: Space.s100) {
                                Text("开发残留 \(project.residualBytes.sizeText)")
                                Text("·")
                                Text(project.lastModified == .distantPast ? "修改时间未知" : relativeDate(project.lastModified))
                            }
                            .font(Typo.f(Typo.xs))
                            .foregroundStyle(Theme.textSecondary)
                            if !project.notes.isEmpty {
                                VStack(alignment: .leading, spacing: 3) {
                                    ForEach(project.notes.prefix(4), id: \.self) { note in
                                        Label(note, systemImage: "exclamationmark.circle")
                                            .font(Typo.f(Typo.xs))
                                            .foregroundStyle(Theme.accentWarn)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            } else {
                                Label("基础项目文件完整，未发现常见遗漏", systemImage: "checkmark.circle")
                                    .font(Typo.f(Typo.xs))
                                    .foregroundStyle(Theme.success)
                            }
                        }
                        .padding(Space.s100)
                        .background(RoundedRectangle(cornerRadius: Radius.md).fill(Theme.surfaceRaised.opacity(0.55)))
                    }
                }
            }
        }
    }

    private func cleanSection(_ category: AgentCleanCategory) -> some View {
        let list = engine.items(for: category)
        let selectedInSection = list.filter { engine.selected.contains($0.id) }
        return Panel {
            VStack(alignment: .leading, spacing: Space.s100) {
                HStack(spacing: Space.s75) {
                    Image(systemName: category.glyph).foregroundStyle(Theme.accent)
                    Text(category.title).font(Typo.f(Typo.base, .semibold))
                    Spacer()
                    Text("\(list.count) 项 · \(engine.bytes(for: category).sizeText)")
                        .font(Typo.f(Typo.xs))
                        .foregroundStyle(Theme.textSecondary)
                    if !list.isEmpty {
                        SweepButton(.quiet, title: selectedInSection.count == list.count ? "取消全选" : "选择本类") {
                            if selectedInSection.count == list.count {
                                engine.clearSelection(category)
                            } else {
                                engine.selectAll(category)
                            }
                        }
                    }
                }
                Text(category.hint)
                    .font(Typo.f(Typo.xs))
                    .foregroundStyle(category == .chats ? Theme.accentWarn : Theme.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if list.isEmpty {
                    Text(engine.scanning ? "正在扫描…" : "本轮没有发现 \(category.title)。")
                        .font(Typo.f(Typo.sm))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.vertical, Space.s200)
                } else {
                    SwipeHintBar()
                        .padding(.bottom, Space.s50)
                    ForEach(Array(list.prefix(300))) { item in
                        SwipeDecisionRow(
                            onDelete: { pendingSwipeItem = item },
                            onKeep: { engine.keep(item) }
                        ) {
                            HStack(alignment: .top, spacing: Space.s100) {
                                Button { engine.toggle(item.id) } label: {
                                    Image(systemName: engine.selected.contains(item.id) ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 14))
                                        .foregroundStyle(engine.selected.contains(item.id) ? Theme.accent : Theme.textMuted)
                                }
                                .buttonStyle(.plain)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: Space.s50) {
                                        Text(item.source).font(Typo.f(Typo.xs, .semibold))
                                        if item.needsReview { Tag(text: "需复核", tone: .warn) }
                                        if engine.kept.contains(item.id) { Tag(text: "已保留", tone: .accent, icon: "hand.raised") }
                                    }
                                    Text(shortPath(item.path))
                                        .font(Typo.mono(Typo.xs))
                                        .foregroundStyle(Theme.textPrimary)
                                        .lineLimit(2)
                                        .truncationMode(.middle)
                                    Text(item.detail)
                                        .font(Typo.f(Typo.xs))
                                        .foregroundStyle(Theme.textMuted)
                                }
                                Spacer(minLength: Space.s100)
                                Text(item.size.sizeText)
                                    .font(Typo.mono(Typo.xs))
                                    .foregroundStyle(Theme.textSecondary)
                                    .frame(width: 76, alignment: .trailing)
                                SweepButton(.quiet, title: "显示") {
                                    NSWorkspace.shared.selectFile(item.path, inFileViewerRootedAtPath: "")
                                }
                            }
                            .padding(.vertical, Space.s50)
                        }
                        Divider().opacity(0.45)
                    }
                    if list.count > 300 {
                        Text("仅显示前 300 项。清理会作用于本类全部已勾选项目，请先缩小扫描目录。")
                            .font(Typo.f(Typo.xs))
                            .foregroundStyle(Theme.accentWarn)
                    }
                }
                if !selectedInSection.isEmpty {
                    HStack {
                        Text("已选 \(selectedInSection.count) 项 · \(selectedInSection.reduce(0) { $0 + $1.size }.bytesText)")
                            .font(Typo.f(Typo.xs))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        SweepButton(.danger, title: "清理所选", systemImage: "trash") {
                            pendingCategory = category
                            confirmCleanup = true
                        }
                    }
                }
            }
        }
    }
}
