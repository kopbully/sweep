import Foundation

// MARK: - Mole 只读桥接层
//
// 合规边界：Mole (GPL-3.0) 以「独立程序」的形式随 Sweep.app 分发。Sweep (MIT)
// 只通过 Process + stdout JSON 与它通信，不链接、不内联、不改写 Mole 源码。
// 许可证与源码获取方式见 Resources/Mole/LICENSE 与 Resources/Mole/SOURCE.txt，
// 归总说明见 Resources/ThirdParty/README.txt。
//
// 安全边界：本层只注册下面四个只读命令。Mole 的 clean / purge / installer /
// slim / optimize / uninstall（不带 --list）等会改动磁盘的子命令一律不暴露，
// 也不提供任意参数拼接入口，避免把破坏性操作挂到 Sweep 的一键执行上。

// MARK: - 错误

enum MoleBridgeError: LocalizedError {
    case backendMissing
    case invalidPath(String)
    case launchFailed(String)
    case timedOut(String)
    case nonZero(Int32, String)
    case decodeFailed(String)

    var errorDescription: String? {
        switch self {
        case .backendMissing:
            return "未找到 Mole 后端。请重新打包 Sweep，或设置 SWEEP_MOLE_ROOT 指向 Mole 目录。"
        case .invalidPath(let path):
            return "路径无效或不是目录：\(path)"
        case .launchFailed(let message):
            return "无法启动 Mole：\(message)"
        case .timedOut(let label):
            return "\(label) 超时，已终止本次只读查询。"
        case .nonZero(let code, let stderr):
            return stderr.isEmpty ? "Mole 退出码 \(code)" : "Mole 退出码 \(code)：\(stderr)"
        case .decodeFailed(let message):
            return "Mole 返回的数据无法解析：\(message)"
        }
    }
}

// MARK: - 只读命令白名单

enum MoleCommand {
    case version
    case status
    case analyze(String)
    case installedApps

    /// 参数数组直传给 Process，不经过 shell，天然避免命令注入。
    var arguments: [String] {
        switch self {
        case .version:               return ["--version"]
        case .status:                return ["status", "--json"]
        case .analyze(let path):     return ["analyze", "--json", path]
        case .installedApps:         return ["uninstall", "--list"]
        }
    }

    var label: String {
        switch self {
        case .version:       return "version"
        case .status:        return "status --json"
        case .analyze:       return "analyze --json"
        case .installedApps: return "uninstall --list"
        }
    }

    var timeout: TimeInterval {
        switch self {
        case .version:       return 15
        case .status:        return 45
        case .analyze:       return 180
        case .installedApps: return 90
        }
    }
}

// MARK: - 后端定位

enum MoleBackend {
    /// 打包版：Sweep.app/Contents/Resources/Mole；开发版：源码树 Resources/Mole。
    /// 可用 SWEEP_MOLE_ROOT 覆盖，便于在任意位置验证后端。
    static var rootURL: URL? {
        let fm = FileManager.default
        var candidates: [URL] = []

        if let override = ProcessInfo.processInfo.environment["SWEEP_MOLE_ROOT"], !override.isEmpty {
            candidates.append(URL(fileURLWithPath: override.expandingTilde, isDirectory: true))
        }
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("Mole", isDirectory: true))
        }
        // swift build 直接运行时没有 .app bundle，回退到编译机上的源码资源目录。
        candidates.append(
            URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("Resources/Mole", isDirectory: true)
        )

        for candidate in candidates {
            let entry = candidate.appendingPathComponent("mole")
            let core = candidate.appendingPathComponent("lib/core/common.sh")
            guard fm.isExecutableFile(atPath: entry.path),
                  fm.fileExists(atPath: core.path) else { continue }
            return candidate
        }
        return nil
    }

    static var entrypointURL: URL? { rootURL?.appendingPathComponent("mole") }
    static var isAvailable: Bool { entrypointURL != nil }

    static var licenseURL: URL? { rootURL?.appendingPathComponent("LICENSE") }
    static var sourceNoticeURL: URL? { rootURL?.appendingPathComponent("SOURCE.txt") }
}

// MARK: - JSON 数据模型
//
// 显式 CodingKeys，不依赖 keyDecodingStrategy；Mole 后续新增字段会被自动忽略，
// 缺失字段用 Optional / decodeIfPresent 兜底，保证版本升级不易把界面打崩。

