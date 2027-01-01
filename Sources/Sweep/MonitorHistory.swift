import Foundation

// MARK: - 历史数据模型

/// 监控历史的最小落盘点。时间统一用 Unix 秒，便于跨重启与跨时区比较。
struct MonitorPoint: Codable, Hashable {
    let t: TimeInterval
    let cpu: Double       // 0...1
    let mem: Double       // 0...1
    let netIn: Double     // bytes/s
    let netOut: Double    // bytes/s

    func value(_ metric: MonitorMetric) -> Double {
        switch metric {
        case .cpu: return cpu
        case .memory: return mem
        case .download: return netIn
        case .upload: return netOut
        }
    }
}

enum MonitorMetric: String, CaseIterable, Identifiable {
    case cpu, memory, download, upload

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .memory: return "内存"
        case .download: return "下载"
        case .upload: return "上传"
        }
    }

    /// 图表纵轴是否按百分比格式化
    var isRatio: Bool { self == .cpu || self == .memory }
}

enum MonitorRange: String, CaseIterable, Identifiable {
    case m1, m5, h1, d1, d7

    var id: String { rawValue }

    var title: String {
        switch self {
        case .m1: return "1 分钟"
        case .m5: return "5 分钟"
        case .h1: return "1 小时"
        case .d1: return "1 天"
        case .d7: return "7 天"
        }
    }

    var seconds: TimeInterval {
        switch self {
        case .m1: return 60
        case .m5: return 300
        case .h1: return 3600
        case .d1: return 86_400
        case .d7: return 604_800
        }
    }

    /// 图表最多绘制的点数；更长的窗口按时间均匀降采样
    var pointLimit: Int {
        switch self {
        case .m1: return 60
        case .m5: return 60
        case .h1: return 120
        case .d1: return 120
        case .d7: return 120
        }
    }

    /// 短窗口用秒级文件保证精度，长窗口用分钟桶避免文件无限膨胀
    var usesRecentFile: Bool { self == .m1 || self == .m5 || self == .h1 }
}

struct MonitorSeries {
    var values: [Double] = []
    var minValue: Double? = nil
    var maxValue: Double? = nil
    var avgValue: Double? = nil
    var sampleCount: Int = 0

    var isEmpty: Bool { values.isEmpty }
}

// MARK: - 聚合（纯逻辑，可独立测试）

enum MonitorAggregation {
    /// 按时间顺序把原始点均匀降采样到最多 limit 个桶，每桶取算术平均。
    /// 输入点必须按 t 升序；空桶会被跳过，因此返回值可能少于 limit。
    static func downsample(_ points: [MonitorPoint], metric: MonitorMetric, limit: Int) -> [Double] {
        guard !points.isEmpty, limit > 0 else { return [] }
        guard points.count > limit else { return points.map { $0.value(metric) } }
        let width = Double(points.count) / Double(limit)
        var result: [Double] = []
        result.reserveCapacity(limit)
        for i in 0..<limit {
            let start = Int(floor(Double(i) * width))
            let end = min(Int(floor(Double(i + 1) * width)), points.count)
            let stop = max(end, start + 1)
            guard start < points.count else { break }
            var sum = 0.0
            var count = 0
            for j in start..<min(stop, points.count) {
                sum += points[j].value(metric)
                count += 1
            }
            if count > 0 { result.append(sum / Double(count)) }
        }
        return result
    }

    static func series(_ points: [MonitorPoint], metric: MonitorMetric, limit: Int) -> MonitorSeries {
        let values = downsample(points, metric: metric, limit: limit)
        var s = MonitorSeries(values: values, sampleCount: points.count)
        if let first = values.first {
            s.minValue = values.reduce(first, min)
            s.maxValue = values.reduce(first, max)
            s.avgValue = values.reduce(0, +) / Double(values.count)
        }
        return s
    }
}

// MARK: - 持久化存储

/// 两级追加式日志：
/// - monitor-recent.jsonl：1 秒精度，滚动保留 1 小时，供 1 分钟 / 5 分钟 / 1 小时视图使用；
/// - monitor-minute.jsonl：每分钟平均，滚动保留 7 天，供 1 天 / 7 天视图使用。
/// 全部写在 RuntimePaths.logDirectory 下，测试可改写到临时目录。
final class MonitorHistoryStore {
    static let shared = MonitorHistoryStore()

    private static let recentName = "monitor-recent.jsonl"
    private static let minuteName = "monitor-minute.jsonl"
    private static let recentRetention: TimeInterval = 3600
    private static let minuteRetention: TimeInterval = 7 * 86_400
    private static let trimRecentEvery = 600       // 约每 10 分钟整理一次秒级文件
    private static let trimMinuteEvery = 1440      // 约每 24 小时整理一次分钟文件

    private let directory: String
    private let lock = NSLock()
    private var lastMinuteBucket: Int64?
    private var pending = MinuteAccumulator()
    private var pendingCount = 0
    private var recentWrites = 0
    private var minuteWrites = 0

