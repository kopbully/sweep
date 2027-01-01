import AppKit
import SwiftUI

// MARK: - 展示与命名解析

/// 启动项的触发方式，来自 plist 的 RunAtLoad / StartCalendarInterval / StartInterval / KeepAlive。
enum StartupSchedule: String, Equatable {
    case login, calendar, interval, keepAlive, onDemand

    var tag: String {
        switch self {
        case .login: return "登录时"
        case .calendar: return "定时"
        case .interval: return "周期"
        case .keepAlive: return "常驻"
        case .onDemand: return "按需"
        }
    }
}

/// 把 launchd 的 bundle id / 解释器路径翻译成一眼能认出的程序信息。纯函数，可回归测试。
enum StartupNaming {
    struct Description {
        let name: String
        let detail: String
        let appPath: String?
        let symbol: String
        let extraTag: String?
    }

    /// 解释器 / 启动器：本身不是「那个程序」，要继续从参数里找真正的脚本。
    private static let launchers: Set<String> = [
        "zsh", "bash", "sh", "env", "node", "nodejs", "python", "python3",
        "ruby", "perl", "deno", "bun", "swift", "osascript"
    ]

    /// 通用脚本名：不足以识别项目，优先取父目录名。
    private static let genericScripts: Set<String> = [
        "start", "run", "main", "index", "daemon", "pipeline", "server",
        "service", "bot", "app", "cli", "launch", "boot", "entry"
    ]

    /// 通用父目录名：不是项目名。
    private static let genericParents: Set<String> = [
        "bin", "sbin", "scripts", "script", "src", "current", "macos", "contents",
        "resources", "venv", ".venv", "lib", "tools", "runtime", ".local", "share",
        "service", "services", "daemon", "daemons", "worker", "workers"
    ]

    private static let scriptExtensions: Set<String> = [
        "sh", "command", "py", "mjs", "js", "cjs", "ts", "rb", "pl", "swift", "applescript"
    ]

    /// 常见词的可读映射。未命中的英文词原样保留，避免把项目名翻得面目全非。
    private static let dictionary: [String: String] = [
        "updater": "更新器", "keystone": "Keystone", "sparkle": "Sparkle", "update": "更新",
        "agent": "代理", "agents": "代理", "daemon": "后台服务", "service": "服务", "services": "服务",
        "helper": "辅助程序", "worker": "工作进程", "bridge": "桥接", "relay": "中继",
        "gateway": "网关", "subgateway": "子网关", "bot": "机器人", "wake": "唤醒",
        "standalone": "独立版", "caffeinate": "防止休眠", "postgres": "PostgreSQL",
        "postgresql": "PostgreSQL", "redis": "Redis", "mysql": "MySQL", "nginx": "Nginx",
        "zhihu": "知乎", "feishu": "飞书", "doubao": "豆包", "xhs": "小红书",
        "weixin": "微信", "wechat": "微信", "netdisk": "网盘", "contract": "合同",
        "review": "审核", "ppt": "PPT", "master": "大师", "travel": "旅行",
        "download": "下载", "daily": "每日", "hourly": "每小时", "weekly": "每周",
        "morning": "上午档", "noon": "午间档", "afternoon": "下午档",
        "evening": "晚间档", "night": "夜间档", "sheeridverify": "SheerID 验证",
        "codex": "Codex", "workbuddy": "WorkBuddy", "magpie": "Magpie",
        "chrome": "Chrome", "google": "Google", "baidu": "百度", "agentrouter": "AgentRouter",
        "ourfreemodel": "Our Free Model", "ofm": "OFM", "default": "默认",
        "web": "网页", "data": "数据", "sync": "同步", "backup": "备份", "monitor": "监控",
        "citro": "Citro Labs", "citrolabs": "Citro Labs", "focus": "个人",
        "run": "", "once": "", "xpcservice": "XPC 服务", "xpc": "XPC",
        "baidunetdisk": "百度网盘", "xxd": ""
    ]

    /// 整段项目名优先于逐词翻译，避免 "zhihu-ops-standalone" 被拼成生硬的「知乎 Ops 独立版」。
    private static let phrases: [String: String] = [
        "zhihu-ops-standalone": "知乎独立运营",
        "zhihu-ops": "知乎运营",
        "contract-review-bot": "合同审核机器人",
        "feishu-codex-bridge": "飞书 Codex 桥接",
        "codexbridge-main": "Codex 微信桥接",
        "dsh-our-free-model": "Our Free Model",
        "ppt-feishu-bot": "PPT 飞书机器人",
        "agentrouter-relay": "AgentRouter 中继",
        "xhs-travel-daily": "小红书旅行每日发布",
        "fxbaogao-daily-once": "发现报告每日下载",
        "sub-gateway": "子网关",
        "weknora-lite-daemon": "Weknora Lite",
        "feishu-bot": "飞书机器人", "feishu_bot": "飞书机器人",
        "daily-download": "每日报告下载", "daily_download": "每日报告下载",
        "fxbaogao_daily_once": "发现报告每日下载",
        "run-weixin-service": "Codex 微信桥接", "run_xhs_travel_daily": "小红书旅行每日发布",
        "baidunetdisk-mac": "百度网盘", "baidunetdisk_mac": "百度网盘"
    ]

