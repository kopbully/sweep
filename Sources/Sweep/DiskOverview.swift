import Foundation
import SwiftUI
import Darwin

// MARK: - 模型（参考 Rake Model.swift / Scan.swift）
//
// 整盘切成互不重叠的块：规则先认领精确路径，再从所属大块里扣掉，
// 余量才归到分类。所有块加总超过卷已用量的部分记为 overcount，不静默吞掉。

enum DiskSliceKind: String, Codable, Sendable {
    case free, content, tools, system, caches, unknown
}

enum DiskSliceTier: String, Codable, Sendable {
    case auto, decide, manual, info

    var label: String {
        switch self {
        case .auto: return "可清理"
        case .decide: return "由你决定"
        case .manual: return "只统计"
        case .info: return "参考"
        }
    }
}

struct DiskSlice: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    var bytes: Int64
    let kind: DiskSliceKind
    let tier: DiskSliceTier
    let detail: String
    let paths: [String]
    /// 每个子路径的实测占用（用于明细列表里显示单项目大小）。为空时回退到平均/不显示。
    var sizes: [String: Int64] = [:]
    var grow: Int64?
}

struct DiskOverviewResult {
    let slices: [DiskSlice]
    let total: Int64
    let used: Int64
    let free: Int64
    let overcount: Int64
    let growBase: String?
    let issueCount: Int
    let scannedAt: Date
}

// MARK: - 快照存储

enum DiskOverviewStore {
    nonisolated(unsafe) static var directoryOverride: String?

    static var directory: String {
        directoryOverride ?? NSHomeDirectory() + "/Library/Application Support/Sweep/disk-snapshots"
    }

    static func dayString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    static func loadLatest(before today: String) -> (String, [String: Int64])? {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? [])
            .filter { $0.hasSuffix(".json") && String($0.dropLast(5)) < today }
            .sorted()
        guard let last = names.last,
              let data = FileManager.default.contents(atPath: directory + "/" + last),
              let map = try? JSONDecoder().decode([String: Int64].self, from: data) else { return nil }
        return (String(last.dropLast(5)), map)
    }

    static func save(day: String, map: [String: Int64]) {
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(map).write(
            to: URL(fileURLWithPath: directory + "/" + day + ".json"), options: .atomic)
    }
}

// MARK: - glob 辅助

private func diskOverviewGlob(_ pattern: String) -> [String] {
    var result = glob_t()
    let status = pattern.withCString { glob($0, GLOB_NOSORT, nil, &result) }
    guard status == 0 else { globfree(&result); return [] }
    defer { globfree(&result) }
    return (0..<Int(result.gl_matchc)).compactMap { index in
        guard let pointer = result.gl_pathv[index] else { return nil }
        return String(cString: pointer)
    }
}

private func diskOverviewExists(_ path: String) -> Bool {
    var value = stat()
    return lstat(path, &value) == 0
}

// MARK: - 计算引擎

