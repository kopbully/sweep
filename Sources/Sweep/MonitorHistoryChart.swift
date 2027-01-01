import SwiftUI

/// 监控历史趋势图：带网格、刻度与统计的折线图。
/// 只负责展示 MonitorHistoryStore 读出的序列，不读取或删除任何文件。
struct MonitorHistoryChart: View {
    let series: MonitorSeries
    let metric: MonitorMetric
    let color: Color
    let range: MonitorRange

    private var ceiling: Double {
        let maxV = series.maxValue ?? 0
        return maxV > 0 ? maxV * 1.15 : 1
    }

    private func label(_ value: Double) -> String {
        if metric.isRatio { return String(format: "%.0f%%", value * 100) }
        if value >= 1_048_576 { return String(format: "%.1f MB/s", value / 1_048_576) }
        if value >= 1024 { return String(format: "%.0f KB/s", value / 1024) }
        return String(format: "%.0f B/s", value)
    }

    private var axisLabels: [String] {
        switch range {
        case .m1: return ["-60 秒", "-30 秒", "现在"]
        case .m5: return ["-5 分", "-2.5 分", "现在"]
        case .h1: return ["-1 小时", "-30 分", "现在"]
        case .d1: return ["-24 小时", "-12 小时", "现在"]
        case .d7: return ["-7 天", "-3.5 天", "现在"]
        }
    }

    var body: some View {
        VStack(spacing: Space.s100) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(label(ceiling)).font(Typo.f(Typo.xs)).foregroundStyle(Theme.textMuted)
                    Spacer()
                    Text(label(ceiling / 2)).font(Typo.f(Typo.xs)).foregroundStyle(Theme.textMuted)
                    Spacer()
                    Text(label(0)).font(Typo.f(Typo.xs)).foregroundStyle(Theme.textMuted)
                }
                .frame(width: 68, alignment: .trailing)

                chart
                    .frame(height: 150)
                    .overlay {
                        if series.isEmpty {
                            Text("正在积累历史数据…")
                                .font(Typo.f(Typo.sm))
                                .foregroundStyle(Theme.textMuted)
                        }
                    }
            }

            HStack {
                ForEach(axisLabels, id: \.self) { text in
                    Text(text)
                        .font(Typo.f(Typo.xs))
                        .foregroundStyle(Theme.textMuted)
                    if text != axisLabels.last { Spacer() }
                }
            }
            .padding(.leading, 76)

            stats
        }
    }

    private var chart: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            guard w > 1, h > 1 else { return }

            for i in 0...4 {
                let y = CGFloat(i) / 4 * h
                var grid = Path()
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: w, y: y))
                ctx.stroke(grid,
                           with: .color(Theme.textMuted.opacity(i == 4 ? 0.28 : 0.13)),
                           style: StrokeStyle(lineWidth: 1))
            }

            guard series.values.count > 1 else { return }
            let pts = series.values.enumerated().map { i, value -> CGPoint in
                let x = CGFloat(i) / CGFloat(series.values.count - 1) * w
                let y = h - CGFloat(min(max(value / ceiling, 0), 1)) * h
                return CGPoint(x: x, y: y)
            }

            var line = Path()
            line.addLines(pts)
            var area = Path()
            area.addLines(pts)
            area.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: h))
            area.addLine(to: CGPoint(x: pts[0].x, y: h))
            area.closeSubpath()
            ctx.fill(area, with: .linearGradient(
                Gradient(colors: [color.opacity(0.32), color.opacity(0.02)]),
                startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: h)))
            ctx.stroke(line, with: .color(color),
                       style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))

            let last = pts[pts.count - 1]
            ctx.fill(Path(ellipseIn: CGRect(x: last.x - 5, y: last.y - 5, width: 10, height: 10)),
                     with: .color(color.opacity(0.22)))
            ctx.fill(Path(ellipseIn: CGRect(x: last.x - 2.5, y: last.y - 2.5, width: 5, height: 5)),
                     with: .color(color))
        }
    }

    private var stats: some View {
        HStack(spacing: Space.s200) {
            stat("最低", series.minValue.map(label) ?? "—")
            stat("平均", series.avgValue.map(label) ?? "—")
            stat("最高", series.maxValue.map(label) ?? "—")
            Spacer()
            Text("\(series.sampleCount) 个采样点")
                .font(Typo.f(Typo.xs))
                .foregroundStyle(Theme.textMuted)
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(Typo.f(Typo.xs)).foregroundStyle(Theme.textMuted)
            Text(value).font(Typo.f(Typo.sm, .medium)).monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
        }
    }
}