struct MoleStatusSnapshot: Decodable {
    let collectedAt: String?
    let host: String?
    let platform: String?
    let uptime: String?
    let procs: Int?
    let hardware: MoleHardware?
    let healthScore: Int?
    let healthScoreMsg: String?
    let cpu: MoleCPU?
    let memory: MoleMemory?
    let disks: [MoleDisk]?
    let topProcesses: [MoleProcess]?

    enum CodingKeys: String, CodingKey {
        case collectedAt = "collected_at"
        case host, platform, uptime, procs, hardware
        case healthScore = "health_score"
        case healthScoreMsg = "health_score_msg"
        case cpu, memory, disks
        case topProcesses = "top_processes"
    }
}

struct MoleHardware: Decodable {
    let model: String?
    let cpuModel: String?
    let totalRAM: String?
    let diskSize: String?
    let osVersion: String?

    enum CodingKeys: String, CodingKey {
        case model
        case cpuModel = "cpu_model"
        case totalRAM = "total_ram"
        case diskSize = "disk_size"
        case osVersion = "os_version"
    }
}

struct MoleCPU: Decodable {
    let usage: Double?
    let load1: Double?
    let load5: Double?
    let load15: Double?
    let coreCount: Int?
    let pCoreCount: Int?
    let eCoreCount: Int?

    enum CodingKeys: String, CodingKey {
        case usage, load1, load5, load15
        case coreCount = "core_count"
        case pCoreCount = "p_core_count"
        case eCoreCount = "e_core_count"
    }
}

struct MoleMemory: Decodable {
    let used: Int64?
    let total: Int64?
    let available: Int64?
    let usedPercent: Double?
    let swapUsed: Int64?
    let swapTotal: Int64?
    let pressure: String?

    enum CodingKeys: String, CodingKey {
        case used, total, available
        case usedPercent = "used_percent"
        case swapUsed = "swap_used"
        case swapTotal = "swap_total"
        case pressure
    }
}

struct MoleDisk: Decodable, Identifiable {
    let mount: String?
    let device: String?
    let used: Int64?
    let total: Int64?
    let usedPercent: Double?
    let external: Bool?
    let smartStatus: String?

    var id: String { mount ?? device ?? UUID().uuidString }

    enum CodingKeys: String, CodingKey {
        case mount, device, used, total
        case usedPercent = "used_percent"
        case external
        case smartStatus = "smart_status"
    }
}

struct MoleProcess: Decodable, Identifiable {
    let pid: Int?
    let name: String?
    let cpu: Double?
    let memoryBytes: Int64?

    var id: String { "\(pid ?? 0)-\(name ?? "")" }

    enum CodingKeys: String, CodingKey {
        case pid, name, cpu
        case memoryBytes = "memory_bytes"
    }
}

struct MoleAnalyzeResult: Decodable {
    let scanStatus: String?
    let path: String?
    let overview: Bool?
    let entries: [MoleEntry]?
    let largeFiles: [MoleFile]?
    let totalSize: Int64?
    let totalFiles: Int64?

    enum CodingKeys: String, CodingKey {
        case scanStatus = "scan_status"
        case path, overview, entries
        case largeFiles = "large_files"
        case totalSize = "total_size"
        case totalFiles = "total_files"
    }
}

struct MoleEntry: Decodable, Identifiable {
    let scanStatus: String?
    let name: String?
    let path: String?
    let size: Int64?
    let isDir: Bool?
    let insight: Bool?
    let cleanable: Bool?
    let lastAccess: String?

    var id: String { path ?? name ?? UUID().uuidString }

    enum CodingKeys: String, CodingKey {
        case scanStatus = "scan_status"
        case name, path, size
        case isDir = "is_dir"
        case insight, cleanable
        case lastAccess = "last_access"
    }
}

struct MoleFile: Decodable, Identifiable {
    let name: String?
    let path: String?
    let size: Int64?

    var id: String { path ?? name ?? UUID().uuidString }

    enum CodingKeys: String, CodingKey { case name, path, size }
}

/// `mo uninstall --list` 的 size 可能是 "--" 字符串，也可能是数字，做容错解码。
struct MoleAppRecord: Decodable, Identifiable {
    let name: String
    let bundleId: String?
    let source: String?
    let uninstallName: String?
    let path: String
    let size: String?