    private static let slotSuffixes: [String: String] = [
        "morning": "上午档", "noon": "午间档", "afternoon": "下午档",
        "evening": "晚间档", "night": "夜间档", "daily": "每日任务",
        "hourly": "每小时", "weekly": "每周任务", "wake": "唤醒", "backup": "备份"
    ]

    /// 已知系统 / Homebrew 工具的直接名称，避免只显示一个裸二进制名。
    private static let knownTools: [(match: (String) -> Bool, name: (String) -> String, symbol: String)] = [
        ({ $0.hasSuffix("/caffeinate") }, { _ in "防止休眠 (caffeinate)" }, "moon"),
        ({ $0.contains("postgresql@") }, { "PostgreSQL \($0.versionToken("postgresql@")) 数据库" }, "database"),
        ({ $0.hasSuffix("/postgres") }, { _ in "PostgreSQL 数据库" }, "database"),
        ({ $0.hasSuffix("/redis-server") }, { _ in "Redis 服务" }, "database"),
        ({ $0.hasSuffix("/mysqld") || $0.hasSuffix("/mysql") }, { _ in "MySQL 数据库" }, "database"),
        ({ $0.hasSuffix("/nginx") }, { _ in "Nginx 服务" }, "network"),
        ({ $0.hasSuffix("/httpd") }, { _ in "Apache 服务" }, "network"),
        ({ $0.hasSuffix("/sshd") }, { _ in "SSH 服务" }, "lock.shield"),
        ({ $0.hasSuffix("/dockerd") }, { _ in "Docker 服务" }, "shippingbox")
    ]

    static func describe(label: String, program: String, arguments: [String],
                         workingDirectory: String = "", fileExists: (String) -> Bool = {
                             FileManager.default.fileExists(atPath: $0)
                         }) -> Description {
        if program == StartupAdvisor.placeholderProgram {
            return Description(name: humanize(label), detail: "未声明可执行程序",
                               appPath: nil, symbol: "questionmark.circle", extraTag: nil)
        }

        // 1) App 内可执行文件：直接读 App 的显示名，并使用它的真实图标。
        if let app = enclosingApp(program) {
            let raw = appDisplayName(app) ?? (app as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "")
            let key = raw.lowercased().replacingOccurrences(of: "_", with: "-")
            let name = phrases[key]
                ?? (raw.contains("_") || raw == raw.lowercased() ? humanize(raw) : raw)
            let tag = appExtraTag(label: label, arguments: arguments, appName: name)
            return Description(name: name, detail: shortPath(app), appPath: app,
                               symbol: "app", extraTag: tag)
        }

        // 2) 常见系统服务与 Homebrew 工具。
        for tool in knownTools where tool.match(program) {
            return Description(name: tool.name(program), detail: commandLine(program: program, arguments: arguments),
                               appPath: nil, symbol: tool.symbol, extraTag: nil)
        }

        // 3) 解释器 / shell：从参数中找出真正运行的脚本。
        let base = (program as NSString).lastPathComponent.lowercased()
        if launchers.contains(base) {
            if let script = scriptArgument(in: arguments, fileExists: fileExists) {
                let stem = ((script as NSString).lastPathComponent as NSString).deletingPathExtension
                let baseName: String
                if !genericScripts.contains(stem.lowercased()) && stem.count >= 3 {
                    baseName = stem
                } else if let projectDir = meaningfulAncestor(of: script) {
                    baseName = projectDir
                } else {
                    baseName = humanize(label)
                }
                let suffix = slotSuffix(label: label, program: program, arguments: arguments, baseName: baseName)
                let display = suffix.isEmpty ? humanize(baseName) : "\(humanize(baseName)) · \(suffix)"
                let resolvedScript = script.hasPrefix("/") ? script :
                    (workingDirectory.isEmpty ? script : workingDirectory + "/" + script)
                return Description(name: display, detail: shortPath(resolvedScript), appPath: nil,
                                   symbol: "terminal", extraTag: nil)
            }
            return Description(name: humanize(label),
                               detail: commandLine(program: program, arguments: arguments),
                               appPath: nil, symbol: "terminal", extraTag: nil)
        }

        // 4) 直接执行的脚本或二进制。系统目录下的裸二进制没有辨识度，退回 label。
        let stem = ((program as NSString).lastPathComponent as NSString).deletingPathExtension
        let parent = (((program as NSString).deletingLastPathComponent) as NSString).lastPathComponent
        let systemBinary = ["/usr/bin/", "/bin/", "/usr/sbin/", "/sbin/", "/usr/libexec/"].contains {
            program.hasPrefix($0)
        }
        let name: String
        if systemBinary || !isMeaningfulParent(parent) {
            name = humanize(label)
        } else if genericScripts.contains(stem.lowercased()) || stem.count < 3 {
            name = humanize(parent)
        } else {
            name = humanize(stem)
        }
        return Description(name: name, detail: commandLine(program: program, arguments: arguments),
                           appPath: nil, symbol: "terminal", extraTag: nil)
    }

