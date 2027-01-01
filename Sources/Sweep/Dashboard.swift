import SwiftUI
import AppKit

// MARK: - 首页 / 仪表盘
//
// 一屏回答三个问题：磁盘还能用多久、现在能清理多少、最近做过什么。
// 所有数字来自已有引擎（不另起扫描），点击卡片直达对应模块。

struct DashboardView: View {
    @ObservedObject var clean: CleanEngine
    @ObservedObject var system: SystemSampler
    @State private var recent: [OperationRecord] = []
    @State private var diskOverview: DiskOverviewResult?
    let navigate: (Module) -> Void

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        if h < 6 { return "夜深了" }
        if h < 11 { return "早上好" }
        if h < 14 { return "中午好" }
        if h < 18 { return "下午好" }
        return "晚上好"
    }

    private var dateText: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M 月 d 日 EEEE"
        return f.string(from: Date())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s300) {
                hero
                overviewRow
                quickActions
                bottomRow
            }
            .padding(Space.s300)
        }
        .background(Theme.bg)
        .onAppear {
            recent = Array(OperationHistory.load().prefix(5))
            if diskOverview == nil { diskOverview = DiskOverviewCalculator.compute() }
            if !clean.hasScanned && !clean.scanning { clean.scan(keepMessage: true) }
            system.start()
        }
        .onDisappear { system.stop() }
    }

    // MARK: 顶部欢迎 + 磁盘总览

    private var hero: some View {
        HStack(alignment: .center, spacing: Space.s300) {
            VStack(alignment: .leading, spacing: Space.s75) {
                Text(greeting).font(Typo.f(Typo.xxl, .semibold))
                Text(dateText + " · 本机运行，所有数据只留在这台 Mac")
                    .font(Typo.f(Typo.sm))
                    .foregroundStyle(Theme.textSecondary)
                HStack(spacing: Space.s75) {
                    Tag(text: "无遥测", icon: "hand.raised")
                    Tag(text: "本地扫描", icon: "internaldrive")
                    Tag(text: "全功能开放", icon: "checkmark.seal")
                }
                .padding(.top, Space.s50)
            }
            Spacer(minLength: Space.s200)
            diskGauge
        }
        .padding(Space.s300)
        .background(
            RoundedRectangle(cornerRadius: Radius.xxl, style: .continuous)
                .fill(Theme.surface)
                .overlay(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: Radius.xxl, style: .continuous)
                        .fill(LinearGradient(colors: [Theme.accent.opacity(0.07), .clear],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                }
        )
        .overlay(RoundedRectangle(cornerRadius: Radius.xxl, style: .continuous)
            .strokeBorder(Theme.border, lineWidth: 1))
        .shadow(color: Theme.shadow, radius: 14, y: 4)
    }

    private var diskGauge: some View {
        let total = diskOverview?.total ?? system.snapshot.diskTotalBytes
        let free = diskOverview?.free ?? system.snapshot.diskFreeBytes
        let usedRatio = total > 0 ? Double(total - free) / Double(total) : 0
        return HStack(spacing: Space.s200) {
            ZStack {
                GaugeRing(value: usedRatio, color: Theme.usageColor(usedRatio * 100), lineWidth: 9)
                    .frame(width: 78, height: 78)
                VStack(spacing: 0) {
                    Text(String(format: "%.0f%%", usedRatio * 100))
                        .font(Typo.f(Typo.lg, .bold))
                    Text("已用").font(Typo.f(Typo.xs)).foregroundStyle(Theme.textMuted)
                }
            }
            VStack(alignment: .leading, spacing: Space.s50) {
                Text("可用空间").font(Typo.f(Typo.xs)).foregroundStyle(Theme.textSecondary)
                Text(free > 0 ? free.bytesText : "采样中")
                    .font(Typo.f(Typo.xl, .semibold))
                    .foregroundStyle(Theme.usageColor(usedRatio * 100))
                Text(total > 0 ? "共 \(total.bytesText)" : "读取磁盘信息中")
                    .font(Typo.f(Typo.xs)).foregroundStyle(Theme.textMuted)
            }
        }
        .frame(minWidth: 210)
    }

    // MARK: 四个关键指标

    private var overviewRow: some View {
        HStack(spacing: Space.s200) {
            MetricCard(
                title: "可清理缓存",
                value: clean.hasScanned ? clean.totalSize.sizeText : (clean.scanning ? "扫描中…" : "待扫描"),
                caption: clean.hasScanned ? "\(clean.items.count) 项可回收" : "点击进入清理",
                glyph: "wind", tone: Theme.accent
            ) { navigate(.clean) }

            MetricCard(
                title: "重复文件",
                value: "—",
                caption: "逐字节校验 + 相似图片",
                glyph: "doc.on.doc", tone: Theme.accentWarn
            ) { navigate(.duplicates) }

            MetricCard(
                title: "大文件",
                value: "—",
                caption: "按体积排序，定位占空间文件",
                glyph: "doc.zipper", tone: Theme.accentDanger
            ) { navigate(.largeFiles) }

            MetricCard(
                title: "已卸载残留",
                value: "—",
                caption: "agent 残留 · 构建缓存",
                glyph: "arrow.3.trianglepath", tone: Theme.success
            ) { navigate(.leftovers) }
        }
    }

    // MARK: 快捷入口

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: Space.s100) {
            PageHeader("快捷入口", subtitle: "常用功能一步直达，完整能力仍在左侧各模块。")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Space.s100)], spacing: Space.s100) {
                ForEach(quickModules, id: \.self) { module in
                    QuickTile(module: module) { navigate(module) }
                }
            }
        }
    }

    private let quickModules: [Module] = [
        .agentProjects, .status, .analyze, .uninstall, .privacy, .optimize, .startup, .memory, .history
    ]

    // MARK: 底部：最近操作 + Pro 卡片

    private var bottomRow: some View {
        HStack(alignment: .top, spacing: Space.s200) {
            Panel {
                GroupTitle(text: "最近操作", trailing: "共 \(recent.count) 条")
                if recent.isEmpty {
                    HStack(spacing: Space.s75) {
                        Image(systemName: "clock.arrow.circlepath")
                            .foregroundStyle(Theme.textMuted)
                        Text("还没有操作记录。清理、卸载、移动文件后会出现在这里。")
                            .font(Typo.f(Typo.xs))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.top, Space.s100)
                } else {
                    VStack(spacing: 0) {
                        ForEach(recent) { record in
                            HStack(spacing: Space.s100) {
                                Image(systemName: record.kind.glyph)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.accent)
                                    .frame(width: 18)
                                Text(record.summary)
                                    .font(Typo.f(Typo.xs))
                                    .lineLimit(1)
                                Spacer()
                                if let bytes = record.bytes, bytes > 0 {
                                    Text(bytes.bytesText)
                                        .font(Typo.mono(Typo.xs))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                Text(record.rawTime)
                                    .font(Typo.f(Typo.xs))
                                    .foregroundStyle(Theme.textMuted)
                            }
                            .padding(.vertical, 6)
                            Divider().opacity(0.5)
                        }
                    }
                    .padding(.top, Space.s50)
                }
                HStack {
                    Spacer()
                    SweepButton(.quiet, title: "查看全部", systemImage: "arrow.right") { navigate(.history) }
                }
                .padding(.top, Space.s50)
            }
            .frame(maxWidth: .infinity)

            agentCard
                .frame(width: 300)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var agentCard: some View {
        VStack(alignment: .leading, spacing: Space.s100) {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(Theme.accent)
                Text("智能体项目")
                    .font(Typo.f(Typo.sm, .semibold))
                Spacer()
                Tag(text: "新", tone: .accent)
            }
            Text("识别 Claude Code、Codex、MCP、LangChain 等项目，检查遗漏并归类开发残留、散落文件和聊天文件。")
                .font(Typo.f(Typo.xs))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.s50)
            SweepButton(.primary, title: "分析智能体项目", systemImage: "arrow.right") {
                navigate(.agentProjects)
            }
        }
        .padding(Space.s200)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                .fill(LinearGradient(colors: [Theme.accentSoft, Theme.surface],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
            .strokeBorder(Theme.accent.opacity(0.25), lineWidth: 1))
    }
}

