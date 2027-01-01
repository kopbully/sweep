import SwiftUI
import AppKit

// MARK: - Mole 只读诊断：共享数据源
//
// Mole (GPL-3.0) 不再单独成页。它的三个只读数据源按职责注入 Sweep 原有模块：
//   · 监控      → 硬件规格、核心构成、各挂载卷的 SMART 与外接识别
//   · 磁盘分析  → 当前子树的大文件速览、文件总数、最后访问时间
//   · 卸载      → 应用清单交叉校验，补出常规扫描路径之外的遗漏项
// 进程列表、内存曲线、磁盘占用、体积占比等 Sweep 已有的能力一律不重复实现。
//
// 单例缓存：同一份快照在多个页面间共享，避免每次切页都重新拉起后端进程。

@MainActor
final class MoleDiagnostics: ObservableObject {
    static let shared = MoleDiagnostics()

    @Published private(set) var status: MoleStatusSnapshot?
    @Published private(set) var statusMessage: String?
    @Published private(set) var loadingStatus = false
    @Published private(set) var versionText: String?

    @Published private(set) var analysis: MoleAnalyzeResult?
    @Published private(set) var analysisPath: String?
    @Published private(set) var analysisMessage: String?
    @Published private(set) var loadingAnalysis = false

    @Published private(set) var apps: [MoleAppRecord] = []
    @Published private(set) var appsMessage: String?
    @Published private(set) var loadingApps = false

    private var statusLoaded = false
    private var appsLoaded = false

    var available: Bool { MoleBackend.isAvailable }