    // MARK: 辅助

    /// 沿可执行文件路径向上找到它所属的 .app 包。
    static func enclosingApp(_ path: String) -> String? {
        var current = path as NSString
        while current.length > 1 {
            if current.lastPathComponent.hasSuffix(".app") { return current as String }
            let parent = current.deletingLastPathComponent
            if parent == current as String || parent.isEmpty { break }
            current = parent as NSString
        }
        return nil
    }

    private static func appDisplayName(_ appPath: String) -> String? {
        let info = URL(fileURLWithPath: appPath).appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: info),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        return (dict["CFBundleDisplayName"] as? String)
            ?? (dict["CFBundleName"] as? String)
    }

    private static func appExtraTag(label: String, arguments: [String], appName: String) -> String? {
        let joined = arguments.joined(separator: " ").lowercased()
        if joined.contains("remote-debugging-port") { return "远程调试" }
        if joined.contains("--hidden") { return "后台常驻" }
        if label.lowercased().contains("updater") || appName.lowercased().contains("updater") { return "更新组件" }
        return nil
    }

    private static func commandLine(program: String, arguments: [String]) -> String {
        let parts = arguments.isEmpty ? [program] : arguments
        return shortPath(parts.joined(separator: " "))
    }

    /// 从 ProgramArguments 中找出真正的脚本：跳过程序自身、开关和开关的取值。
    private static func scriptArgument(in arguments: [String],
                                       fileExists: (String) -> Bool) -> String? {
        var index = 1
        while index < arguments.count {
            let arg = arguments[index]
            index += 1
            if arg.hasPrefix("-") { continue }
            let ext = (arg as NSString).pathExtension.lowercased()
            if scriptExtensions.contains(ext) {
                if arg.hasPrefix("/") || fileExists(arg) { return arg }
            }
        }
        return nil
    }

    private static func slotSuffix(label: String, program: String, arguments: [String],
                                   baseName: String) -> String {
        let haystack = (label + " " + arguments.joined(separator: " ")).lowercased()
        let base = baseName.lowercased()
        for (token, chinese) in slotSuffixes where containsToken(token, in: haystack) && !containsToken(token, in: base) {
            return chinese
        }
        return ""
    }

    /// 按词边界匹配，避免 "afternoon" 误命中 "noon"
    private static func containsToken(_ token: String, in text: String) -> Bool {
        text.range(of: "(?<![a-z0-9])\(token)(?![a-z0-9])", options: .regularExpression) != nil
    }

    private static func isMeaningfulParent(_ parent: String) -> Bool {
        let trimmed = parent.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard trimmed.count >= 3, !genericParents.contains(trimmed.lowercased()) else { return false }
        return trimmed.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
    }

    /// 脚本通用名（start.sh / daemon.js）时，向上找它所属的项目目录。
    private static func meaningfulAncestor(of script: String) -> String? {
        var dir = (((script as NSString).deletingLastPathComponent) as NSString)
        for _ in 0..<4 {
            if isMeaningfulParent(dir.lastPathComponent) { return dir.lastPathComponent }
            let parent = dir.deletingLastPathComponent as NSString
            if parent == dir || parent.length <= 1 { break }
            dir = parent
        }
        return nil
    }

    /// 反 DNS label / 项目目录名 → 可读名称。
    static func humanize(_ raw: String) -> String {
        let normalized = raw.trimmingCharacters(in: CharacterSet(charactersIn: ". _-"))
        let key = normalized.lowercased().replacingOccurrences(of: "_", with: "-")
        if let phrase = phrases[key] { return phrase }
        var text = normalized
        // 驼峰断开
        text = text.replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression)
        // 反 DNS 前缀
        let segments = text.split(separator: ".").map(String.init)
        if let first = segments.first, ["com", "org", "net", "local", "io", "me", "sh", "app", "dev"].contains(first),
           segments.count > 1 {
            text = segments.dropFirst().joined(separator: " ")
        }
        text = text.replacingOccurrences(of: "([-_]+)", with: " ", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // 去掉常见的无意义尾词
        if text.lowercased().hasSuffix(" main") { text = String(text.dropLast(5)) }

        let words = text.split(separator: " ").map(String.init)
        var parts: [String] = []
        for word in words {
            let lower = word.lowercased()
            if let mapped = dictionary[lower] {
                if !mapped.isEmpty { parts.append(mapped) }
            } else if !word.isEmpty {
                parts.append(word.prefix(1).uppercased() + word.dropFirst())
            }
        }
        let joined = parts.joined(separator: " ")
        // 含中文时去掉中英文之间的多余空格，读起来更像自然名称
        let hasCJK = joined.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
        if hasCJK {
            // 只收紧「中文 + 中文」之间的空格，保留「AgentRouter 中继」这类中英分隔
            return joined.replacingOccurrences(of: "(?<=[一-鿿]) (?=[一-鿿])", with: "", options: .regularExpression)
        }
        return joined.isEmpty ? raw : joined
    }
}

