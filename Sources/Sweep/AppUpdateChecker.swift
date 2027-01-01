import Foundation
import AppKit

// MARK: - Clean-room App 更新检查
//
// 参考 XicoClean 1.8.1 逆向取证中的 AppcastParser / SparkleAppcastItem / feedURL /
// homebrewLatestVersion 行为线索。本文件用 Sweep 自己的代码独立实现：
// 读取每个已安装 app 的 Info.plist 中 Sparkle 的 SUFeedURL，抓取 appcast XML，
// 解析最新版本并与本机版本比较。只读、需用户主动点击、不执行任何安装或删除。
// 不复制任何闭源实现。

// MARK: 版本比较

enum AppVersion {
    /// 拆分纯数字点分版本逐段比较；非数字段用标准字符串比较兜底。
    static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let l = lhs.trimmingCharacters(in: .whitespacesAndNewlines)
        let r = rhs.trimmingCharacters(in: .whitespacesAndNewlines)
        if l == r { return .orderedSame }
        let lp = l.split(separator: ".").map(String.init)
        let rp = r.split(separator: ".").map(String.init)
        let count = max(lp.count, rp.count)
        for i in 0..<count {
            let lc = i < lp.count ? lp[i] : "0"
            let rc = i < rp.count ? rp[i] : "0"
            if let ln = Int(lc), let rn = Int(rc) {
                if ln < rn { return .orderedAscending }
                if ln > rn { return .orderedDescending }
            } else {
                let result = lc.compare(rc, options: [.numeric, .caseInsensitive])
                if result != .orderedSame { return result }
            }
        }
        return .orderedSame
    }

    /// rhs 是否比 lhs 更新
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        !current.isEmpty && compare(current, candidate) == .orderedAscending
    }
}

// MARK: - Sparkle appcast 解析

/// 用 Foundation 自带 XMLParser 解析 appcast，取出 enclosure 上的 sparkle:version
/// 或 sparkle:shortVersionString，返回其中最大的版本。纯 Foundation，无第三方依赖。
final class SparkleAppcastParser: NSObject, XMLParserDelegate {
    private var versions: [String] = []
    private var currentElement = ""

    static func latestVersion(in data: Data) -> String? {
        let parser = SparkleAppcastParser()
        let xml = XMLParser(data: data)
        xml.delegate = parser
        guard xml.parse(), !parser.versions.isEmpty else { return nil }
        return parser.versions.max { AppVersion.compare($0, $1) == .orderedAscending }
    }

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        currentElement = elementName
        // Sparkle 常见写法：<enclosure sparkle:version="2.0" sparkle:shortVersionString="2.0"/>
        // XMLParser 可能把命名空间属性解析为 "sparkle:version" 或仅 "version"。
        for key in ["sparkle:shortVersionString", "shortVersionString", "sparkle:version", "version"] {
            if let value = attributeDict[key], !value.isEmpty {
                versions.append(value)
                break
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        // 兼容 <sparkle:version>1.2.3</sparkle:version> 的文本形式
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if currentElement.hasSuffix(":version") || currentElement == "version" {
            if AppVersion.isNumericDotted(trimmed) { versions.append(trimmed) }
        }
    }
}

extension AppVersion {
    static func isNumericDotted(_ s: String) -> Bool {
        let parts = s.split(separator: ".")
        guard !parts.isEmpty else { return false }
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isNumber } }
    }
}

// MARK: - 数据模型

struct AppUpdateInfo: Identifiable, Hashable {
    enum Status: String {
        case idle, checking, upToDate, updateAvailable, noFeed, failed
    }
    let id: String            // bundle id 或路径
    let name: String
    let path: String
    let installedVersion: String
    let feedURL: String?
    var latestVersion: String?
    var status: Status = .idle
    var message: String?

    var hasUpdate: Bool { status == .updateAvailable }
}

// MARK: - 引擎

@MainActor
final class AppUpdateChecker: ObservableObject {
    @Published private(set) var results: [AppUpdateInfo] = []
    @Published private(set) var checking = false
    @Published private(set) var summary: String?

    /// 从已安装 app 中挑出带 Sparkle SUFeedURL 的候选；纯本地、不发网络请求。
    static func candidates(from apps: [InstalledApp]) -> [AppUpdateInfo] {
        let fm = FileManager.default
        return apps.compactMap { app in
            let plist = app.path + "/Contents/Info.plist"
            guard let data = fm.contents(atPath: plist),
                  let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { return nil }
            let feed = (dict["SUFeedURL"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let canonical = (feed?.isEmpty ?? true) ? nil : feed
            return AppUpdateInfo(id: app.bundleID.isEmpty ? app.path : app.bundleID,
                                 name: app.name, path: app.path,
                                 installedVersion: app.version, feedURL: canonical)
        }
    }

    /// 主动检查：串行抓取候选 app 的 appcast，带超时，不安装、不删除、不写入用户数据。
    func check(apps: [InstalledApp]) async {
        guard !checking else { return }
        let candidates = AppUpdateChecker.candidates(from: apps)
        checking = true
        summary = candidates.isEmpty
            ? "已安装应用中没有声明 Sparkle 更新源（SUFeedURL），无法检查更新。"
            : "正在检查 \(candidates.count) 个应用的更新源…"
        var results = candidates
        for index in results.indices {
            results[index].status = .checking
            self.results = results
            guard let feed = results[index].feedURL, let url = URL(string: feed) else {
                results[index].status = .noFeed
                results[index].message = "未声明有效的更新源"
                continue
            }
            let outcome = await Self.fetchLatestVersion(from: url)
            switch outcome {
            case .success(let latest):
                results[index].latestVersion = latest
                if AppVersion.isNewer(latest, than: results[index].installedVersion) {
                    results[index].status = .updateAvailable
                    results[index].message = "可更新到 \(latest)"
                } else {
                    results[index].status = .upToDate
                    results[index].message = "已是最新版本"
                }
            case .failure(let message):
                results[index].status = .failed
                results[index].message = message
            }
            self.results = results
        }
        checking = false
        let updated = results.filter { $0.hasUpdate }.count
        summary = "检查完成：\(updated) 个应用有可用更新，\(results.count - updated) 个已是最新或无法确认。"
        OperationsLog.write("APP-UPDATE checked=\(results.count) available=\(updated)")
    }

    private enum FetchOutcome {
        case success(String)
        case failure(String)
    }

    private static func fetchLatestVersion(from url: URL) async -> FetchOutcome {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("Sweep/AppUpdateChecker", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) else {
                return .failure("更新源返回错误状态")
            }
            guard let latest = SparkleAppcastParser.latestVersion(in: data) else {
                return .failure("无法从更新源解析版本")
            }
            return .success(latest)
        } catch {
            return .failure("连接更新源失败：\(error.localizedDescription)")
        }
    }
}