    init(directory: String? = nil) {
        let dir = directory ?? RuntimePaths.logDirectory
        self.directory = dir
        self.lastMinuteBucket = Self.lastBucket(in: Self.minuteURL(dir: dir))
    }

    var recentURL: URL { Self.recentURL(dir: directory) }
    var minuteURL: URL { Self.minuteURL(dir: directory) }

    private static func recentURL(dir: String) -> URL {
        URL(fileURLWithPath: dir + "/" + recentName)
    }

    private static func minuteURL(dir: String) -> URL {
        URL(fileURLWithPath: dir + "/" + minuteName)
    }

    /// 采样器每秒调用一次。写单条记录开销很小，同步执行以避免乱序。
    func record(_ snapshot: SystemSnapshot, at date: Date = Date()) {
        let point = MonitorPoint(t: date.timeIntervalSince1970,
                                 cpu: snapshot.cpuUsage.map { min(max($0 / 100, 0), 1) } ?? 0,
                                 mem: snapshot.memTotalBytes > 0
                                     ? min(max(Double(snapshot.memUsedBytes) / Double(snapshot.memTotalBytes), 0), 1)
                                     : 0,
                                 netIn: Double(max(snapshot.netInBps ?? 0, 0)),
                                 netOut: Double(max(snapshot.netOutBps ?? 0, 0)))
        lock.lock()
        defer { lock.unlock() }

        append(point, to: recentURL)
        recentWrites += 1
        if recentWrites >= Self.trimRecentEvery {
            trim(recentURL, retaining: Self.recentRetention, now: point.t)
            recentWrites = 0
        }

        let bucket = Int64(floor(point.t / 60))
        if let last = lastMinuteBucket, bucket == last {
            pending.add(point)
            pendingCount += 1
        } else {
            if lastMinuteBucket != nil { flushMinute() }
            pending = MinuteAccumulator(point)
            pendingCount = 1
            lastMinuteBucket = bucket
        }
        minuteWrites += 1
        if minuteWrites >= Self.trimMinuteEvery {
            trim(minuteURL, retaining: Self.minuteRetention, now: point.t)
            minuteWrites = 0
        }
    }

    /// 读取指定窗口的降采样序列
    func load(range: MonitorRange, metric: MonitorMetric, at date: Date = Date()) -> MonitorSeries {
        lock.lock()
        defer { lock.unlock() }
        let now = date.timeIntervalSince1970
        let url = range.usesRecentFile ? recentURL : minuteURL
        let cutoff = now - range.seconds
        let points = readPoints(from: url).filter { $0.t >= cutoff && $0.t <= now + 1 }
        return MonitorAggregation.series(points, metric: metric, limit: range.pointLimit)
    }

    /// 供 UI 显示：两种日志各自实际保存的点数
    func counts() -> (recent: Int, minute: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (readPoints(from: recentURL).count, readPoints(from: minuteURL).count)
    }

    // MARK: 内部

    private struct MinuteAccumulator {
        var cpu = 0.0, mem = 0.0, netIn = 0.0, netOut = 0.0

        init() {}
        init(_ p: MonitorPoint) {
            cpu = p.cpu; mem = p.mem; netIn = p.netIn; netOut = p.netOut
        }

        mutating func add(_ p: MonitorPoint) {
            cpu += p.cpu; mem += p.mem; netIn += p.netIn; netOut += p.netOut
        }

        func average(count: Int, bucket: Int64) -> MonitorPoint? {
            guard count > 0 else { return nil }
            let n = Double(count)
            return MonitorPoint(t: Double(bucket) * 60,
                                cpu: cpu / n, mem: mem / n,
                                netIn: netIn / n, netOut: netOut / n)
        }
    }

    private func flushMinute() {
        guard let bucket = lastMinuteBucket,
              let point = pending.average(count: pendingCount, bucket: bucket) else { return }
        append(point, to: minuteURL)
    }

    private func append(_ point: MonitorPoint, to url: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(point) else { return }
        var line = data
        line.append(0x0A)
        if let handle = FileHandle(forWritingAtPath: url.path) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        } else {
            try? line.write(to: url, options: .atomic)
        }
    }

    private func readPoints(from url: URL) -> [MonitorPoint] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        var result: [MonitorPoint] = []
        for line in text.split(separator: "\n") where !line.isEmpty {
            guard let data = line.data(using: .utf8),
                  let point = try? decoder.decode(MonitorPoint.self, from: data) else { continue }
            result.append(point)
        }
        return result
    }

    private func trim(_ url: URL, retaining seconds: TimeInterval, now: TimeInterval) {
        let kept = readPoints(from: url).filter { $0.t >= now - seconds }
        let encoder = JSONEncoder()
        var body = Data()
        for point in kept {
            guard let data = try? encoder.encode(point) else { continue }
            body.append(data)
            body.append(0x0A)
        }
        try? body.write(to: url, options: .atomic)
    }

    private static func lastBucket(in url: URL) -> Int64? {
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              let line = text.split(separator: "\n").last,
              let data = line.data(using: .utf8),
              let point = try? JSONDecoder().decode(MonitorPoint.self, from: data) else { return nil }
        return Int64(floor(point.t / 60))
    }
}