private extension String {
    /// 从 "/opt/homebrew/opt/postgresql@16/bin/postgres" 提取 "16"
    func versionToken(_ marker: String) -> String {
        guard let range = range(of: marker) else { return "" }
        let digits = self[range.upperBound...].prefix(while: { $0.isNumber })
        return digits.isEmpty ? "" : String(digits)
    }
}

// MARK: - 数据模型

/// 一条开机/登录自启项。只有用户级 LaunchAgent 可以被 Sweep 停用，
/// 系统级与 LaunchDaemon 只读展示（它们需要管理员权限，Sweep 不做提权）。
struct LaunchItem: Identifiable, Hashable {
    enum Scope: String {
        case userAgent, globalAgent, daemon

        var title: String {
            switch self {
            case .userAgent: return "用户代理"
            case .globalAgent: return "系统代理"
            case .daemon: return "系统守护"
            }
        }

        var needsAdmin: Bool { self != .userAgent }
    }

    let id: String            // = plist 路径
    let label: String
    let scope: Scope
    let path: String
    let program: String
    let arguments: [String]
    let workingDirectory: String
    let schedule: StartupSchedule
    let runAtLoad: Bool
    let loaded: Bool
    let restoredFromDisabledStore: Bool
    let programExists: Bool

    // 展示层：一眼能认出的程序名、真实运行目标与图标
    let displayName: String
    let displayDetail: String
    let iconAppPath: String?
    let iconSymbol: String
    let extraTag: String?

    init(id: String, label: String, scope: Scope, path: String, program: String,
         runAtLoad: Bool, loaded: Bool, restoredFromDisabledStore: Bool, programExists: Bool,
         arguments: [String] = [], workingDirectory: String = "", schedule: StartupSchedule = .onDemand) {
        self.id = id
        self.label = label
        self.scope = scope
        self.path = path
        self.program = program
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.schedule = schedule
        self.runAtLoad = runAtLoad
        self.loaded = loaded
        self.restoredFromDisabledStore = restoredFromDisabledStore
        self.programExists = programExists
        let described = StartupNaming.describe(label: label, program: program,
                                               arguments: arguments, workingDirectory: workingDirectory)
        self.displayName = described.name
        self.displayDetail = described.detail
        self.iconAppPath = described.appPath
        self.iconSymbol = described.symbol
        self.extraTag = described.extraTag
    }

    var manageable: Bool { scope == .userAgent }
    /// 注意：停用目录里的项不算「已启用」。旧公式 `restoredFromDisabledStore || loaded`
    /// 会把已停用的项误计为已启用，这里一并修正。
    var isEnabled: Bool { !restoredFromDisabledStore && loaded }
    var advice: StartupAdvice {
        StartupAdvisor.advice(label: label, program: program, programExists: programExists)
    }
    /// 值得一键停用的项：用户级、仍在生效目录里、且程序文件已不存在或配置为空。
    var isOptimizable: Bool { manageable && !restoredFromDisabledStore && advice.isOptimizable }
    /// 一行完整命令，用于悬浮提示。
    var fullCommand: String {
        (arguments.isEmpty ? [program] : arguments).joined(separator: " ")
    }
    /// 定位「真正的程序」：优先 App 或脚本，找不到时退回 plist。
    var revealTarget: String {
        if let app = iconAppPath { return app }
        if !arguments.isEmpty {
            for arg in arguments.dropFirst() where arg.hasPrefix("/") {
                if FileManager.default.fileExists(atPath: arg) { return arg }
            }
        }
        if program.hasPrefix("/"), FileManager.default.fileExists(atPath: program) { return program }
        return path
    }
}