enum DiskOverviewCalculator {
    static func compute(home: String = NSHomeDirectory(),
                        now: () -> Date = { Date() }) -> DiskOverviewResult {
        let date = now()
        let day = DiskOverviewStore.dayString(date)
        let disk = Sizing.disk()
        let total = disk.total
        let free = disk.free
        let used = max(0, total - free)

        let lib = home + "/Library"
        let top = ((try? FileManager.default.contentsOfDirectory(atPath: home)) ?? []).sorted().map { home + "/" + $0 }
        let libKids = ((try? FileManager.default.contentsOfDirectory(atPath: lib)) ?? []).sorted().map { lib + "/" + $0 }
        let sysRoots = ["/Applications", "/opt/homebrew", "/usr/local"].filter { diskOverviewExists($0) }

        // 二级子目录：让「应用数据 / 其他应用缓存」能下钻到具体是谁在吃空间
        let cacheRoot = lib + "/Caches"
        let appSupportRoot = lib + "/Application Support"
        let containersRoot = lib + "/Containers"
        let cacheKids = ((try? FileManager.default.contentsOfDirectory(atPath: cacheRoot)) ?? []).sorted().map { cacheRoot + "/" + $0 }
        let appSupportKids = ((try? FileManager.default.contentsOfDirectory(atPath: appSupportRoot)) ?? []).sorted().map { appSupportRoot + "/" + $0 }
        let containersKids = ((try? FileManager.default.contentsOfDirectory(atPath: containersRoot)) ?? []).sorted().map { containersRoot + "/" + $0 }

        var sizes: [String: Int64] = [:]
        let lock = NSLock()
        var seenJob = Set<String>()
        let jobs = (libKids + cacheKids + appSupportKids + containersKids + top.filter { $0 != lib } + sysRoots)
            .filter { seenJob.insert($0).inserted }
        DispatchQueue.concurrentPerform(iterations: jobs.count) { index in
            let path = jobs[index]
            let bytes = Sizer.allocated(path)
            lock.lock()
            sizes[path] = bytes
            lock.unlock()
        }
        var libStat = stat()
        let libOwn = lstat(lib, &libStat) == 0 ? Int64(libStat.st_blocks) * 512 : 0
        sizes[lib] = libKids.reduce(libOwn) { $0 + (sizes[$1] ?? 0) }

        func measured(_ path: String) -> Int64 { sizes[path] ?? Sizer.allocated(path) }
        func age(_ path: String) -> TimeInterval {
            var value = stat()
            guard lstat(path, &value) == 0 else { return 0 }
            return date.timeIntervalSince1970 - Double(value.st_mtimespec.tv_sec)
        }
        func patterns(_ list: [String]) -> [String] {
            list.flatMap { diskOverviewGlob(home + "/" + $0) }
        }
        func existing(_ relative: String) -> [String] {
            let path = home + "/" + relative
            return diskOverviewExists(path) ? [path] : []
        }

        struct Claim { let id: String; let paths: [String] }
        var claims: [Claim] = []

        let hour: TimeInterval = 3600
        struct Rule {
            let id: String
            let minAge: TimeInterval
            let minSize: Int64
            let find: () -> [String]
        }
        let rules: [Rule] = [
            Rule(id: "upd", minAge: 6 * hour, minSize: 1_000_000) {
                patterns([
                    "Library/Caches/*-updater/update.zip",
                    "Library/Caches/*-updater/pending",
                    "Library/Caches/*.ShipIt/update.*",
                    "Library/Caches/*/org.sparkle-project.Sparkle",
                    "Library/Containers/*/Data/Library/Caches/*/org.sparkle-project.Sparkle",
                ])
            },
            Rule(id: "crx", minAge: 6 * hour, minSize: 0) {
                patterns(["Library/Application Support/Google/GoogleUpdater/crx_cache/*"])
            },
            Rule(id: "vsix", minAge: 6 * hour, minSize: 0) {
                existing("Library/Application Support/Code/CachedExtensionVSIXs")
            },
            Rule(id: "ext", minAge: 0, minSize: 0) {
                OrphanExtensions.detect(home: home).map(\.path)
            },
            Rule(id: "npm", minAge: 0, minSize: 0) { existing(".npm/_cacache") },
            Rule(id: "pip", minAge: 0, minSize: 0) { existing("Library/Caches/pip") },
            Rule(id: "uv", minAge: 0, minSize: 0) { existing(".cache/uv") },
            Rule(id: "brew", minAge: 0, minSize: 0) { patterns(["Library/Caches/Homebrew/*"]) },
        ]
        for rule in rules {
            let found = rule.find().filter { rule.minAge == 0 || age($0) > rule.minAge }
            let kept = found.filter { measured($0) >= rule.minSize }
            if !kept.isEmpty { claims.append(Claim(id: rule.id, paths: kept)) }
        }

        // 陈旧的下载：30 天未动且单项 150 MB 以上，归入「由你决定」
        let downloads = home + "/Downloads"
        let staleDownloads = ((try? FileManager.default.contentsOfDirectory(atPath: downloads)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .map { downloads + "/" + $0 }
            .filter { age($0) > 30 * 86400 && measured($0) >= 150_000_000 }
        if !staleDownloads.isEmpty { claims.append(Claim(id: "dl", paths: staleDownloads.sorted())) }

        // AI 资产：只识别、只量大小，只统计不清理
        let assets = AIAssets.detect(home: home)
        let manualGroups: [(String, [String])] = [
            ("agentvm", ["虚拟机"]),
            ("agentcache", ["应用缓存", "运行时"]),
            ("llm", ["本地模型"]),
        ]
        for (id, groups) in manualGroups {
            let paths = assets.filter { groups.contains($0.group) }.map(\.path)
            if !paths.isEmpty { claims.append(Claim(id: id, paths: paths)) }
        }

        let meta: [String: (String, DiskSliceKind, DiskSliceTier, String)] = [
            "upd": ("更新缓存", .caches, .auto, "Sparkle 更新的下载与待安装缓存，下次检查更新会重建"),
            "crx": ("浏览器组件缓存", .caches, .auto, "GoogleUpdater 下载的组件包缓存，可重新获取"),
            "vsix": ("扩展安装包缓存", .caches, .auto, "VS Code 下载的扩展 VSIX 包，安装后可重新下载"),
            "ext": ("旧版编辑器扩展", .caches, .auto, "extensions.json 已不再引用的旧版本扩展目录，可在「残留清理」页逐项确认"),
            "npm": ("npm 下载缓存", .caches, .auto, "内容地址缓存，不影响项目依赖"),
            "pip": ("pip 下载缓存", .caches, .auto, "wheel 与下载缓存，可重新获取"),
            "uv": ("uv 缓存", .caches, .auto, "下载与构建缓存，可重新生成"),
            "brew": ("Homebrew 下载缓存", .caches, .auto, "下载的 bottles，保留已安装软件"),
            "dl": ("陈旧下载", .content, .decide, "30 天未动且大于 150 MB 的下载项，移入废纸篓前请看一眼"),
            "agentvm": ("AI 虚拟机镜像", .tools, .manual, "bundle 内含会话数据盘，删除会丢什么尚未查清，只统计"),
            "agentcache": ("AI 应用缓存", .caches, .manual, "AI 应用的下载缓存与运行时，可能含会话状态，只统计"),
            "llm": ("本地模型", .tools, .manual, "HuggingFace / Ollama / LM Studio 模型，删除后需重新下载，只统计"),
        ]

        var slices: [DiskSlice] = []
        var snapshot: [String: Int64] = [:]
        for claim in claims {
            let bytes = claim.paths.reduce(Int64(0)) { $0 + measured($1) }
            let m = meta[claim.id] ?? (claim.id, .content, .info, "")
            var claimSizes: [String: Int64] = [:]
            for path in claim.paths { claimSizes[path] = measured(path) }
            slices.append(DiskSlice(id: claim.id, label: m.0, bytes: bytes, kind: m.1,
                                    tier: m.2, detail: m.3, paths: claim.paths, sizes: claimSizes))
            snapshot[claim.id] = bytes
        }

        let claimedPaths = claims.flatMap { $0.paths }
        func under(_ path: String, _ roots: [String]) -> Bool {
            roots.contains { path == $0 || path.hasPrefix($0 + "/") }
        }
        func residual(_ roots: [String], excluding excl: [String] = []) -> Int64 {
            roots.reduce(Int64(0)) { $0 + measured($1) }
                - excl.reduce(Int64(0)) { $0 + measured($1) }
                - claimedPaths.filter { under($0, roots) && !under($0, excl) }
                    .reduce(Int64(0)) { $0 + measured($1) }
        }
        func add(_ id: String, _ label: String, _ kind: DiskSliceKind,
                 _ detail: String, _ bytes: Int64, paths: [String] = [],
                 sizes: [String: Int64] = [:], tier: DiskSliceTier = .info) {
            let value = max(0, bytes)
            slices.append(DiskSlice(id: id, label: label, bytes: value, kind: kind,
                                    tier: tier, detail: detail, paths: paths, sizes: sizes))
            snapshot[id] = value
        }

        /// 把一组子路径按实测大小降序整理成 (paths, sizes)，供聚合块下钻。
        func ranked(_ children: [String]) -> (paths: [String], sizes: [String: Int64]) {
            var dict: [String: Int64] = [:]
            for child in children where diskOverviewExists(child) {
                let b = measured(child)
                if b > 0 { dict[child] = b }
            }
            let sorted = dict.sorted { $0.value > $1.value }.map(\.key)
            return (sorted, dict)
        }

        let named = Set(["Library", "Applications", "Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music"])
        let hidden = top.filter { ($0 as NSString).lastPathComponent.hasPrefix(".") }
        // 注意：top 里是完整路径，必须用 basename 比对，否则 Library/文稿/下载会被错误并入「其他主目录」造成重复计数。
        let codeRoots = top.filter { !hidden.contains($0) && !named.contains(($0 as NSString).lastPathComponent) }

        let photoRank = ranked([home + "/Pictures", home + "/Movies", home + "/Music"])
        add("photo", "照片与影片", .content, "~/Pictures、~/Movies、~/Music 的实际占用",
            residual([home + "/Pictures", home + "/Movies", home + "/Music"]),
            paths: photoRank.paths, sizes: photoRank.sizes)
        let docRank = ranked([home + "/Documents", home + "/Desktop", home + "/Downloads"])
        add("docs", "文稿与下载", .content, "~/Documents、~/Desktop、~/Downloads，已扣除认定的缓存",
            residual([home + "/Documents", home + "/Desktop", home + "/Downloads"]),
            paths: docRank.paths, sizes: docRank.sizes)
        let codeRank = ranked(codeRoots)
        add("code", "其他主目录条目", .content, "主目录下除系统文件夹与隐藏条目之外的空间，含项目目录与数据目录",
            residual(codeRoots),
            paths: codeRank.paths, sizes: codeRank.sizes)
        let dotRank = ranked(hidden)
        add("dot", "隐藏配置", .tools, "主目录下的点目录，含开发工具缓存与 agent 数据（点开看是谁）",
            residual(hidden), paths: dotRank.paths, sizes: dotRank.sizes)
        let appdataRank = ranked(libKids.filter { $0 != lib + "/Caches" })
        add("appdata", "应用数据", .tools, "~/Library 中除缓存外的空间，含应用支持数据与容器（点开看是谁）",
            residual([lib], excluding: [lib + "/Caches"]),
            paths: appdataRank.paths, sizes: appdataRank.sizes)
        let appcRank = ranked(cacheKids)
        add("appc", "其他应用缓存", .caches, "~/Library/Caches 中未被规则单独认定的部分（点开看是谁）",
            residual([lib + "/Caches"]), paths: appcRank.paths, sizes: appcRank.sizes)
        add("apps", "应用程序", .tools, "/Applications 与 ~/Applications",
            (sizes["/Applications"] ?? 0) + measured(home + "/Applications"), paths: ["/Applications"])
        add("devenv", "开发环境", .tools, "Homebrew 与 /usr/local",
            (sizes["/opt/homebrew"] ?? 0) + (sizes["/usr/local"] ?? 0),
            paths: ["/opt/homebrew", "/usr/local"])
        add("free", "可用空间", .free, "卷上当前可用的空间", free)

        let others = slices.filter { $0.id != "free" }.reduce(Int64(0)) { $0 + $1.bytes }
        add("sysdata", "系统数据", .system, "系统卷上未归入上面各类的空间（已用 − 其他各块）",
            max(0, used - others))
        let overcount = max(0, others - used)

        var growBase: String?
        if let (baseDay, base) = DiskOverviewStore.loadLatest(before: day) {
            growBase = baseDay
            for index in slices.indices {
                if let previous = base[slices[index].id],
                   slices[index].bytes - previous > 50_000_000 {
                    slices[index].grow = slices[index].bytes - previous
                }
            }
        }
        DiskOverviewStore.save(day: day, map: snapshot)

        let order: [DiskSliceKind] = [.free, .content, .tools, .system, .caches, .unknown]
        slices.sort { lhs, rhs in
            let l = order.firstIndex(of: lhs.kind) ?? 99
            let r = order.firstIndex(of: rhs.kind) ?? 99
            return l == r ? lhs.bytes > rhs.bytes : l < r
        }

        return DiskOverviewResult(slices: slices, total: total, used: used, free: free,
                                  overcount: overcount, growBase: growBase,
                                  issueCount: 0, scannedAt: date)
    }
}

// MARK: - 引擎

final class DiskOverviewEngine: ObservableObject {
    @Published private(set) var slices: [DiskSlice] = []
    @Published private(set) var scanning = false
    @Published private(set) var scannedAt: Date?
    @Published private(set) var growBase: String?
    @Published private(set) var total: Int64 = 0
    @Published private(set) var used: Int64 = 0
    @Published private(set) var freeBytes: Int64 = 0
    @Published private(set) var overcount: Int64 = 0

    var entries: [DiskEntry] {
        slices.filter { $0.bytes > 0 && $0.kind != .free }.map { slice in
            DiskEntry(id: slice.id, name: slice.label,
                      path: slice.paths.first ?? "slice://\(slice.id)",
                      size: slice.bytes, allocated: slice.bytes, isDirectory: true)
        }
    }

    func slice(for id: String) -> DiskSlice? { slices.first { $0.id == id } }

    func scan() {
        guard !scanning else { return }
        scanning = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = DiskOverviewCalculator.compute()
            DispatchQueue.main.async {
                self.slices = result.slices
                self.total = result.total
                self.used = result.used
                self.freeBytes = result.free
                self.overcount = result.overcount
                self.growBase = result.growBase
                self.scannedAt = result.scannedAt
                self.scanning = false
            }
        }
    }
}

// MARK: - 视图（嵌入磁盘分析模块，不新增模块）

struct DiskOverviewView: View {
    @ObservedObject var engine: DiskOverviewEngine
    @State private var selectedID: String?