    func loadStatus(force: Bool = false) async {
        guard available else {
            statusMessage = MoleBridgeError.backendMissing.errorDescription
            return
        }
        guard !loadingStatus else { return }
        if statusLoaded && !force { return }
        loadingStatus = true
        defer { loadingStatus = false }
        do {
            status = try await MoleBridge.status()
            statusLoaded = true
            statusMessage = nil
            if versionText == nil { versionText = await MoleBridge.version() }
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func loadApps(force: Bool = false) async {
        guard available else {
            appsMessage = MoleBridgeError.backendMissing.errorDescription
            return
        }
        guard !loadingApps else { return }
        if appsLoaded && !force { return }
        loadingApps = true
        defer { loadingApps = false }
        do {
            apps = try await MoleBridge.installedApps()
            appsLoaded = true
            appsMessage = nil
        } catch {
            appsMessage = error.localizedDescription
        }
    }

    func analyze(path: String) async {
        guard available else {
            analysisMessage = MoleBridgeError.backendMissing.errorDescription
            return
        }
        guard !loadingAnalysis else { return }
        loadingAnalysis = true
        defer { loadingAnalysis = false }
        do {
            let result = try await MoleBridge.analyze(path: path)
            analysis = result
            analysisPath = path
            analysisMessage = nil
        } catch {
            analysis = nil
            analysisPath = nil
            analysisMessage = error.localizedDescription
        }
    }

    func clearAnalysis() {
        analysis = nil
        analysisPath = nil
        analysisMessage = nil
    }
}

// MARK: - 监控页：硬件与卷健康

struct MoleHardwareCard: View {
    @ObservedObject var diag: MoleDiagnostics
    @State private var showingLicense = false

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: Space.s100) {
                header
                Divider()
                if diag.loadingStatus && diag.status == nil {
                    HStack(spacing: Space.s100) {
                        ProgressView().controlSize(.small)
                        Text("正在读取硬件快照…")
                            .font(Typo.f(Typo.xs)).foregroundStyle(Theme.textSecondary)
                    }
                } else if let snapshot = diag.status {
                    hardwareBody(snapshot)
                    Divider().padding(.vertical, Space.s50)
                    volumesBody(snapshot)
                } else {
                    VStack(alignment: .leading, spacing: Space.s75) {
                        Text(diag.statusMessage ?? "暂无硬件快照")
                            .font(Typo.f(Typo.xs)).foregroundStyle(Theme.textSecondary)
                        if diag.statusMessage != nil {
                            SweepButton(.quiet, title: "重试", systemImage: "arrow.clockwise") {
                                Task { await diag.loadStatus(force: true) }
                            }
                        }
                    }
                }
                footnote
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(isPresented: $showingLicense) {
            MoleLicenseSheet(isPresented: $showingLicense)
        }
    }

    private var header: some View {
        HStack(spacing: Space.s100) {
            GroupTitle(text: "硬件与卷健康", trailing: "Mole 只读诊断")
            Spacer(minLength: Space.s100)
            if let version = diag.versionText {
                Tag(text: version, tone: .neutral)
            }
            SweepButton(.quiet, title: "刷新", systemImage: "arrow.clockwise") {
                Task { await diag.loadStatus(force: true) }
            }
            .disabled(diag.loadingStatus)
        }
    }

    private func hardwareBody(_ s: MoleStatusSnapshot) -> some View {
        let h = s.hardware
        return VStack(alignment: .leading, spacing: Space.s75) {
            HStack(alignment: .top, spacing: Space.s300) {
                VStack(alignment: .leading, spacing: Space.s50) {
                    MoleInfoRow(label: "机型", value: h?.model)
                    MoleInfoRow(label: "处理器", value: h?.cpuModel)
                    MoleInfoRow(label: "核心", value: moleCoreText(s.cpu))
                    MoleInfoRow(label: "内存", value: h?.totalRAM)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: Space.s50) {
                    MoleInfoRow(label: "内置磁盘", value: h?.diskSize)
                    MoleInfoRow(label: "系统版本", value: h?.osVersion)
                    MoleInfoRow(label: "运行时长", value: s.uptime)
                    MoleInfoRow(label: "进程总数", value: s.procs.map { "\($0)" })
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let message = s.healthScoreMsg, !message.isEmpty {
                HStack(spacing: Space.s75) {
                    Image(systemName: "stethoscope").font(.system(size: 11))
                    Text("Mole 诊断：\(message)").lineLimit(2)
                    Spacer(minLength: Space.s100)
                    if let score = s.healthScore {
                        Tag(text: "\(score) 分", tone: score >= 80 ? .accent : .warn)
                    }
                }
                .font(Typo.f(Typo.xs))
                .foregroundStyle(Theme.textSecondary)
                .padding(.top, Space.s50)
            }
        }
    }

    private func volumesBody(_ s: MoleStatusSnapshot) -> some View {
        let disks = s.disks ?? []
        return VStack(alignment: .leading, spacing: Space.s75) {
            GroupTitle(text: "卷与 SMART", trailing: disks.isEmpty ? nil : "\(disks.count) 个挂载点")
            if disks.isEmpty {
                Text("本次快照未返回卷信息。")
                    .font(Typo.f(Typo.xs)).foregroundStyle(Theme.textMuted)
            } else {
                ForEach(disks) { disk in
                    HStack(spacing: Space.s75) {
                        Image(systemName: disk.external == true ? "externaldrive" : "internaldrive")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textMuted)
                        Text(disk.mount ?? disk.device ?? "未知卷")
                            .font(Typo.mono(Typo.xs))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1).truncationMode(.middle)
                        if disk.external == true { Tag(text: "外接", tone: .neutral) }
                        Spacer(minLength: Space.s100)
                        if let used = disk.used, let total = disk.total {
                            Text("\(Int64(used).bytesText) / \(Int64(total).bytesText)")
                                .font(Typo.mono(Typo.xs))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Tag(text: moleSmartText(disk.smartStatus), tone: moleSmartTone(disk.smartStatus))
                    }
                }
            }
        }
    }

    private var footnote: some View {
        HStack(spacing: Space.s75) {
            Text("数据来自随包 Mole 的只读快照；所有清理、卸载与优化仍由 Sweep 原生模块执行。")
                .font(Typo.f(Typo.xs))
                .foregroundStyle(Theme.textMuted)
            Spacer(minLength: Space.s100)
            Button("许可与源码") { showingLicense = true }
                .buttonStyle(.plain)
                .font(Typo.f(Typo.xs))
        }
        .padding(.top, Space.s50)
    }
}

// MARK: - 磁盘分析页：当前子树的补充洞察

struct MoleInsightPanel: View {
    @ObservedObject var diag: MoleDiagnostics
    let currentPath: String

    private var isCurrent: Bool { diag.analysisPath == currentPath }

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: Space.s100) {
                HStack(spacing: Space.s100) {
                    GroupTitle(text: "Mole 洞察", trailing: "只读 · 不改动任何文件")
                    Spacer(minLength: Space.s100)
                    if diag.loadingAnalysis { ProgressView().controlSize(.small) }
                    SweepButton(.quiet, title: "分析当前目录", systemImage: "sparkle.magnifyingglass") {
                        Task { await diag.analyze(path: currentPath) }
                    }
                    .disabled(diag.loadingAnalysis)
                    if diag.analysis != nil {
                        SweepButton(.quiet, title: "收起", systemImage: "chevron.up") {
                            diag.clearAnalysis()
                        }
                    }
                }
                Divider()
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var content: some View {
        if diag.loadingAnalysis {
            HStack(spacing: Space.s100) {
                Skeleton(height: 10, width: 180)
                Text("正在扫描整个子树…")
                    .font(Typo.f(Typo.xs)).foregroundStyle(Theme.textSecondary)
                Spacer()
            }
        } else if let message = diag.analysisMessage {
            Text(message)
                .font(Typo.f(Typo.xs)).foregroundStyle(Theme.accentWarn)
        } else if let result = diag.analysis, isCurrent {
            resultBody(result)
        } else if let result = diag.analysis {
            Text("当前展示的是 \(moleShortPath(result.path ?? diag.analysisPath ?? "")) 的洞察。切回该目录，或重新分析当前目录。")
                .font(Typo.f(Typo.xs)).foregroundStyle(Theme.textSecondary)
        } else {
            Text("Sweep 已统计本层条目体积。需要跨层级的大文件速览、文件总数与最后访问时间时，点右侧做一次只读分析。")
                .font(Typo.f(Typo.xs)).foregroundStyle(Theme.textSecondary)
        }
    }

    private func resultBody(_ result: MoleAnalyzeResult) -> some View {
        let files = result.largeFiles ?? []
        let recent = (result.entries ?? []).filter { $0.lastAccess?.isEmpty == false }
        return VStack(alignment: .leading, spacing: Space.s100) {
            HStack(spacing: Space.s300) {
                moleMetric(title: "子树总大小", value: result.totalSize.map { Int64($0).bytesText } ?? "—")
                moleMetric(title: "文件总数", value: result.totalFiles.map { "\($0)" } ?? "—")
                moleMetric(title: "大文件", value: "\(files.count) 个")
                Spacer(minLength: 0)
            }
            if !files.isEmpty {
                GroupTitle(text: "子树内的大文件", trailing: "最多显示 6 项")
                VStack(spacing: Space.s25) {
                    ForEach(Array(files.prefix(6))) { file in
                        Button {
                            moleReveal(file.path)
                        } label: {
                            HStack(spacing: Space.s75) {
                                Image(systemName: "doc").font(.system(size: 10))
                                    .foregroundStyle(Theme.textMuted)
                                Text(file.name ?? "未命名")
                                    .font(Typo.f(Typo.xs))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                Text(moleShortPath(file.path ?? ""))
                                    .font(Typo.mono(Typo.xs))
                                    .foregroundStyle(Theme.textMuted)
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: Space.s75)
                                Text(file.size.map { Int64($0).bytesText } ?? "—")
                                    .font(Typo.mono(Typo.xs, .medium))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if !recent.isEmpty {
                GroupTitle(text: "最近访问", trailing: "本层条目")
                VStack(alignment: .leading, spacing: Space.s25) {
                    ForEach(Array(recent.prefix(3))) { entry in
                        HStack(spacing: Space.s75) {
                            Text(entry.name ?? "—")
                                .font(Typo.f(Typo.xs))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: Space.s75)
                            Text(moleShortTime(entry.lastAccess))
                                .font(Typo.mono(Typo.xs))
                                .foregroundStyle(Theme.textMuted)
                        }
                    }
                }
            }
        }
    }

    private func moleMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s25) {
            Text(title).font(Typo.f(Typo.xs)).foregroundStyle(Theme.textSecondary)
            Text(value).font(Typo.mono(Typo.sm, .semibold)).foregroundStyle(Theme.textPrimary)
        }
        .fixedSize()
    }
}

// MARK: - 卸载页：应用清单交叉校验

struct MoleCrossCheckPanel: View {
    @ObservedObject var diag: MoleDiagnostics
    let installed: [InstalledApp]

    /// Mole 清单里出现、但 Sweep 常规路径扫描没覆盖到的应用。只展示，不提供删除。
    private var extras: [MoleAppRecord] {
        let paths = Set(installed.map { moleNormalizedPath($0.path) })
        let names = Set(installed.map { $0.name.lowercased() })
        return diag.apps.filter { record in
            let path = moleNormalizedPath(record.path)
            if path.isEmpty { return false }
            return !paths.contains(path) && !names.contains(record.name.lowercased())
        }
    }

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: Space.s100) {
                HStack(spacing: Space.s100) {
                    GroupTitle(text: "清单交叉校验", trailing: "Mole 只读 · 不作为卸载依据")
                    Spacer(minLength: Space.s100)
                    if diag.loadingApps { ProgressView().controlSize(.small) }
                    SweepButton(.quiet, title: "重新校验", systemImage: "arrow.clockwise") {
                        Task { await diag.loadApps(force: true) }
                    }
                    .disabled(diag.loadingApps)
                }
                Divider()
                if let message = diag.appsMessage {
                    Text(message).font(Typo.f(Typo.xs)).foregroundStyle(Theme.accentWarn)
                } else if diag.apps.isEmpty && !diag.loadingApps {
                    Text("尚未读取 Mole 应用清单。")
                        .font(Typo.f(Typo.xs)).foregroundStyle(Theme.textSecondary)
                } else {
                    HStack(spacing: Space.s300) {
                        moleMetric(title: "Sweep 已列", value: "\(installed.count) 个")
                        moleMetric(title: "Mole 识别", value: "\(diag.apps.count) 个")
                        moleMetric(title: "仅 Mole 可见", value: "\(extras.count) 个")
                        Spacer(minLength: 0)
                    }
                    if extras.isEmpty {
                        Text("两边清单一致，没有发现常规路径之外的遗漏应用。")
                            .font(Typo.f(Typo.xs)).foregroundStyle(Theme.textMuted)
                    } else {
                        VStack(alignment: .leading, spacing: Space.s25) {
                            Text("以下应用未出现在 Sweep 的可卸载列表中，可能是系统内置或位于非常规路径，仅供核对：")
                                .font(Typo.f(Typo.xs)).foregroundStyle(Theme.textSecondary)
                            ForEach(Array(extras.prefix(5))) { record in
                                Button { moleReveal(record.path) } label: {
                                    HStack(spacing: Space.s75) {
                                        Image(systemName: "app.dashed").font(.system(size: 10))
                                            .foregroundStyle(Theme.textMuted)
                                        Text(record.name)
                                            .font(Typo.f(Typo.xs))
                                            .foregroundStyle(Theme.textPrimary)
                                            .lineLimit(1)
                                        Text(moleShortPath(record.path))
                                            .font(Typo.mono(Typo.xs))
                                            .foregroundStyle(Theme.textMuted)
                                            .lineLimit(1).truncationMode(.middle)
                                        Spacer(minLength: 0)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func moleMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s25) {
            Text(title).font(Typo.f(Typo.xs)).foregroundStyle(Theme.textSecondary)
            Text(value).font(Typo.mono(Typo.sm, .semibold)).foregroundStyle(Theme.textPrimary)
        }
        .fixedSize()
    }
}

// MARK: - 许可说明（挂在监控页，不单独占一个模块）

struct MoleLicenseSheet: View {
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s200) {
            Text("Mole 许可与源码")
                .font(Typo.f(Typo.xl, .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text("Sweep 采用 MIT 许可。Mole 采用 GPL-3.0，作为独立程序随本应用分发，未被链接或合并进 Sweep 源码；两者通过进程间 JSON 通信。Mole 只提供只读诊断，应用内的清理与卸载均由 Sweep 原生模块执行。")
                .font(Typo.f(Typo.sm))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Panel {
                GroupTitle(text: "随包文件")
                VStack(alignment: .leading, spacing: Space.s50) {
                    Text("Contents/Resources/Mole/LICENSE — GPL-3.0 全文")
                    Text("Contents/Resources/Mole/SOURCE.txt — 源码地址、版本与获取方式")
                    Text("Contents/Resources/ThirdParty/README.txt — 第三方归总说明")
                }
                .font(Typo.mono(Typo.xs))
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, Space.s75)
            }
            HStack {
                Spacer()
                SweepButton(.secondary, title: "关闭") { isPresented = false }
                SweepButton(.primary, title: "打开 LICENSE") { openLicense() }
            }
        }
        .padding(Space.s300)
        .frame(width: 560)
    }

    private func openLicense() {
        if let url = MoleBackend.licenseURL, FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.open(url)
        } else if let url = MoleBackend.sourceNoticeURL {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - 小组件与格式化

private struct MoleInfoRow: View {
    let label: String
    let value: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s75) {
            Text(label)
                .font(Typo.f(Typo.xs))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 58, alignment: .leading)
            Text(value?.isEmpty == false ? (value ?? "") : "—")
                .font(Typo.f(Typo.xs))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
        }
    }
}

private func moleCoreText(_ cpu: MoleCPU?) -> String {
    guard let cpu else { return "—" }
    if let p = cpu.pCoreCount, let e = cpu.eCoreCount, p + e > 0 {
        return "\(p) 性能核 + \(e) 能效核"
    }
    if let count = cpu.coreCount { return "\(count) 核" }
    return "—"
}

private func moleSmartText(_ status: String?) -> String {
    switch status?.lowercased() {
    case "verified", "ok", "passed", "normal", "supported": return "SMART 正常"
    case "failing", "failed", "error":                      return "SMART 异常"
    case "not supported", "unsupported":                    return "不支持"
    default:                                                return "SMART 未知"
    }
}

private func moleSmartTone(_ status: String?) -> TagTone {
    switch status?.lowercased() {
    case "verified", "ok", "passed", "normal", "supported": return .accent
    case "failing", "failed", "error":                      return .danger
    default:                                                return .neutral
    }
}

private func moleNormalizedPath(_ raw: String) -> String {
    guard !raw.isEmpty else { return "" }
    return URL(fileURLWithPath: raw.expandingTilde).standardizedFileURL.path
}

private func moleShortPath(_ raw: String) -> String {
    raw.replacingOccurrences(of: NSHomeDirectory(), with: "~")
}

private func moleShortTime(_ raw: String?) -> String {
    guard let raw, !raw.isEmpty else { return "—" }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    var date = formatter.date(from: raw)
    if date == nil {
        formatter.formatOptions = [.withInternetDateTime]
        date = formatter.date(from: raw)
    }
    guard let date else { return raw }
    let output = DateFormatter()
    output.dateStyle = .short
    output.timeStyle = .short
    output.locale = Locale(identifier: "zh_CN")
    return output.string(from: date)
}

private func moleReveal(_ raw: String?) {
    guard let raw, !raw.isEmpty else { return }
    let path = raw.expandingTilde
    guard FileManager.default.fileExists(atPath: path) else { return }
    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
}