/// 启动项体检结论。只做判断，不执行任何修改。
enum StartupAdvice: String, Equatable {
    case missingProgram   // 可执行文件已不存在
    case emptyConfig      // plist 没有声明可执行程序
    case updater          // 自动更新组件
    case system           // Apple 系统组件
    case normal

    var tag: String? {
        switch self {
        case .missingProgram: return "程序已不存在"
        case .emptyConfig: return "空配置"
        case .updater: return "更新组件"
        case .system, .normal: return nil
        }
    }

    var tone: TagTone {
        switch self {
        case .missingProgram, .emptyConfig: return .warn
        default: return .neutral
        }
    }

    var isOptimizable: Bool { self == .missingProgram || self == .emptyConfig }
}

/// 启动项体检规则（纯函数，可回归测试）
enum StartupAdvisor {
    static let placeholderProgram = "（未声明可执行文件）"
    private static let updaterKeywords = ["updater", "keystone", "sparkle", "shipit", "update"]

    static func programExists(_ program: String) -> Bool {
        guard program.hasPrefix("/") else { return true }
        return FileManager.default.fileExists(atPath: program)
    }

    static func advice(label: String, program: String, programExists: Bool) -> StartupAdvice {
        if program == placeholderProgram { return .emptyConfig }
        if program.hasPrefix("/"), !programExists { return .missingProgram }
        if label.hasPrefix("com.apple.") { return .system }
        let haystack = (label + " " + program).lowercased()
        if updaterKeywords.contains(where: { haystack.contains($0) }) { return .updater }
        return .normal
    }
}

/// plist 解析与 launchctl 输出解析，独立出来便于回归测试。
enum LaunchPlist {
    static func disabledStoreDirectory(home: String = NSHomeDirectory()) -> String {
        home + "/Library/Application Support/Sweep/disabled-launch-agents"
    }

    /// 解析单个 LaunchAgent/Daemon plist。软链与不可读文件返回 nil。
    static func parse(url: URL) -> (label: String, program: String, runAtLoad: Bool,
                                    arguments: [String], workingDirectory: String,
                                    schedule: StartupSchedule)? {
        let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        if values?.isSymbolicLink == true { return nil }
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = plist as? [String: Any] else { return nil }
        let label = (dict["Label"] as? String) ?? url.deletingPathExtension().lastPathComponent
        let arguments = dict["ProgramArguments"] as? [String] ?? []
        let program: String
        if let path = dict["Program"] as? String {
            program = path
        } else if let first = arguments.first {
            program = first
        } else {
            program = StartupAdvisor.placeholderProgram
        }
        let runAtLoad = (dict["RunAtLoad"] as? Bool) ?? false
        let schedule: StartupSchedule
        if runAtLoad { schedule = .login }
        else if dict["StartCalendarInterval"] != nil { schedule = .calendar }
        else if dict["StartInterval"] != nil { schedule = .interval }
        else if dict["KeepAlive"] != nil { schedule = .keepAlive }
        else { schedule = .onDemand }
        return (label, program, runAtLoad, arguments,
                (dict["WorkingDirectory"] as? String) ?? "", schedule)
    }

    /// 解析 `launchctl list` 输出中的 label 集合（首行是表头 PID/Status/Label）。
    static func loadedLabels(from output: String) -> Set<String> {
        var labels = Set<String>()
        for (index, line) in output.split(separator: "\n").enumerated() {
            if index == 0 { continue }
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard let last = columns.last else { continue }
            let label = String(last).trimmingCharacters(in: .whitespaces)
            if !label.isEmpty, label != "Label" { labels.insert(label) }
        }
        return labels
    }
}

// MARK: - 扫描 / 启停引擎

final class StartupEngine: ObservableObject {
    @Published private(set) var items: [LaunchItem] = []
    @Published private(set) var scanning = false
    @Published private(set) var busyLabel: String?
    @Published var message = "扫描 ~/Library/LaunchAgents 与系统 LaunchAgents / LaunchDaemons"

    private let home = NSHomeDirectory()
    private let fileManager = FileManager.default