    var id: String { path.isEmpty ? "\(name)-\(bundleId ?? "")" : path }

    enum CodingKeys: String, CodingKey {
        case name, bundle_id, source, uninstall_name, path, size
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "未命名"
        bundleId = try c.decodeIfPresent(String.self, forKey: .bundle_id)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        uninstallName = try c.decodeIfPresent(String.self, forKey: .uninstall_name)
        path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
        if let text = try? c.decode(String.self, forKey: .size) {
            size = text
        } else if let number = try? c.decode(Double.self, forKey: .size) {
            size = Int64(number).bytesText
        } else {
            size = nil
        }
    }
}

// MARK: - 执行器

enum MoleBridge {
    /// 启动独立 Mole 进程并返回 stdout。全程不写磁盘、不提权、不接收交互输入。
    static func run(_ command: MoleCommand) async throws -> Data {
        guard let executable = MoleBackend.entrypointURL else {
            throw MoleBridgeError.backendMissing
        }

        OperationsLog.write("MOLE RUN \(command.label)")
        let root = MoleBackend.rootURL

        return try await withCheckedThrowingContinuation { continuation in
            let once = ResumeOnce()
            let queue = DispatchQueue(label: "sweep.mole.\(UUID().uuidString)", qos: .userInitiated)
            queue.async {
                let process = Process()
                process.executableURL = executable
                process.arguments = command.arguments
                process.currentDirectoryURL = root
                process.standardInput = FileHandle.nullDevice

                let stdout = Pipe()
                let stderr = Pipe()
                process.standardOutput = stdout
                process.standardError = stderr

                // 超时后终止进程，避免扫描大目录时把界面永久挂住。
                let watchdog = DispatchWorkItem {
                    if process.isRunning { process.terminate() }
                    once.run { continuation.resume(throwing: MoleBridgeError.timedOut(command.label)) }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + command.timeout, execute: watchdog)

                do {
                    try process.run()
                } catch {
                    watchdog.cancel()
                    once.run { continuation.resume(throwing: MoleBridgeError.launchFailed(error.localizedDescription)) }
                    return
                }

                // 两个管道必须并发读取，否则 stderr 写满时先读 stdout 会死锁。
                let errorBox = DataBox()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async {
                    errorBox.set(stderr.fileHandleForReading.readDataToEndOfFile())
                    group.leave()
                }

                let data = stdout.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                process.waitUntilExit()
                watchdog.cancel()

                let diagnostic = String(data: errorBox.get(), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let code = process.terminationStatus
                OperationsLog.write("MOLE DONE \(command.label) code=\(code) bytes=\(data.count)")

                once.run {
                    if code != 0 {
                        continuation.resume(throwing: MoleBridgeError.nonZero(code, diagnostic))
                    } else {
                        continuation.resume(returning: data)
                    }
                }
            }
        }
    }

    static func fetch<T: Decodable>(_ command: MoleCommand, as type: T.Type) async throws -> T {
        let data = try await run(command)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw MoleBridgeError.decodeFailed(error.localizedDescription)
        }
    }

    static func version() async -> String? {
        guard let data = try? await run(.version),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text.split(separator: "\n")
            .map(String.init)
            .first { $0.localizedCaseInsensitiveContains("Mole version") }?
            .trimmingCharacters(in: .whitespaces)
    }

    static func status() async throws -> MoleStatusSnapshot {
        try await fetch(.status, as: MoleStatusSnapshot.self)
    }

    static func installedApps() async throws -> [MoleAppRecord] {
        try await fetch(.installedApps, as: [MoleAppRecord].self)
    }

    /// 分析前校验目录真实存在，避免把无效路径或文件传给后端。
    static func analyze(path: String) async throws -> MoleAnalyzeResult {
        let expanded = path.expandingTilde
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw MoleBridgeError.invalidPath(expanded)
        }
        return try await fetch(.analyze(expanded), as: MoleAnalyzeResult.self)
    }
}

// MARK: - 并发辅助

private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false

    func run(_ body: () -> Void) {
        lock.lock()
        if finished { lock.unlock(); return }
        finished = true
        lock.unlock()
        body()
    }
}

private final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Data()

    func set(_ data: Data) {
        lock.lock(); defer { lock.unlock() }
        value = data
    }

    func get() -> Data {
        lock.lock(); defer { lock.unlock() }
        return value
    }
}