// MARK: - 子组件

private struct MetricCard: View {
    let title: String
    let value: String
    let caption: String
    let glyph: String
    let tone: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Space.s50) {
                HStack {
                    Image(systemName: glyph).font(.system(size: 13, weight: .medium))
                        .foregroundStyle(tone)
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.system(size: 10))
                        .foregroundStyle(Theme.textMuted)
                        .opacity(hovering ? 1 : 0)
                }
                Text(title).font(Typo.f(Typo.xs)).foregroundStyle(Theme.textSecondary)
                Text(value).font(Typo.f(Typo.lg, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(caption).font(Typo.f(Typo.xs)).foregroundStyle(Theme.textMuted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.s200)
            .frame(height: 128)
            .background(
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                    .fill(Theme.surface)
                    .overlay(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                            .fill(LinearGradient(colors: [tone.opacity(hovering ? 0.14 : 0.07), .clear],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
            )
            .overlay(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1))
            .shadow(color: Theme.shadow, radius: hovering ? 12 : 5, y: hovering ? 4 : 2)
            .offset(y: hovering ? -2 : 0)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct QuickTile: View {
    let module: Module
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s100) {
                Image(systemName: module.glyph)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 22)
                Text(module.title)
                    .font(Typo.f(Typo.sm, .medium))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.s100)
            .padding(.vertical, Space.s100)
            .background(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .fill(hovering ? Theme.accentSoft : Theme.surface)
            )
            .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(module.hint)
    }
}