    func scan() {
        guard !scanning else { return }
        scanning = true
        items = []
        DispatchQueue.global(qos: .userInitiated).async {
            let loaded = self.loadedLabels()
            var found: [LaunchItem] = []
            for (directory, scope) in self.searchDirectories() {
                found += self.items(in: directory, scope: scope, loaded: loaded)
            }
            let disabled = self.disabledItems(loaded: loaded)
            let sorted = (found + disabled).sorted {
                let rank = { (scope: LaunchItem.Scope) in
                    switch scope {
                    case .userAgent: return 0
                    case .globalAgent: return 1
                    case .daemon: return 2
                    }
                }
                if $0.scope != $1.scope { return rank($0.scope) < rank($1.scope) }
                return $0.label.localizedStandardCompare($1.label) == .orderedAscending
            }
            DispatchQueue.main.async {
                self.items = sorted
                self.scanning = false
                let on = sorted.filter(\.isEnabled).count
                let optimizable = sorted.filter(\.isOptimizable).count
                self.message = "共 \(sorted.count) 项自启，其中 \(on) 项已启用"
                    + (optimizable > 0 ? "，\(optimizable) 项可一键优化" : "")
                OperationsLog.write("STARTUP SCAN items=\(sorted.count) enabled=\(on) optimizable=\(optimizable)")
            }
        }
    }

    /// 可一键优化的失效项：用户级、仍在生效目录里、程序文件已不存在或配置为空。
    var optimizableItems: [LaunchItem] { items.filter(\.isOptimizable) }

    /// 建议优化数量（供视图与测试使用）
    var optimizableCount: Int { optimizableItems.count }
    var enabledCount: Int { items.filter(\.isEnabled).count }

    /// 一键优化：逐个停用全部「建议停用」的失效启动项，全部走可恢复的停用目录。
    func optimizeSuggested() {
        let targets = optimizableItems
        guard !targets.isEmpty, busyLabel == nil else { return }
        busyLabel = "启动项优化"
        message = "正在停用 \(targets.count) 项失效启动项…"
        DispatchQueue.global(qos: .userInitiated).async {
            var ok = 0
            var failed = 0
            for item in targets {
                let result = self.disable(item)
                if result.hasPrefix("已停用") { ok += 1 } else { failed += 1 }
            }
            DispatchQueue.main.async {
                self.busyLabel = nil
                self.message = failed == 0
                    ? "已停用 \(ok) 项失效启动项，可在本页重新启用"
                    : "已停用 \(ok) 项，\(failed) 项失败"
                OperationHistory.record(kind: .startup,
                                        summary: "启动项优化：停用 \(ok) 项失效启动项",
                                        count: ok)
                self.scan()
            }
        }
    }

    /// 停用：先从 launchd 卸载，再把 plist 移到 Sweep 自己的停用目录（不删除，可恢复）。
    /// 启用：把 plist 移回原目录并重新 bootstrap。
    func setEnabled(_ item: LaunchItem, enabled: Bool) {
        guard item.manageable, busyLabel == nil else { return }
        busyLabel = item.label
        message = enabled ? "正在启用 \(item.displayName)…" : "正在停用 \(item.displayName)…"
        DispatchQueue.global(qos: .userInitiated).async {
            let result = enabled ? self.enable(item) : self.disable(item)
            DispatchQueue.main.async {
                self.busyLabel = nil
                self.message = result
                self.scan()
            }
        }
    }