    private var selected: DiskSlice? { engine.slice(for: selectedID ?? "") }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s200) {
            summary
            if engine.scanning {
                Panel {
                    HStack(spacing: Space.s75) {
                        ProgressView().controlSize(.small)
                        Text("正在把整块盘切成互不重叠的块…").font(Typo.f(Typo.xs)).foregroundStyle(Theme.textMuted)
                    }
                }
            }
            if !engine.entries.isEmpty {
                Panel {
                    VStack(alignment: .leading, spacing: Space.s100) {
                        GroupTitle(text: "全盘分布", trailing: "点色块看明细")
                        TreemapView(entries: engine.entries) { entry in
                            selectedID = entry.id
                        }
                        .frame(height: 260)
                    }
                }
            }
            sliceList
            if let selected { detail(selected) }
        }
        .onAppear { if engine.slices.isEmpty && !engine.scanning { engine.scan() } }
    }

    private var summary: some View {
        Panel {
            VStack(alignment: .leading, spacing: Space.s100) {
                HStack(spacing: Space.s300) {
                    metric("卷总量", engine.total)
                    metric("已用", engine.used)
                    metric("可用", engine.freeBytes)
                    if let base = engine.growBase {
                        Tag(text: "对比 \(base)", tone: .neutral)
                    }
                }
                if engine.overcount > 0 {
                    HStack(alignment: .top, spacing: Space.s50) {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                        Text("分类合计比卷已用多 \(engine.overcount.sizeText)，存在口径重叠（稀疏文件、系统卷等），这些数字仅供参考。")
                            .font(Typo.f(Typo.xs)).foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func metric(_ label: String, _ value: Int64) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Typo.f(Typo.xs)).foregroundStyle(Theme.textMuted)
            Text(value.sizeText).font(Typo.mono(Typo.sm, .medium)).foregroundStyle(Theme.textPrimary)
        }
    }

    private var sliceList: some View {
        Panel(padding: Space.s75) {
            VStack(spacing: 0) {
                ForEach(Array(engine.slices.enumerated()), id: \.element.id) { index, slice in
                    Button { selectedID = slice.id } label: {
                        HStack(spacing: Space.s100) {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(DiskSlicePalette.color(for: slice.kind))
                                .frame(width: 8, height: 8)
                            Text(slice.label).font(Typo.f(Typo.sm)).foregroundStyle(Theme.textPrimary)
                            Tag(text: slice.tier.label, tone: .neutral)
                            if let grow = slice.grow {
                                Text("↑ \(grow.sizeText)").font(Typo.f(Typo.xs)).foregroundStyle(Theme.accentDanger)
                            }
                            Spacer()
                            Text(slice.bytes.sizeText).font(Typo.mono(Typo.xs)).foregroundStyle(Theme.textSecondary)
                        }
                        .padding(.horizontal, Space.s100)
                        .padding(.vertical, Space.s75)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if index < engine.slices.count - 1 {
                        Rectangle().fill(Theme.border).frame(height: 1).padding(.leading, Space.s100)
                    }
                }
            }
        }
    }

    private func detail(_ slice: DiskSlice) -> some View {
        Panel {
            VStack(alignment: .leading, spacing: Space.s100) {
                HStack(spacing: Space.s75) {
                    Text(slice.label).font(Typo.f(Typo.base, .semibold)).foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Text(slice.bytes.sizeText).font(Typo.mono(Typo.sm, .medium)).foregroundStyle(Theme.textSecondary)
                    Button("关闭") { selectedID = nil }
                        .buttonStyle(.plain).font(Typo.f(Typo.xs)).foregroundStyle(Theme.textMuted)
                }
                Text(slice.detail).font(Typo.f(Typo.xs)).foregroundStyle(Theme.textSecondary)
                if slice.tier == .manual {
                    Text("只统计，不提供清理入口：这些内容删除后需要重新下载，或可能含尚未查清的会话数据。请在「清理」页按类别自行确认。")
                        .font(Typo.f(Typo.xs)).foregroundStyle(Theme.textMuted)
                }
                ForEach(slice.paths.prefix(20), id: \.self) { path in
                    HStack(spacing: Space.s75) {
                        Text(short(path)).font(Typo.mono(Typo.xs)).foregroundStyle(Theme.textPrimary)
                            .lineLimit(1).truncationMode(.middle)
                        if let bytes = slice.sizes[path] {
                            Text(bytes.sizeText).font(Typo.mono(Typo.xs)).foregroundStyle(Theme.textSecondary)
                        }
                        Spacer(minLength: Space.s100)
                        SweepButton(.quiet, title: "显示") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                        }
                    }
                }
                if slice.paths.count > 20 {
                    Text("另有 \(slice.paths.count - 20) 项未列出")
                        .font(Typo.f(Typo.xs)).foregroundStyle(Theme.textMuted)
                }
            }
        }
    }

    private func short(_ path: String) -> String {
        path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

private enum DiskSlicePalette {
    static func color(for kind: DiskSliceKind) -> Color {
        switch kind {
        case .free: return .green
        case .content: return .blue
        case .tools: return .purple
        case .system: return .gray
        case .caches: return .orange
        case .unknown: return .secondary
        }
    }
}