    func revealInFinder(_ item: LaunchItem) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
    }

    func revealProgram(_ item: LaunchItem) {
        let target = item.revealTarget
        let url = fileManager.fileExists(atPath: target)
            ? URL(fileURLWithPath: target) : URL(fileURLWithPath: item.path)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: 内部

    private func searchDirectories() -> [(String, LaunchItem.Scope)] {
        [
            (home + "/Library/LaunchAgents", .userAgent),
            ("/Library/LaunchAgents", .globalAgent),
            ("/Library/LaunchDaemons", .daemon),
        ]
    }

    private func plistFiles(in directory: String) -> [URL] {
        let names = (try? fileManager.contentsOfDirectory(atPath: directory)) ?? []
        return names
            .filter { $0.hasSuffix(".plist") && !$0.hasPrefix(".") }
            .sorted()
            .map { URL(fileURLWithPath: directory).appendingPathComponent($0) }
    }

    private func items(in directory: String, scope: LaunchItem.Scope, loaded: Set<String>) -> [LaunchItem] {
        guard scope != .userAgent || fileManager.fileExists(atPath: directory) else { return [] }
        return plistFiles(in: directory).compactMap { url in
            guard let parsed = LaunchPlist.parse(url: url) else { return nil }
            return LaunchItem(id: url.path, label: parsed.label, scope: scope, path: url.path,
                              program: parsed.program, runAtLoad: parsed.runAtLoad,
                              loaded: loaded.contains(parsed.label), restoredFromDisabledStore: false,
                              programExists: StartupAdvisor.programExists(parsed.program),
                              arguments: parsed.arguments, workingDirectory: parsed.workingDirectory,
                              schedule: parsed.schedule)
        }
    }

    private func disabledItems(loaded: Set<String>) -> [LaunchItem] {
        let directory = LaunchPlist.disabledStoreDirectory(home: home)
        return plistFiles(in: directory).compactMap { url in
            guard let parsed = LaunchPlist.parse(url: url) else { return nil }
            return LaunchItem(id: url.path, label: parsed.label, scope: .userAgent,
                              path: url.path, program: parsed.program, runAtLoad: parsed.runAtLoad,
                              loaded: loaded.contains(parsed.label), restoredFromDisabledStore: true,
                              programExists: StartupAdvisor.programExists(parsed.program),
                              arguments: parsed.arguments, workingDirectory: parsed.workingDirectory,
                              schedule: parsed.schedule)
        }
    }

    private func loadedLabels() -> Set<String> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["list"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return LaunchPlist.loadedLabels(from: String(decoding: data, as: UTF8.self))
    }

    @discardableResult
    private func launchctl(_ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return -1
        }
        process.waitUntilExit()
        return process.terminationStatus
    }

    private func disable(_ item: LaunchItem) -> String {
        let store = LaunchPlist.disabledStoreDirectory(home: home)
        do {
            try fileManager.createDirectory(atPath: store, withIntermediateDirectories: true)
            let target = URL(fileURLWithPath: store).appendingPathComponent((item.path as NSString).lastPathComponent)
            if fileManager.fileExists(atPath: target.path) { try fileManager.removeItem(at: target) }
            _ = launchctl(["bootout", "gui/\(getuid())/\(item.label)"])
            try fileManager.moveItem(atPath: item.path, toPath: target.path)
            OperationsLog.write("STARTUP DISABLE label=\(item.label)")
            return "已停用 \(item.displayName)，可在本页重新启用"
        } catch {
            OperationsLog.write("STARTUP DISABLE_FAIL label=\(item.label) reason=\(error.localizedDescription)")
            return "停用失败：\(error.localizedDescription)"
        }
    }

    private func enable(_ item: LaunchItem) -> String {
        let homeAgents = home + "/Library/LaunchAgents"
        do {
            try fileManager.createDirectory(atPath: homeAgents, withIntermediateDirectories: true)
            let target = URL(fileURLWithPath: homeAgents).appendingPathComponent((item.path as NSString).lastPathComponent)
            if fileManager.fileExists(atPath: target.path) { try fileManager.removeItem(at: target) }
            try fileManager.moveItem(atPath: item.path, toPath: target.path)
            _ = launchctl(["bootstrap", "gui/\(getuid())", target.path])
            OperationsLog.write("STARTUP ENABLE label=\(item.label)")
            return "已启用 \(item.displayName)"
        } catch {
            OperationsLog.write("STARTUP ENABLE_FAIL label=\(item.label) reason=\(error.localizedDescription)")
            return "启用失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 图标

private final class StartupIconStore {
    static let shared = StartupIconStore()
    private let lock = NSLock()
    private var cache: [String: NSImage] = [:]

    func icon(for path: String) -> NSImage? {
        lock.lock()
        let hit = cache[path]
        lock.unlock()
        if let hit { return hit }
        let image = NSWorkspace.shared.icon(forFile: path)
        lock.lock()
        cache[path] = image
        lock.unlock()
        return image
    }
}

private struct StartupIcon: View {
    let item: LaunchItem

    var body: some View {
        Group {
            if let app = item.iconAppPath, let nsImage = StartupIconStore.shared.icon(for: app) {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(2)
            } else {
                Image(systemName: item.iconSymbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(item.advice.isOptimizable ? Theme.accentWarn : Theme.accent)
            }
        }
        .frame(width: 30, height: 30)
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.surfaceRaised))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.border, lineWidth: 1))
    }
}

// MARK: - 视图

struct StartupView: View {
    @StateObject private var engine = StartupEngine()
    @State private var confirmOptimize = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s300) {
            PageHeader("启动项", subtitle: "登录或开机时自动运行的后台程序。自动体检标出程序已不存在的失效项，一键停用；用户级可恢复，系统级只做展示。") {
                SweepButton(.secondary, title: engine.scanning ? "扫描中" : "重新扫描", systemImage: "arrow.clockwise") {
                    engine.scan()
                }
                .disabled(engine.scanning)
            }

            if !engine.message.isEmpty {
                Text(engine.message)
                    .font(Typo.f(Typo.xs))
                    .foregroundStyle(Theme.textSecondary)
            }

            summaryCard

            Panel(padding: Space.s75) {
                if engine.items.isEmpty && !engine.scanning {
                    EmptyState(icon: "power",
                               title: "没有发现自启项",
                               message: "也可能这些目录需要完全磁盘访问权限才能读取。")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(engine.items.enumerated()), id: \.element.id) { index, item in
                                row(item)
                                if index < engine.items.count - 1 {
                                    Rectangle().fill(Theme.border).frame(height: 1).padding(.leading, 52)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
            }
        }
        .padding(Space.s300)
        .pageSurface()
        .onAppear { if engine.items.isEmpty { engine.scan() } }
        .alert("停用 \(engine.optimizableCount) 项失效启动项？", isPresented: $confirmOptimize) {
            Button("停用 \(engine.optimizableCount) 项", role: .destructive) { engine.optimizeSuggested() }
            Button("取消", role: .cancel) {}
        } message: {
            Text(optimizeMessage)
        }
    }

    private var optimizeMessage: String {
        let names = engine.optimizableItems.prefix(6).map(\.displayName).joined(separator: "\n")
        let more = engine.optimizableCount > 6 ? "\n…另有 \(engine.optimizableCount - 6) 项" : ""
        return "这些启动项指向的程序文件已不存在（或 plist 没有声明可执行程序），停用不会影响任何正在运行的功能。停用后 plist 会移到 Sweep 的停用目录，可在本页重新启用。\n\n\(names)\(more)"
    }

    private var summaryCard: some View {
        Card {
            HStack(spacing: Space.s200) {
                VStack(alignment: .leading, spacing: Space.s25) {
                    Text("启动项体检")
                        .font(Typo.f(Typo.sm, .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(summaryText)
                        .font(Typo.f(Typo.xs))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Space.s100)
                if engine.optimizableCount > 0 {
                    SweepButton(.primary, title: "一键优化 \(engine.optimizableCount) 项", systemImage: "sparkles") {
                        confirmOptimize = true
                    }
                    .disabled(engine.busyLabel != nil)
                } else {
                    Tag(text: "没有需要优化的项", tone: .accent, icon: "checkmark.circle")
                }
            }
        }
    }

    private var summaryText: String {
        let base = "共 \(engine.items.count) 项，已启用 \(engine.enabledCount) 项"
        guard engine.optimizableCount > 0 else { return base + "；未发现失效项" }
        let missing = engine.optimizableItems.filter { $0.advice == .missingProgram }.count
        let empty = engine.optimizableCount - missing
        var detail: [String] = []
        if missing > 0 { detail.append("\(missing) 项程序已不存在") }
        if empty > 0 { detail.append("\(empty) 项空配置") }
        return base + "；建议优化 \(engine.optimizableCount) 项（\(detail.joined(separator: "、"))）"
    }

    private func row(_ item: LaunchItem) -> some View {
        HStack(alignment: .top, spacing: Space.s100) {
            Circle()
                .fill(item.isEnabled ? Theme.accent : Theme.textMuted)
                .frame(width: 7, height: 7)
                .padding(.top, 12)

            StartupIcon(item: item)

            VStack(alignment: .leading, spacing: Space.s25) {
                HStack(spacing: Space.s75) {
                    Text(item.displayName)
                        .font(Typo.f(Typo.sm, .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Tag(text: item.scope.title, tone: item.manageable ? .accent : .warn)
                    if let tag = item.advice.tag, !item.restoredFromDisabledStore {
                        Tag(text: tag, tone: item.advice.tone)
                    }
                    if let extra = item.extraTag {
                        Tag(text: extra)
                    }
                    Tag(text: item.schedule.tag)
                    if item.restoredFromDisabledStore {
                        Tag(text: "已停用", tone: .warn)
                    }
                }

                HStack(spacing: Space.s50) {
                    Text(item.label)
                        .font(Typo.mono(Typo.xs))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("·")
                        .foregroundStyle(Theme.textMuted)
                    Text(item.displayDetail)
                        .font(Typo.mono(Typo.xs))
                        .foregroundStyle(Theme.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .help(item.fullCommand)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: Space.s50)

            VStack(alignment: .trailing, spacing: Space.s50) {
                if item.manageable {
                    SweepButton(.secondary, title: item.restoredFromDisabledStore ? "启用" : "停用") {
                        engine.setEnabled(item, enabled: item.restoredFromDisabledStore)
                    }
                    .disabled(engine.busyLabel != nil)
                } else {
                    Tag(text: "需管理员")
                }
                HStack(spacing: Space.s25) {
                    SweepButton(.quiet, title: "定位程序") {
                        engine.revealProgram(item)
                    }
                    SweepButton(.quiet, action: {
                        engine.revealInFinder(item)
                    }) {
                        Image(systemName: "doc.text")
                    }
                    .help("在访达中显示 plist 配置文件")
                }
            }
        }
        .padding(.horizontal, Space.s100)
        .padding(.vertical, Space.s75)
        .rowBackground()
    }
}
