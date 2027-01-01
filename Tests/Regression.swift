import Foundation
import AppKit

@main
@MainActor
struct Regression {
    static var failures = 0
    static var checks = 0

    static func check(_ condition: @autoclosure () -> Bool, _ name: String) {
        checks += 1
        if condition() {
            print("PASS \(name)")
        } else {
            failures += 1
            print("FAIL \(name)")
        }
    }

    static func main() async throws {
        check(BlackHoleController.trashDragOperation(for: .every) == .generic,
              "Trash owns file handling instead of requesting source deletion")
        check(BlackHoleController.trashDragOperation(for: [.copy, .generic]) == .generic,
              "Trash accepts a Finder generic operation without move")
        check(BlackHoleController.trashDragOperation(for: [.move, .delete]).isEmpty,
              "Trash rejects operations that ask the source to remove its data")
        check(BlackHoleController.trashDragOperation(for: [.copy, .link]).isEmpty,
              "Trash rejects a source that only permits copying or linking")
        check(BlackHoleMetrics.side <= 176, "desktop hole stays small enough to work around")
        check(BlackHoleMetrics.dropRadius * 2 < BlackHoleMetrics.side,
              "drop ring fits inside the panel instead of touching its edge")
        check(BlackHoleMetrics.passThroughRadius > BlackHoleMetrics.dropRadius,
              "the ring is clickable while the empty corners fall through")
        check(BlackHoleMetrics.passThroughRadius < BlackHoleMetrics.side / 2,
              "pass-through radius never claims the whole panel")
        check(BlackHoleMetrics.center == NSPoint(x: BlackHoleMetrics.side / 2, y: BlackHoleMetrics.side / 2),
              "pointer center matches the panel midpoint")
        check(BlackHoleMetrics.strength(distance: 0) == 1, "full response at the center")
        check(BlackHoleMetrics.strength(distance: BlackHoleMetrics.dropRadius) > 0,
              "the whole drop ring responds to the pointer")
        check(BlackHoleMetrics.strength(distance: BlackHoleMetrics.hoverOuter) == 0,
              "no response at the hover radius")
        check(BlackHoleMetrics.strength(distance: BlackHoleMetrics.hoverOuter + 40) == 0,
              "response is clamped outside the hover radius")
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("sweep-regression-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        // 测试产生的清理记录写到临时目录，不能污染用户的操作历史
        let logDir = root.appendingPathComponent("logs").path
        try? fm.createDirectory(atPath: logDir, withIntermediateDirectories: true)
        RuntimePaths.logDirectoryOverride = logDir

        let lockPath = root.appendingPathComponent("instance.lock").path
        let primary = SingleInstanceLock(path: lockPath)
        let secondary = SingleInstanceLock(path: lockPath)
        check(primary.acquire(), "first instance takes the single-instance lock")
        check(!secondary.acquire(), "second instance is refused so it cannot add a duplicate floating window")
        check(primary.isHeld && !secondary.isHeld, "only the first instance reports holding the lock")
        primary.release()
        check(secondary.acquire(), "the lock is reusable once the first instance quits")
        secondary.release()

        // 启动项：plist 解析、launchctl 输出解析、停用目录位置
        let agent = root.appendingPathComponent("com.example.agent.plist")
        let agentPlist: [String: Any] = ["Label": "com.example.agent",
                                         "ProgramArguments": ["/bin/echo", "hi"],
                                         "RunAtLoad": true]
        try PropertyListSerialization.data(fromPropertyList: agentPlist, format: .xml, options: 0)
            .write(to: agent)
        let parsedAgent = LaunchPlist.parse(url: agent)
        check(parsedAgent?.label == "com.example.agent", "launch agent label comes from the plist")
        check(parsedAgent?.program == "/bin/echo", "launch agent program falls back to ProgramArguments[0]")
        check(parsedAgent?.runAtLoad == true, "launch agent RunAtLoad flag is preserved")
        let linkAgent = root.appendingPathComponent("linked-agent.plist")
        try fm.createSymbolicLink(at: linkAgent, withDestinationURL: agent)
        check(LaunchPlist.parse(url: linkAgent) == nil, "symlinked launch agents stay unmanaged")
        check(LaunchPlist.disabledStoreDirectory(home: "/Users/sample")
              == "/Users/sample/Library/Application Support/Sweep/disabled-launch-agents",
              "disabled launch agents are moved inside Sweep's own support directory")
        let listing = "PID\tStatus\tLabel\n42\t0\tcom.example.agent\n-\t0\tcom.example.other\n"
        check(LaunchPlist.loadedLabels(from: listing) == ["com.example.agent", "com.example.other"],
              "launchctl list output yields every loaded label")

        // 启动项体检：失效项识别与「一键优化」筛选（只读纯函数，不动真实系统）
        check(StartupAdvisor.advice(label: "com.example.gone", program: "/nonexistent/tool", programExists: false)
              == .missingProgram, "startup item whose program disappeared is flagged")
        check(StartupAdvisor.advice(label: "com.example.empty", program: StartupAdvisor.placeholderProgram, programExists: true)
              == .emptyConfig, "plist without Program/ProgramArguments is flagged as empty config")
        check(StartupAdvisor.advice(label: "com.apple.dock", program: "/usr/libexec/dock", programExists: true)
              == .system, "Apple agents are kept out of optimization")
        check(StartupAdvisor.advice(label: "com.google.keystone.agent", program: "/Library/Google/GoogleUpdater/Current/GoogleUpdater", programExists: true)
              == .updater, "updater helpers are labelled as updater")
        check(StartupAdvisor.advice(label: "com.focus.bot", program: "/bin/zsh", programExists: true)
              == .normal, "ordinary user agents are not flagged")
        let goneAgent = LaunchItem(id: "/tmp/gone.plist", label: "com.example.gone", scope: .userAgent,
                                   path: "/tmp/gone.plist", program: "/nonexistent/tool", runAtLoad: true,
                                   loaded: true, restoredFromDisabledStore: false, programExists: false)
        check(goneAgent.isOptimizable, "user-level agent with a missing program is optimizable")
        let parkedAgent = LaunchItem(id: "/tmp/parked.plist", label: "com.example.parked", scope: .userAgent,
                                     path: "/tmp/parked.plist", program: "/nonexistent/tool", runAtLoad: true,
                                     loaded: false, restoredFromDisabledStore: true, programExists: false)
        check(!parkedAgent.isEnabled && !parkedAgent.isOptimizable,
              "already-disabled agents are not counted as enabled or optimizable")
        let rootAgent = LaunchItem(id: "/Library/LaunchDaemons/x.plist", label: "com.vendor.helper", scope: .daemon,
                                   path: "/Library/LaunchDaemons/x.plist", program: "/nonexistent/tool",
                                   runAtLoad: true, loaded: true, restoredFromDisabledStore: false, programExists: false)
        check(!rootAgent.isOptimizable, "system-level agents are never offered for one-click optimization")

        // 滑动决策：右滑删除、左滑保留、阈值内回弹
        check(SwipeDecision.resolve(width: 120) == .delete, "right swipe past threshold deletes")
        check(SwipeDecision.resolve(width: -120) == .keep, "left swipe past threshold keeps")
        check(SwipeDecision.resolve(width: 40) == nil && SwipeDecision.resolve(width: -40) == nil,
              "short swipes spring back without deciding")
        check(SwipeDecision.resolve(width: SwipeDecision.threshold) == .delete
              && SwipeDecision.resolve(width: -SwipeDecision.threshold) == .keep,
              "threshold boundary triggers the decision")

        // 滑动交互全面推广：各引擎的保留/单项删除语义
        do {
            let dupEngine = DuplicatesEngine()
            let file = DuplicateFile(id: "/tmp/a.zip", path: "/tmp/a.zip", name: "a.zip", size: 10, modified: nil)
            let keeper = DuplicateFile(id: "/tmp/b.zip", path: "/tmp/b.zip", name: "b.zip", size: 10, modified: nil)
            dupEngine.groups = [DuplicateGroup(id: "g1", size: 10, files: [keeper, file], wastedOverride: nil)]
            dupEngine.toggle(file.id)
            dupEngine.keep(file)
            check(!dupEngine.selected.contains(file.id) && dupEngine.kept.contains(file.id),
                  "duplicates keep removes from selection and marks kept")
            // 保留份永不被单项删除：keeper 的 trashOne 必须是空操作
            dupEngine.trashOne(keeper)
            check(dupEngine.groups.count == 1 && dupEngine.groups[0].files.count == 2,
                  "keeper copy is never deleted by trashOne")
            // 非 keeper 的 trashOne 在删除成功后重组组；这里模拟删除失败路径（文件本就不存在 → Remover 失败）
            let before = dupEngine.groups
            dupEngine.trashOne(file)
            check(dupEngine.groups.count == before.count || dupEngine.groups.isEmpty,
                  "trashOne either rebuilds groups or reports failure without corrupting state")

            let devEngine = DevLeftoverEngine()
            devEngine.toggleCache("c1")
            devEngine.keepCache("c1")
            check(!devEngine.selectedCaches.contains("c1") && devEngine.keptCaches.contains("c1"),
                  "dev cache keep removes from selection and marks kept")
            devEngine.toggleProject("p1")
            devEngine.keepProject("p1")
            check(!devEngine.selectedProjects.contains("p1") && devEngine.keptProjects.contains("p1"),
                  "dev project keep removes from selection and marks kept")

            let agentEngine = AgentProjectEngine()
            let item = AgentCleanItem(path: "/tmp/x.log", source: "x.log", detail: "",
                                      category: .residual, size: 4)
            agentEngine.toggle(item.id)
            agentEngine.keep(item)
            check(!agentEngine.selected.contains(item.id) && agentEngine.kept.contains(item.id),
                  "agent item keep removes from selection and marks kept")
            check(AgentProjectEngine.isScatterFile("debug.log"),
                  "agent engine stays functional after keep semantics added")
        }

        // 启动项可读命名：从解释器参数、App 包与已知工具反推真正的程序
        check(StartupNaming.enclosingApp("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
              == "/Applications/Google Chrome.app", "app executable resolves to its .app bundle")
        let chrome = StartupNaming.describe(label: "com.wb.chromecdp",
                                            program: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
                                            arguments: ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
                                                        "--remote-debugging-port=9222"])
        check(chrome.name == "Google Chrome" && chrome.extraTag == "远程调试",
              "Chrome agent is shown by app display name with debugging tag")
        let relay = StartupNaming.describe(label: "com.agentrouter.relay", program: "/bin/zsh",
                                           arguments: ["/bin/zsh", "/Users/sample/WorkBuddy/agentrouter-relay/start.sh"],
                                           fileExists: { _ in true })
        check(relay.name == "AgentRouter 中继" && relay.detail.hasSuffix("agentrouter-relay/start.sh"),
              "shell launcher resolves to the script's project directory")
        let zhihu = StartupNaming.describe(
            label: "com.focus.zhihu-standalone.morning",
            program: "/usr/bin/python3",
            arguments: ["/usr/bin/python3", "/Users/sample/zhihu-ops-standalone/pipeline.py", "--slot", "上午档"],
            fileExists: { _ in true })
        check(zhihu.name == "知乎独立运营 · 上午档", "schedule suffix distinguishes repeated script agents")
        let afternoon = StartupNaming.describe(
            label: "com.focus.zhihu-standalone.afternoon",
            program: "/usr/bin/python3",
            arguments: ["/usr/bin/python3", "/Users/sample/zhihu-ops-standalone/pipeline.py", "--slot", "下午档"],
            fileExists: { _ in true })
        check(afternoon.name == "知乎独立运营 · 下午档", "afternoon token does not match the noon substring")
        let caffeinate = StartupNaming.describe(label: "com.focus.caffeinate",
                                                program: "/usr/bin/caffeinate",
                                                arguments: ["/usr/bin/caffeinate", "-ims"])
        check(caffeinate.name == "防止休眠 (caffeinate)", "known system tool gets a readable purpose")
        let postgres = StartupNaming.describe(label: "sh.brew.postgresql@16",
                                              program: "/opt/homebrew/opt/postgresql@16/bin/postgres",
                                              arguments: ["/opt/homebrew/opt/postgresql@16/bin/postgres", "-D", "/opt/homebrew/var/postgresql@16"])
        check(postgres.name == "PostgreSQL 16 数据库", "Homebrew service includes version and role")
        let empty = StartupNaming.describe(label: "com.citrolabs.keystone.agent",
                                           program: StartupAdvisor.placeholderProgram, arguments: [])
        check(empty.name.contains("Keystone") && empty.detail == "未声明可执行程序",
              "empty plist still shows a readable service name")
        let namedItem = LaunchItem(id: "/tmp/agentrouter.plist", label: "com.agentrouter.relay",
                                   scope: .userAgent, path: "/tmp/agentrouter.plist",
                                   program: "/bin/zsh", runAtLoad: true, loaded: true,
                                   restoredFromDisabledStore: false, programExists: true,
                                   arguments: ["/bin/zsh", "/Users/sample/agentrouter-relay/start.sh"],
                                   schedule: .login)
        check(namedItem.schedule == .login && namedItem.displayName == "AgentRouter 中继",
              "LaunchItem carries human-readable name and trigger schedule")
        check(StartupNaming.describe(label: "com.example.timer", program: "/usr/bin/true",
                                     arguments: [], workingDirectory: "",
                                     fileExists: { _ in true }).name == "Example Timer",
              "reverse-DNS label without a known app degrades to a readable name")

        // 清理目录：新增类别必须落在永久删除白名单内，且不能顺带放宽用户资料
        check(Set(CleanCatalog.categories.map(\.id)).count == CleanCatalog.categories.count,
              "clean categories keep unique identifiers")
        check(CleanCatalog.categories.count >= 24, "clean catalog keeps the expanded category coverage")
        check(CleanCatalog.categories.contains { $0.id == "containerCaches" && $0.safe },
              "sandbox app caches are safe regenerable targets")
        check(CleanCatalog.categories.contains { $0.id == "appSupportCaches" && $0.safe },
              "electron app support caches are safe regenerable targets")
        check(CleanCatalog.categories.contains { $0.id == "runtimeEngines" && $0.explicitOnly },
              "voice/model runtime engines require explicit opt-in")
        check(CleanCatalog.categories.contains { $0.id == "rustupToolchains" && $0.explicitOnly },
              "rust toolchains require explicit opt-in")
        check(PathSafety.canDelete(NSHomeDirectory() + "/Library/Containers/com.example.app/Data/Library/Caches/foo"),
              "container cache subtree is whitelisted")
        check(PathSafety.canDelete(NSHomeDirectory() + "/Library/Containers/com.example.app/Data/tmp/bar"),
              "container tmp subtree is whitelisted")
        check(PathSafety.canDelete(NSHomeDirectory() + "/Library/Application Support/SomeApp/Cache"),
              "application support cache leaf is whitelisted")
        check(!PathSafety.canDelete(NSHomeDirectory() + "/Library/Application Support/SomeApp/Documents/doc.txt"),
              "application support non-cache data stays protected")
        check(PathSafety.canDelete(NSHomeDirectory() + "/Library/Application Support/Code/Cache"),
              "VS Code cache directory is whitelisted for permanent deletion")
        check(PathSafety.canDelete(NSHomeDirectory() + "/Library/pnpm/store"),
              "pnpm content store is whitelisted for the explicit review item")
        check(!PathSafety.canDelete(NSHomeDirectory() + "/Library/Application Support/Code/User/settings.json"),
              "VS Code settings and workspace data stay protected")
        check(CleanCatalog.scanTargets().allSatisfy {
            PathSafety.canDelete($0.path) || !fm.fileExists(atPath: $0.path)
        }, "every scannable cleanup target is covered by the safety whitelist")

        // 删除闸门：根目录不能再把每条绝对路径都吃掉
        check(PathSafety.isProtected("/"), "filesystem root stays protected")
        check(PathSafety.isProtected(NSHomeDirectory() + "/Documents"), "Documents root stays protected")
        check(PathSafety.canDelete(NSHomeDirectory() + "/Library/Caches/pip"),
              "known cache roots stay permanently deletable")
        check(!PathSafety.canDelete(NSHomeDirectory() + "/Documents/secret.txt"),
              "permanent deletion still refuses paths outside the whitelist")
        check(!PathSafety.canDelete("/System/Library/Kernels/kernel"),
              "system files cannot reach the permanent deletion path")
        check(PathSafety.canTrash(NSHomeDirectory() + "/Desktop/note.txt"),
              "trash stays available for files the user picks under home")
        check(PathSafety.isProtected(NSHomeDirectory() + "/.ssh/id_rsa"),
              "credential files under .ssh stay recursively protected")
        check(PathSafety.isProtected(NSHomeDirectory() + "/.gnupg/private-keys-v1.d/key"),
              "credential files under .gnupg stay recursively protected")
        check(!PathSafety.canTrash(NSHomeDirectory() + "/.ssh/id_rsa",
                                   extraAllow: [NSHomeDirectory() + "/.ssh/id_rsa"]),
              "explicit trash allow cannot bypass credential protection")
        check(PathSafety.canTrash(NSHomeDirectory() + "/.ssh-backup/readme"),
              "similarly named ordinary folders do not match the .ssh boundary")
        check(!PathSafety.canTrash(NSHomeDirectory() + "/.Trash/old.txt"),
              "items already inside Trash are not trashed again")
        let deletionEscapeRoot = root.appendingPathComponent("delete-symlink-guard")
        try fm.createDirectory(at: deletionEscapeRoot, withIntermediateDirectories: true)
        let fakeCacheRoot = deletionEscapeRoot.appendingPathComponent("Library/Caches")
        let protectedDocumentRoot = deletionEscapeRoot.appendingPathComponent("Documents")
        try fm.createDirectory(at: fakeCacheRoot, withIntermediateDirectories: true)
        try fm.createDirectory(at: protectedDocumentRoot, withIntermediateDirectories: true)
        let cacheAlias = fakeCacheRoot.appendingPathComponent("escape")
        try fm.createSymbolicLink(at: cacheAlias, withDestinationURL: protectedDocumentRoot)
        let escapedDocument = protectedDocumentRoot.appendingPathComponent("important.txt")
        try Data("keep".utf8).write(to: escapedDocument)
        let lexicalEscape = cacheAlias.appendingPathComponent("important.txt").path
        check(PathSafety.canonicalPathPreservingFinalSymlink(lexicalEscape) == escapedDocument.path,
              "permanent-delete validation resolves parent symlinks before checking scope")
        let escapedRemoval = Remover.remove([lexicalEscape], mode: .permanent,
                                            extraAllow: [fakeCacheRoot.path])
        check(escapedRemoval.removed == 0 && fm.fileExists(atPath: escapedDocument.path),
              "permanent extra allow cannot escape through a parent symlink")
        func file(_ name: String, bytes: Int) throws -> URL {
            let url = root.appendingPathComponent(name)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 1, count: bytes).write(to: url)
            return url
        }
        let log = try file("sample.log", bytes: 4096)
        check(Sizer.size(log.path) == 4096, "ordinary file counts its own bytes")
        check(Sizer.sizeIfPresent(log.path) == 4096, "sizeIfPresent includes ordinary files")
        let apps = root.appendingPathComponent("apps")
        _ = try file("apps/Fake.app/Contents/MacOS/executable", bytes: 8192)
        _ = try file("apps/Fake.app/Contents/Helpers/Helper.app/Contents/MacOS/helper", bytes: 2048)
        check(Sizer.size(apps.path) == 10240, "nested application packages are included")
        let links = root.appendingPathComponent("links")
        let original = try file("links/original", bytes: 512)
        try fm.linkItem(at: original, to: links.appendingPathComponent("hardlink"))
        check(Sizer.size(links.path) == 512, "hard links count once within one tree")
        let symlink = links.appendingPathComponent("symlink")
        try fm.createSymbolicLink(at: symlink, withDestinationURL: apps)
        check(Sizer.size(symlink.path) == 0, "root symlink is not followed")
        check(Sizer.size(links.path) == 512, "nested symlink is not followed")
        check(Sizer.size(root.appendingPathComponent("missing").path) == 0, "missing path returns zero")

        let before: [UInt32] = [100, 50, 800, 0]
        check(Sizing.cpuUsage(previous: before, current: [130, 60, 860, 0]) == 40,
              "CPU uses interval ticks rather than uptime totals")
        check(Sizing.cpuUsage(previous: before, current: [100, 50, 900, 0]) == 0,
              "idle CPU reports a valid zero")
        check(Sizing.cpuUsage(previous: nil, current: before) == nil, "first CPU sample waits for baseline")
        check(Sizing.cpuUsage(previous: before, current: before) == nil, "unchanged ticks do not invent CPU load")
        check(Sizing.cpuUsage(previous: before, current: before + before) == nil,
              "CPU topology change waits for new baseline")
        check(Sizing.cpuUsage(previous: [UInt32.max - 4, 0, 100, 0], current: [5, 0, 110, 0]) == 50,
              "CPU tick overflow is handled")
        if let ticks = Sizing.cpuTicks() {
            check(!ticks.isEmpty && ticks.count % 4 == 0, "live CPU counters have the kernel layout")
        } else {
            check(false, "live CPU counters are available")
        }

        func network(_ received: UInt32, _ sent: UInt32, at time: Double, changed: Int64 = 1) -> NetworkSample {
            NetworkSample(interfaces: ["en0": InterfaceCounters(received: received, sent: sent, changedAt: changed)], uptime: time)
        }
        let old = network(1000, 300, at: 10)
        let rates = Sizing.networkRates(previous: old, current: network(3000, 500, at: 12))
        check(rates.received == 1000 && rates.sent == 100, "network uses elapsed monotonic seconds")
        check(Sizing.networkRates(previous: nil, current: old).received == nil,
              "first network sample waits for baseline")
        let reconnected = Sizing.networkRates(previous: old, current: network(10, 10, at: 12, changed: 2))
        check(reconnected.received == 0 && reconnected.sent == 0, "reconnected interface does not create a spike")
        let wrapped = Sizing.networkRates(previous: network(UInt32.max - 100, 0, at: 10),
                                         current: network(99, 0, at: 12))
        check(wrapped.received == 100, "32-bit network counters wrap correctly")
        let appeared = NetworkSample(interfaces: ["en1": InterfaceCounters(received: 900_000, sent: 700_000, changedAt: 1)], uptime: 12)
        check(Sizing.networkRates(previous: old, current: appeared).received == 0,
              "new interface does not count historical traffic")

        let processes = ProcList.parse("""
          42  12.5  204800 /Applications/Example Tool.app/Contents/MacOS/Example Tool
          43  0.0   1      /usr/libexec/worker
          invalid row
          44  1.0   -1     /invalid
        """)
        check(processes.count == 2, "process parser skips malformed rows")
        check(processes.first?.memoryBytes == 209_715_200, "RSS KiB converts to bytes exactly")
        check(processes.first?.name == "Example Tool", "process names preserve spaces")
        check(ProcList.parse("42 1 100 /test", excludingPID: 42).isEmpty, "ps child is excluded by PID")

        let cache = root.appendingPathComponent("cache")
        _ = try file("cache/Browser/data", bytes: 100)
        _ = try file("cache/Other/data", bytes: 200)
        let categories = [
            CleanCategory(id: "appCaches", title: "general", subtitle: "", paths: [cache.path + "/*"], icon: "", safe: true),
            CleanCategory(id: "browser", title: "browser", subtitle: "", paths: [cache.path + "//Browser"], icon: "", safe: true),
        ]
        let targets = CleanCatalog.scanTargets(categories: categories)
        check(targets.count == 2 && Set(targets.map(\.path)).count == 2, "cache candidates deduplicate normalized paths")
        check(targets.first { $0.path.hasSuffix("/Browser") }?.category == "browser",
              "specialized cache category takes precedence")
        check(targets.reduce(Int64(0)) { $0 + Sizer.size($1.path) } == 300,
              "cache total counts each candidate once")

        let cleanupFixture = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/regression/cleanup-fixture-\(UUID().uuidString)")
        try fm.createDirectory(at: cleanupFixture, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: cleanupFixture) }
        let cleanupHome = cleanupFixture.appendingPathComponent("cleanup-home")
        try fm.createDirectory(at: cleanupHome.appendingPathComponent("Library/Caches"), withIntermediateDirectories: true)
        func cleanupFile(_ relative: String, bytes: Int) throws -> URL {
            let url = cleanupHome.appendingPathComponent(relative)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 7, count: bytes).write(to: url)
            return url
        }
        let cleanupCategories = [
            CleanCategory(id: "known", title: "Known cache", subtitle: "", paths: ["~/Library/Caches/com.example.Known"],
                          icon: "", safe: true, appBundleIDs: ["com.example.known"]),
            CleanCategory(id: "appCaches", title: "Other app caches", subtitle: "", paths: ["~/Library/Caches/*"],
                          icon: "", safe: true, recommended: false, reviewReason: "Review each app cache"),
            // explicitOnly：即使可清理也不默认勾选（例如废纸篓里可能还有要找回的文件）
            CleanCategory(id: "explicit", title: "Explicit only", subtitle: "",
                          paths: ["~/Library/Caches/com.example.Explicit"], icon: "", safe: true,
                          recommended: false, explicitOnly: true),
        ]
        _ = try cleanupFile("Library/Caches/com.example.Known/data", bytes: 2048)
        _ = try cleanupFile("Library/Caches/com.example.Active/data", bytes: 512)
        _ = try cleanupFile("Library/Caches/com.example.Manual/data", bytes: 1024)
        _ = try cleanupFile("Library/Caches/com.example.Explicit/data", bytes: 256)
        _ = try cleanupFile("Library/Caches/com.example.RemoveMe/data", bytes: 1536)
        _ = try cleanupFile("Library/Caches/com.sweep.macos/data", bytes: 128)
        _ = try cleanupFile("Library/Caches/com.example.icloud/data", bytes: 64)
        _ = try cleanupFile("Library/Caches/com.apple.CloudDocs/metadata.db", bytes: 64)
        let externalHardLink = cleanupFixture.appendingPathComponent("cleanup-external-hardlink")
        try Data(repeating: 1, count: 256).write(to: externalHardLink)
        let hardLinkPath = cleanupHome.appendingPathComponent("Library/Caches/com.example.Shared/data")
        try fm.createDirectory(at: hardLinkPath.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.linkItem(at: externalHardLink, to: hardLinkPath)
        let outside = cleanupFixture.appendingPathComponent("cleanup-outside-target")
        try Data(repeating: 1, count: 512).write(to: outside)
        let symlinkPath = cleanupHome.appendingPathComponent("Library/Caches/com.example.Link")
        try fm.createSymbolicLink(at: symlinkPath, withDestinationURL: outside)

        let cleanupScan = CleanupScanner.scan(categories: cleanupCategories, home: cleanupHome.path,
                                              runningBundleIDs: ["com.example.active"])
        let knownCandidate = cleanupScan.items.first { $0.path.hasSuffix("/com.example.Known") }
        let manualCandidate = cleanupScan.items.first { $0.path.hasSuffix("/com.example.Manual") }
        let activeCandidate = cleanupScan.items.first { $0.path.hasSuffix("/com.example.Active") }
        let appCandidate = cleanupScan.items.first { $0.path.hasSuffix("/com.sweep.macos") }
        let cloudCandidate = cleanupScan.items.first { $0.path.hasSuffix("/com.example.icloud") }
        let cloudDocsCandidate = cleanupScan.items.first { $0.path.hasSuffix("/com.apple.CloudDocs") }
        let linkCandidate = cleanupScan.items.first { $0.path.hasSuffix("/com.example.Link") }
        let sharedCandidate = cleanupScan.items.first { $0.path.hasSuffix("/com.example.Shared") }
        check(knownCandidate?.recommended == true && knownCandidate?.selected == false,
              "cleanup scan recommends known cache without selecting it")
        check(manualCandidate?.canSelect == true && manualCandidate?.recommended == false,
              "generic app caches require manual selection")
        check(knownCandidate?.autoSelected == true && manualCandidate?.autoSelected == true,
              "every safe selectable cache is preselected, not just the conservative recommended set")
        check(cleanupScan.items.first { $0.path.hasSuffix("/com.example.Explicit") }?.autoSelected == false,
              "explicit-only categories are never preselected")
        check(activeCandidate?.canSelect == false && activeCandidate?.reason?.contains("正在运行") == true,
              "running app cache is locked")
        check(appCandidate?.canSelect == false && appCandidate?.reason?.contains("排除") == true,
              "Sweep cache is protected")
        check(cloudCandidate?.canSelect == false && cloudCandidate?.reason?.contains("排除") == true,
              "sync-state cache is protected")
        check(cloudDocsCandidate?.canSelect == false && cloudDocsCandidate?.reason?.contains("排除") == true,
              "CloudDocs state is protected")
        check(linkCandidate?.canSelect == false && fm.fileExists(atPath: outside.path),
              "cache symlink is not followed or selectable")
        check(sharedCandidate?.hasExternalHardLinks == true && sharedCandidate?.estimatedReclaimableSize == 0,
              "external hard link is excluded from reclaim estimate")

        let internalLinkRoot = cleanupHome.appendingPathComponent("Library/Caches/com.example.InternalLinks")
        try fm.createDirectory(at: internalLinkRoot, withIntermediateDirectories: true)
        let firstLink = internalLinkRoot.appendingPathComponent("first")
        let secondLink = internalLinkRoot.appendingPathComponent("second")
        try Data(repeating: 2, count: 256).write(to: firstLink)
        try fm.linkItem(at: firstLink, to: secondLink)
        var internalLinkCandidate = CleanupScanner.scan(categories: cleanupCategories, home: cleanupHome.path)
            .items.first { $0.path == internalLinkRoot.path }!
        internalLinkCandidate.selected = true
        let internalLinkReport = CleanupExecutor.clean(items: [internalLinkCandidate],
                                                       categories: cleanupCategories, home: cleanupHome.path)
        check(internalLinkReport.successfulCount == 1 && internalLinkReport.removedBytes == 256 &&
              !fm.fileExists(atPath: firstLink.path) && !fm.fileExists(atPath: secondLink.path),
              "in-candidate hard links clear once without a false changed result")

        var knownSelected = knownCandidate!
        knownSelected.selected = true
        let launchedAppReport = CleanupExecutor.clean(items: [knownSelected], categories: cleanupCategories,
                                                      home: cleanupHome.path,
                                                      runningBundleIDsProvider: { ["com.example.known"] })
        check(launchedAppReport.outcomes.first?.status == .blocked && fm.fileExists(atPath: knownSelected.path),
              "application launched after scan blocks cleanup")

        let xcodeHome = cleanupFixture.appendingPathComponent("xcode-home")
        let derivedData = xcodeHome.appendingPathComponent("Library/Developer/Xcode/DerivedData")
        try fm.createDirectory(at: derivedData.appendingPathComponent("Build"), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 64).write(to: derivedData.appendingPathComponent("Build/index"))
        let xcodeCategory = CleanCategory(id: "devXcode", title: "Xcode", subtitle: "",
                                          paths: ["~/Library/Developer/Xcode/DerivedData"], icon: "", safe: true,
                                          appBundleIDs: ["com.apple.dt.Xcode"])
        let activeBuildScan = CleanupScanner.scan(categories: [xcodeCategory], home: xcodeHome.path,
                                                  processNames: ["xcodebuild"])
        check(activeBuildScan.items.first?.canSelect == false && activeBuildScan.items.first?.reason?.contains("xcodebuild") == true,
              "active command-line build locks DerivedData")

        let containerPath = try cleanupFile("Library/Caches/com.example.Container/other/data", bytes: 32)
        let missingRuleCategories = [
            CleanCategory(id: "nested", title: "Nested", subtitle: "",
                          paths: ["~/Library/Caches/com.example.Container/absent"], icon: "", safe: true),
            cleanupCategories[1],
        ]
        let missingRuleScan = CleanupScanner.scan(categories: missingRuleCategories, home: cleanupHome.path)
        check(missingRuleScan.items.contains(where: { $0.path.hasSuffix("/com.example.Container") }) &&
              fm.fileExists(atPath: containerPath.path),
              "missing specialized rule does not hide an existing manual cache")

        var staleCandidate = manualCandidate!
        staleCandidate.selected = true
        _ = try cleanupFile("Library/Caches/com.example.Manual/data", bytes: 2049)
        let staleReport = CleanupExecutor.clean(items: [staleCandidate], categories: cleanupCategories, home: cleanupHome.path)
        check(staleReport.outcomes.first?.status == .changed && fm.fileExists(atPath: manualCandidate!.path),
              "changed cache is kept after the scan")

        var removable = cleanupScan.items.first { $0.path.hasSuffix("/com.example.RemoveMe") }!
        removable.selected = true
        let removalPath = removable.path
        let removalReport = CleanupExecutor.clean(items: [removable], categories: cleanupCategories, home: cleanupHome.path)
        check(removalReport.successfulCount == 1 && removalReport.removedBytes == 1536,
              "confirmed fixture cleanup reports actual logical bytes")
        check(!fm.fileExists(atPath: removalPath), "confirmed fixture cleanup removes only its reviewed target")

        let raceFile = try cleanupFile("Library/Caches/com.example.Race/data/old", bytes: 256)
        let raceCandidate = CleanupScanner.scan(categories: cleanupCategories, home: cleanupHome.path)
            .items.first { $0.path.hasSuffix("/com.example.Race") }
        var selectedRaceCandidate = raceCandidate!
        selectedRaceCandidate.selected = true
        let lateProtectedPath = raceFile.deletingLastPathComponent().appendingPathComponent("models")
        let raceReport = CleanupExecutor.clean(items: [selectedRaceCandidate], categories: cleanupCategories,
                                               home: cleanupHome.path, beforeRemoval: {
            try? fm.createDirectory(at: lateProtectedPath, withIntermediateDirectories: true)
            try? Data(repeating: 5, count: 16).write(to: lateProtectedPath.appendingPathComponent("new"))
        })
        check(raceReport.outcomes.first?.status == .changed && fm.fileExists(atPath: raceFile.path),
              "new protected content after preflight is preserved")

        let modifiedFile = try cleanupFile("Library/Caches/com.example.Modified/data", bytes: 256)
        var modifiedCandidate = CleanupScanner.scan(categories: cleanupCategories, home: cleanupHome.path)
            .items.first { $0.path.hasSuffix("/com.example.Modified") }!
        modifiedCandidate.selected = true
        let modifiedReport = CleanupExecutor.clean(items: [modifiedCandidate], categories: cleanupCategories,
                                                   home: cleanupHome.path, beforeRemoval: {
            try? Data(repeating: 9, count: 512).write(to: modifiedFile)
        })
        let modifiedSize = (try? fm.attributesOfItem(atPath: modifiedFile.path)[.size] as? NSNumber)?.intValue
        check(modifiedReport.outcomes.first?.status == .changed && modifiedSize == 512,
              "file changed after preflight is preserved")

        let movedFile = try cleanupFile("Library/Caches/com.example.Moved/data/file", bytes: 256)
        var movedCandidate = CleanupScanner.scan(categories: cleanupCategories, home: cleanupHome.path)
            .items.first { $0.path.hasSuffix("/com.example.Moved") }!
        movedCandidate.selected = true
        let movedCache = cleanupFixture.appendingPathComponent("moved-cache")
        let movedReport = CleanupExecutor.clean(items: [movedCandidate], categories: cleanupCategories,
                                                home: cleanupHome.path, afterDirectoryOpen: { path in
            if path == movedCandidate.path { try? fm.moveItem(atPath: path, toPath: movedCache.path) }
        })
        check(movedReport.outcomes.first?.status == .changed && fm.fileExists(atPath: movedFile.path.replacingOccurrences(of: movedCandidate.path, with: movedCache.path)),
              "directory moved outside the cache root is left intact")

        let cancelledToken = CleanupCancellationToken()
        cancelledToken.cancel()
        let cancelledScan = CleanupScanner.scan(categories: cleanupCategories, home: cleanupHome.path, cancellation: cancelledToken)
        check(cancelledScan.cancelled && cancelledScan.items.isEmpty, "cancelled scan stops before publishing candidates")

        let engineHome = cleanupFixture.appendingPathComponent("engine-home")
        let engineTarget = engineHome.appendingPathComponent("Library/Caches/com.example.Engine")
        try fm.createDirectory(at: engineTarget, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 128).write(to: engineTarget.appendingPathComponent("data"))
        let engineCategory = CleanCategory(id: "engine", title: "Engine", subtitle: "",
                                           paths: ["~/Library/Caches/com.example.Engine"], icon: "", safe: true)
        let engine = CleanEngine(categories: [engineCategory], home: engineHome.path)
        engine.scan()
        for _ in 0..<200 where engine.busy { try? await Task.sleep(nanoseconds: 10_000_000) }
        // 首次扫描后自动勾选全部可清理项：只勾「推荐项」时，120 个候选里只勾中 17MB，
        // 用户点清理几乎看不出变化，会以为功能坏了。
        check(engine.items.count == 1 && engine.selectedItems.count == 1,
              "cleanup UI preselects every eligible candidate after the first scan")
        engine.deselectAll()
        check(engine.selectedItems.isEmpty, "deselect all clears the preselection")
        check(engine.prepareForCleaning().count == 1 && engine.selectedItems.count == 1,
              "one-click clean re-selects every eligible candidate when nothing is chosen")
        check(engine.selectableCount == engine.items.count && engine.selectableTotal > 0,
              "selectable totals describe every eligible candidate")
        engine.selectLargest(1)
        check(engine.selectedItems.count == 1, "select largest keeps the picked count bounded")
        engine.selectRecommended()
        check(engine.selectedItems.count == 1, "select recommended includes only reviewed eligible items")
        engine.cleanConfirmed(engine.selectedItems)
        for _ in 0..<300 where engine.busy { try? await Task.sleep(nanoseconds: 10_000_000) }
        check(engine.lastReport?.successfulCount == 1 && engine.hasScanned,
              "cleanup result remains available after the automatic rescan")
        check(engine.items.isEmpty && !fm.fileExists(atPath: engineTarget.path),
              "automatic rescan removes only the completed candidate")

        let analyze = AnalyzeEngine()
        let originalPath = analyze.path
        analyze.scanning = true
        analyze.go(to: root.path)
        analyze.goUp()
        check(analyze.path == originalPath, "scan navigation cannot relabel in-flight results")

        let sampler = SystemSampler()
        sampler.start()
        sampler.start()
        try await Task.sleep(nanoseconds: 1_200_000_000)
        check(sampler.cpuHistory.count == 1, "repeated start has one sampling loop")
        check(sampler.snapshot.cpuUsage != nil, "live CPU gets a valid interval sample")
        sampler.stop()
        let stoppedAt = sampler.snapshot.timestamp
        try await Task.sleep(nanoseconds: 1_100_000_000)
        check(sampler.snapshot.timestamp == stoppedAt, "stop cancels future publication")
        sampler.start()
        try await Task.sleep(nanoseconds: 150_000_000)
        check(sampler.snapshot.cpuUsage == nil, "restart establishes a fresh CPU baseline")
        check(sampler.cpuHistory.isEmpty, "restart clears history across a sampling gap")
        sampler.stop()

        let dropRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("verification/black-hole-fixtures/\(UUID().uuidString)")
        try fm.createDirectory(at: dropRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dropRoot) }
        let dropFile = dropRoot.appendingPathComponent("  Sweep 黑洞测试.txt  ")
        try Data("Sweep-owned fixture".utf8).write(to: dropFile)
        check(BlackHoleTrash.validationError(for: dropFile) == nil, "explicit workspace file can be trashed")
        check(BlackHoleTrash.validationError(for: URL(fileURLWithPath: NSHomeDirectory())) != nil,
              "home root is protected")
        check(BlackHoleTrash.validationError(for: URL(fileURLWithPath: NSHomeDirectory() + "/Documents")) != nil,
              "Documents root is protected")
        check(BlackHoleTrash.validationError(for: URL(fileURLWithPath: "/System")) != nil,
              "system root is protected")
        check(BlackHoleTrash.validationError(for: URL(string: "https://example.com/file")!) != nil,
              "remote URL is rejected")
        let canonicalDropFile = BlackHoleTrash.canonicalURL(dropFile)
        check(canonicalDropFile.lastPathComponent == dropFile.lastPathComponent,
              "leading and trailing spaces in file names are preserved")
        check(BlackHoleTrash.candidates([dropFile, dropFile]).count == 1, "duplicate dropped paths are processed once")
        check(BlackHoleTrash.candidates([dropRoot, dropFile]).count == 1,
              "child of a dropped folder is not processed a second time")
        let privateAlias = dropRoot.appendingPathComponent("private-alias")
        try fm.createSymbolicLink(at: privateAlias,
                                 withDestinationURL: URL(fileURLWithPath: NSHomeDirectory() + "/.ssh"))
        check(BlackHoleTrash.validationError(for: privateAlias.appendingPathComponent("unread-fixture")) != nil,
              "a parent alias cannot enter protected credentials")
        check(BlackHoleTrash.validationError(for: URL(fileURLWithPath: NSHomeDirectory() + "/.ssh/id_rsa")) != nil,
              "black hole reuses recursive .ssh protection")
        check(BlackHoleTrash.validationError(for: URL(fileURLWithPath: NSHomeDirectory() + "/.gnupg/private.key")) != nil,
              "black hole reuses recursive .gnupg protection")
        let anchor = dropRoot.appendingPathComponent("anchor.txt")
        try Data("Keep the target".utf8).write(to: anchor)
        let dropLink = dropRoot.appendingPathComponent("link-to-anchor")
        try fm.createSymbolicLink(at: dropLink, withDestinationURL: anchor)
        check(BlackHoleTrash.canonicalURL(dropLink).path == dropLink.path,
              "the final symlink is moved rather than its target")

        if ProcessInfo.processInfo.environment["SWEEP_TEST_REAL_TRASH"] == "1" {
            let folder = dropRoot.appendingPathComponent("folder")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("Nested fixture".utf8).write(to: folder.appendingPathComponent("inside.txt"))
            let outcomes = BlackHoleTrash.moveToTrash([dropFile, folder, dropLink,
                                                       URL(fileURLWithPath: NSHomeDirectory())])
            let trashErrors = outcomes.filter { !$0.ok }.map { outcome in
                "\(outcome.id): \(outcome.error ?? "未知错误")"
            }
            if !trashErrors.isEmpty { print("Trash integration errors: " + trashErrors.joined(separator: " | ")) }
            check(outcomes.filter(\.ok).count == 3, "real files, folder and symlink reach system Trash")
            check(outcomes.filter { !$0.ok }.count == 1, "protected drop reports a real failure")
            check(!fm.fileExists(atPath: dropFile.path) && !fm.fileExists(atPath: folder.path),
                  "successful sources are removed from their original locations")
            check((try? Data(contentsOf: anchor)) == Data("Keep the target".utf8),
                  "trashing a symlink leaves its target unchanged")
            for outcome in outcomes where outcome.ok {
                check(outcome.destination.map { fm.fileExists(atPath: $0.path) } == true,
                      "successful item has a recoverable Trash destination")
                if let destination = outcome.destination {
                    try fm.moveItem(at: destination, to: URL(fileURLWithPath: outcome.id))
                }
            }
            check((try? Data(contentsOf: dropFile)) == Data("Sweep-owned fixture".utf8),
                  "test file is recovered intact from Trash")
        } else {
            print("SKIP real Trash integration; use SWEEP_TEST_REAL_TRASH=1 for owned fixtures")
        }

        // MARK: 矩形树图
        let tiles = TreemapLayout.squarify(weights: [6, 3, 1], in: CGRect(x: 0, y: 0, width: 100, height: 100))
        check(tiles.count == 3, "treemap returns one rect per weight")
        check(tiles.allSatisfy { $0.width > 0 && $0.height > 0 }, "every treemap tile has a positive area")
        check(tiles.allSatisfy { $0.minX >= -0.01 && $0.minY >= -0.01 && $0.maxX <= 100.01 && $0.maxY <= 100.01 },
              "treemap tiles stay inside the canvas")
        let areaSum = tiles.reduce(0.0) { $0 + $1.width * $1.height }
        check(abs(areaSum - 10_000) < 1, "treemap tiles fill the canvas without overflow")
        check(abs((tiles[0].width * tiles[0].height) / (tiles[1].width * tiles[1].height) - 2) < 0.05,
              "treemap area ratio follows the weight ratio")
        check(TreemapLayout.squarify(weights: [], in: CGRect(x: 0, y: 0, width: 10, height: 10)).isEmpty,
              "treemap handles an empty level")

        // MARK: 重复文件分组
        let olderStamp = Date(timeIntervalSince1970: 1_000)
        let recent = Date(timeIntervalSince1970: 9_000)
        let dupes = DuplicateGroup(id: "g", size: 1_000, files: [
            DuplicateFile(id: "/b/deep/path.bin", path: "/b/deep/path.bin", name: "path.bin", size: 1_000, modified: recent),
            DuplicateFile(id: "/a/x.bin", path: "/a/x.bin", name: "x.bin", size: 1_000, modified: olderStamp),
            DuplicateFile(id: "/c/y.bin", path: "/c/y.bin", name: "y.bin", size: 1_000, modified: recent),
        ])
        check(dupes.keeper?.path == "/a/x.bin", "duplicate keeper is the oldest copy")
        check(dupes.wasted == 2_000, "wasted space counts every copy except the keeper")

        // MARK: 相似图片（感知哈希）clean-room 验证
        let sameHash = PerceptualHash.hammingDistance(0b1010, 0b1010)
        let nearHash = PerceptualHash.hammingDistance(0b1010, 0b1011)
        let farHash = PerceptualHash.hammingDistance(0b0000, 0b1111)
        check(sameHash == 0 && nearHash == 1 && farHash == 4,
              "perceptual hamming distance counts differing bits")
        let photoClusters = SimilarPhotoScanner.cluster([
            (hash: 0b0000_0000, index: 0), // 与 1 相差 1 位：相似
            (hash: 0b0000_0001, index: 1),
            (hash: 0b1111_1111, index: 2), // 与前者相差很远：独立
            (hash: 0b1111_1110, index: 3), // 与 2 相差 1 位：相似
        ], maxDistance: 1, window: 64)
        check(photoClusters.count == 2 && photoClusters.allSatisfy { $0.count == 2 },
              "perceptual clustering groups near-duplicate images and separates distant ones")
        let variedWasted = DuplicateGroup(id: "sim", size: 100,
                                          files: [DuplicateFile(id: "/a.jpg", path: "/a.jpg", name: "a", size: 100, modified: nil),
                                                  DuplicateFile(id: "/b.png", path: "/b.png", name: "b", size: 900, modified: nil)],
                                          wastedOverride: 900)
        check(variedWasted.wasted == 900,
              "similar-photo groups use actual reclaimable bytes across different sizes")
        check(SimilarPhotoScanner.isImage("/tmp/photo.HEIC") && !SimilarPhotoScanner.isImage("/tmp/note.txt"),
              "image filter recognises photo extensions by lowercase comparison")

        // MARK: 云凭据永久排除（XicoClean 逆向取证）
        check(PathSafety.isProtected(NSHomeDirectory() + "/.aws/credentials"),
              "AWS credentials stay recursively protected")
        check(PathSafety.isProtected(NSHomeDirectory() + "/.config/gcloud/application_default_credentials.json"),
              "gcloud application credentials stay recursively protected")
        check(PathSafety.isProtected(NSHomeDirectory() + "/.kube/config"),
              "kube config stays recursively protected")
        check(!PathSafety.canTrash(NSHomeDirectory() + "/.aws/credentials",
                                   extraAllow: [NSHomeDirectory() + "/.aws/credentials"]),
              "explicit allow cannot bypass cloud credential protection")
        check(CleanCatalog.categories.contains { $0.id == "claudeProjects" && $0.explicitOnly },
              "Claude Code project sessions require explicit opt-in")
        check(CleanCatalog.categories.contains { $0.id == "localModelStores" && !$0.recommended },
              "local model stores are not recommended by default")

        // MARK: App 更新检查（clean-room）
        check(AppVersion.compare("1.8.1", "1.8.1") == .orderedSame,
              "identical app versions compare equal")
        check(AppVersion.isNewer("1.9.0", than: "1.8.1"),
              "app update detects a newer minor version")
        check(!AppVersion.isNewer("1.8.0", than: "1.8.1"),
              "app update rejects an older version")
        check(AppVersion.isNewer("2.0", than: "1.99.9"),
              "app update compares leading numeric components first")
        let appcastXML = """
        <?xml version="1.0"?>
        <rss><channel>
          <item><enclosure sparkle:version="1.8.1" sparkle:shortVersionString="1.8.1"/></item>
          <item><enclosure sparkle:version="1.9.0" sparkle:shortVersionString="1.9.0"/></item>
        </channel></rss>
        """.data(using: .utf8)!
        check(SparkleAppcastParser.latestVersion(in: appcastXML) == "1.9.0",
              "appcast parser returns the highest Sparkle version")
        check(SparkleAppcastParser.latestVersion(in: "<rss></rss>".data(using: .utf8)!) == nil,
              "appcast parser returns nil when no version is present")

        // MARK: 监控历史持久化与趋势
        let monitorDir = root.appendingPathComponent("monitor").path
        try fm.createDirectory(atPath: monitorDir, withIntermediateDirectories: true)
        let monitorStore = MonitorHistoryStore(directory: monitorDir)
        let monitorBase = Date().timeIntervalSince1970
        var monitorSnapshot = SystemSnapshot()
        monitorSnapshot.memUsedBytes = 4_000
        monitorSnapshot.memTotalBytes = 10_000
        monitorSnapshot.netOutBps = 512
        for i in 0..<599 {
            monitorSnapshot.cpuUsage = Double(i % 100)
            monitorSnapshot.netInBps = Int64(i * 10)
            monitorStore.record(monitorSnapshot,
                                at: Date(timeIntervalSince1970: monitorBase - 7200 + Double(i) * 12))
        }
        check(monitorStore.counts().recent == 599,
              "monitor history keeps one second-level record per sample")
        check(monitorStore.counts().minute >= 100,
              "minute buckets aggregate rapid samples into a compact long-term log")
        let shortWindow = monitorStore.load(range: .m1, metric: .cpu,
                                            at: Date(timeIntervalSince1970: monitorBase))
        check(shortWindow.sampleCount <= 60 && !shortWindow.isEmpty,
              "one-minute trend reads only the newest samples")
        monitorSnapshot.cpuUsage = 50
        monitorStore.record(monitorSnapshot, at: Date(timeIntervalSince1970: monitorBase + 12))
        check(monitorStore.counts().recent < 599,
              "second-level log is rolled over to the one-hour retention window")
        let longWindow = monitorStore.load(range: .d7, metric: .cpu,
                                           at: Date(timeIntervalSince1970: monitorBase + 12))
        check(longWindow.sampleCount > 0 && longWindow.values.count <= 120,
              "seven-day trend reads the minute-bucket log and stays bounded")

        let historyPoints = (0..<101).map { i in
            MonitorPoint(t: Double(i), cpu: Double(i) / 100, mem: 0.5,
                         netIn: Double(i), netOut: 0)
        }
        let downsampled = MonitorAggregation.downsample(historyPoints, metric: .cpu, limit: 10)
        check(downsampled.count == 10, "downsampling caps the trend at the requested point count")
        check(abs((downsampled.first ?? -1) - 0.045) < 0.01
              && abs((downsampled.last ?? -1) - 0.95) < 0.01,
              "each downsampled bucket averages its raw samples")
        let fullSeries = MonitorAggregation.series(historyPoints, metric: .cpu, limit: 200)
        check(fullSeries.sampleCount == 101 && fullSeries.minValue == 0 && fullSeries.maxValue == 1,
              "trend statistics cover every raw sample when no downsampling is needed")

        // MARK: 操作历史解析
        check(HistoryFormat.kind(for: "CLEAN") == .clean, "history recognises clean lines")
        check(HistoryFormat.kind(for: "TRASH") == .trash, "history recognises trash lines")
        check(HistoryFormat.kind(for: "ADMIN-DELETE") == .delete, "history recognises admin delete lines")
        check(HistoryFormat.kind(for: "UNKNOWN") == .system, "unknown log lines fall back to system")
        if let parsed = HistoryFormat.parse("2026/10/26 13:52:52") {
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour], from: parsed)
            check(parts.year == 2026 && parts.month == 10 && parts.day == 26 && parts.hour == 13,
                  "history parses legacy log timestamps")
        } else {
            check(false, "history parses legacy log timestamps")
        }
        check(HistoryFormat.parse("not a date") == nil, "history leaves unparseable timestamps empty")
        check(OperationKind.allCases.count >= 10, "history exposes every operation category")

        // MARK: 隐私目录
        let privacy = PrivacyCatalog.items()
        check(Set(privacy.map(\.id)).count == privacy.count, "privacy item ids are unique")
        check(privacy.contains { $0.clearsClipboard && $0.paths.isEmpty },
              "clipboard item carries no file path")
        check(privacy.allSatisfy { $0.paths.allSatisfy { $0.hasPrefix("/") } },
              "privacy paths are absolute")
        check(privacy.allSatisfy { item in
            item.paths.allSatisfy { $0 != NSHomeDirectory() && $0 != NSHomeDirectory() + "/Library" }
        }, "privacy never targets the home root or the Library root")
        check(!PathSafety.canDelete(NSHomeDirectory() + "/Library/Safari/History.db"),
              "the global delete whitelist stays narrow without an explicit allowlist")
        check(!PathSafety.canDelete(NSHomeDirectory() + "/Documents/notes.txt"),
              "documents remain outside the permanent delete whitelist")

        // MARK: 大文件门槛
        check(LargeSizeThreshold.allCases.map(\.rawValue) == LargeSizeThreshold.allCases.map(\.rawValue).sorted(),
              "large file thresholds increase monotonically")
        check(LargeFileScanner.exclusions.contains(NSHomeDirectory() + "/Library/Caches"),
              "large file scan skips the cache tree owned by the clean module")

        // MARK: 内存采样
        let memory = MemoryProbe.read()
        check(memory.total > 0, "memory sampler reports installed RAM")
        check(memory.used > 0 && memory.used <= memory.total, "memory usage stays within physical RAM")
        check((1...4).contains(memory.pressureLevel), "memory pressure level is a known value")

        // MARK: 隐私白名单
        let privacyRoot = root.appendingPathComponent("privacy-fixture")
        try fm.createDirectory(at: privacyRoot, withIntermediateDirectories: true)
        let privacyFile = privacyRoot.appendingPathComponent("Cookies")
        try Data("fixture".utf8).write(to: privacyFile)
        check(!PathSafety.canDelete(privacyFile.path),
              "a privacy path outside the global whitelist is refused by default")
        let allowed = Remover.remove([privacyFile.path], mode: .permanent, extraAllow: [privacyRoot.path])
        check(allowed.removed == 1 && !fm.fileExists(atPath: privacyFile.path),
              "an explicitly declared privacy path can be deleted permanently")
        let outsideScope = root.appendingPathComponent("outside.txt")
        try Data("keep".utf8).write(to: outsideScope)
        let blocked = Remover.remove([outsideScope.path], mode: .permanent, extraAllow: [privacyRoot.path])
        check(blocked.removed == 0 && fm.fileExists(atPath: outsideScope.path),
              "the privacy allowlist does not widen the delete scope")

        // MARK: 重复文件端到端
        let dupRoot = root.appendingPathComponent("dup-fixture")
        try fm.createDirectory(at: dupRoot, withIntermediateDirectories: true)
        let payload = Data(repeating: 0x5A, count: 1_200_000)
        let dupOlder = dupRoot.appendingPathComponent("older.bin")
        let dupNewer = dupRoot.appendingPathComponent("newer.bin")
        let dupUnique = dupRoot.appendingPathComponent("unique.bin")
        try payload.write(to: dupOlder)
        try payload.write(to: dupNewer)
        try Data(repeating: 0x11, count: 1_200_000).write(to: dupUnique)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: dupOlder.path)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2_000_000)], ofItemAtPath: dupNewer.path)
        let dupCancellation = CleanupCancellationToken()
        let found = DuplicateScanner.scan(minSize: 1_000_000, roots: [dupRoot.path],
                                          cancellation: dupCancellation,
                                          progress: { _, _, _ in })
        check(found.count == 1 && found[0].files.count == 2,
              "duplicate scan groups only byte-identical files of equal size")
        check(found.first?.keeper?.path == dupOlder.path,
              "duplicate scan keeps the oldest copy of each group")

        // MARK: 卸载：残留匹配
        check(UninstallEngine.matches("com.foo.bar", bundleID: "com.foo.bar", baseName: "Foo"),
              "uninstall matches the exact bundle id")
        check(UninstallEngine.matches("com.foo.bar.plist", bundleID: "com.foo.bar", baseName: "Foo"),
              "uninstall matches files named after the bundle id")
        check(UninstallEngine.matches("Foo.savedState", bundleID: "com.foo.bar", baseName: "Foo"),
              "uninstall matches app-name folders that continue after a separator")
        check(!UninstallEngine.matches("FooShadow", bundleID: "com.foo.bar", baseName: "Foo"),
              "uninstall refuses a folder that merely shares the name prefix")
        check(!UninstallEngine.matches("com.foo.barley", bundleID: "com.foo.bar", baseName: "Foo"),
              "uninstall refuses a bundle id that merely shares a prefix")
        check(!UninstallEngine.matches("Others", bundleID: "", baseName: "Ot"),
              "uninstall ignores names shorter than three characters")

        check(UninstallEngine.isApplicationPathAllowed("/Applications/Test.app"),
              "uninstall accepts apps directly inside Applications")
        check(!UninstallEngine.isApplicationPathAllowed(NSHomeDirectory() + "/Documents/Test.app"),
              "uninstall refuses apps outside the two application roots")
        let syntheticApp = InstalledApp(id: "/Applications/Test.app", name: "Test",
                                        path: "/Applications/Test.app", bundleID: "com.example.test",
                                        version: "1", size: 100, lastModified: .distantPast,
                                        needsAuth: true)
        var leftoversQueried = false
        let failedUninstall = UninstallEngine.perform(
            [syntheticApp],
            terminate: { _ in },
            trashApp: { _ in false },
            adminRemove: { _ in throw NSError(domain: "test", code: 1) },
            leftoversFinder: { _ in leftoversQueried = true; return [AppObject(path: "/tmp/residue", size: 10)] },
            trashLeftover: { _ in true },
            recordHistory: false
        )
        check(failedUninstall.failed == ["Test"] && !leftoversQueried,
              "failed app removal never scans or removes its leftovers")

        // 根权限 app（如 Office/百度网盘）：父目录可写使 needsAuth=false，
        // 但 trashItem 仍会因 app 自身 root:wheel 失败；此时必须回退管理员删除，
        // 不能因为预检说“不需要授权”就放弃卸载。
        let rootOwnedApp = InstalledApp(id: "/Applications/Root.app", name: "Root",
                                        path: "/Applications/Root.app", bundleID: "com.example.root",
                                        version: "1", size: 100, lastModified: .distantPast,
                                        needsAuth: false)
        var adminFallbackCalled = false
        let rootRemoval = UninstallEngine.perform(
            [rootOwnedApp],
            terminate: { _ in },
            trashApp: { _ in false },
            adminRemove: { _ in adminFallbackCalled = true },
            leftoversFinder: { _ in [] },
            trashLeftover: { _ in true },
            recordHistory: false
        )
        check(adminFallbackCalled && rootRemoval.adminRemoved == 1 && rootRemoval.failed.isEmpty,
              "trashed-failed app falls back to admin removal regardless of needsAuth preflight")

        let residuals = [AppObject(path: NSHomeDirectory() + "/Library/Caches/one", size: 10),
                         AppObject(path: NSHomeDirectory() + "/Library/Caches/two", size: 20)]
        let partialUninstall = UninstallEngine.perform(
            [syntheticApp],
            terminate: { _ in },
            trashApp: { _ in true },
            adminRemove: { _ in },
            leftoversFinder: { _ in residuals },
            trashLeftover: { $0.hasSuffix("/one") },
            recordHistory: false
        )
        check(partialUninstall.leftoverCount == 1 && partialUninstall.leftoverBytes == 10,
              "uninstall counts only leftovers that actually reached Trash")
        check(partialUninstall.leftoverFailed == 1 && partialUninstall.isWarning,
              "uninstall reports leftovers that could not be moved")

        let hostilePath = "/Applications/Bad ' \" $(touch nope) \\ name\n.app"
        let invocation = Remover.adminRemovalInvocation(for: hostilePath)
        check(invocation.executableURL.path == "/usr/bin/osascript" && invocation.arguments.last == hostilePath,
              "administrator deletion passes the untouched path as one argv")
        check(!invocation.arguments.dropLast().contains { $0.contains(hostilePath) },
              "administrator deletion never interpolates the path into AppleScript")
        var stillExists = true
        do {
            try Remover.adminRemove(hostilePath, run: { _ in 0 }, exists: { _ in stillExists })
            check(false, "administrator deletion rejects a target that still exists")
        } catch {
            check(true, "administrator deletion rejects a target that still exists")
        }
        stillExists = false
        var ranMissingTargetCommand = false
        do {
            try Remover.adminRemove(hostilePath,
                                    run: { _ in ranMissingTargetCommand = true; return 0 },
                                    exists: { _ in false })
            check(false, "administrator deletion requires the target before running")
        } catch {
            check(!ranMissingTargetCommand, "administrator deletion requires the target before running")
        }
        var existenceChecks = 0
        do {
            try Remover.adminRemove(hostilePath, run: { _ in 0 }, exists: { _ in
                existenceChecks += 1
                return existenceChecks == 1
            })
            check(true, "administrator deletion succeeds only after disappearance is verified")
        } catch {
            check(false, "administrator deletion succeeds only after disappearance is verified")
        }

        // MARK: 模块分组
        let grouped = ModuleGroup.all.flatMap(\.modules)
        check(grouped.count == Module.allCases.count && Set(grouped) == Set(Module.allCases),
              "every module appears in exactly one sidebar group")

        // 家目录之外的系统残留：只报告体积，可移除项必须逐类标注权限要求
        let leftovers = SystemLeftovers.locations(tempDirectory: "/var/folders/xx/abcdef/T/")
        check(leftovers.contains { $0.id == "macOSInstallData" && $0.needsAdmin },
              "system leftover list marks the macOS install staging as admin-only")
        check(leftovers.contains { $0.id == "diagnostics" && !$0.isRemovable },
              "system diagnostics are reported but never removed by the tool")
        check(leftovers.first { $0.id == "updaterClones" }?.path == "/var/folders/xx/abcdef/X",
              "updater clone probe resolves to the per-user X directory")
        check(leftovers.contains { $0.id == "agentWorkspaces" && $0.kind == .agentData && $0.isRemovable },
              "agent task workspaces are offered for per-item removal")
        check(leftovers.filter(\.isRemovable).allSatisfy { $0.kind == .adminStaging || $0.kind == .userTempClone || $0.kind == .agentData },
              "only staging, updater clones and agent data are offered for removal")
        check(leftovers.allSatisfy { $0.path.hasPrefix("/") },
              "system leftover paths stay absolute so they can be shown verbatim")

        // MARK: 稀疏文件：占用必须按磁盘块算，不能按逻辑长度算
        //
        // 实测教训：~/Library 里 Docker.raw 逻辑 228 GB、实际 0.23 GB，
        // 按 st_size 统计会让一个子目录虚报成比整块盘还大。
        let sparseRoot = NSTemporaryDirectory() + "sweep-sparse-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: sparseRoot, withIntermediateDirectories: true)
        let sparseFile = sparseRoot + "/sparse.raw"
        let logical: Int64 = 512 * 1024 * 1024
        if let handle = fopen(sparseFile, "w") {
            ftruncate(fileno(handle), logical)
            fclose(handle)
        }
        let sparseMeasure = Sizer.measure(sparseFile)
        check(sparseMeasure.logical == logical, "sparse file keeps its logical length")
        check(sparseMeasure.allocated < logical / 4,
              "sparse file is measured by allocated blocks, not logical length")

        let dirMeasure = Sizer.measure(sparseRoot)
        check(dirMeasure.allocated < dirMeasure.logical / 4,
              "directory footprint uses allocated blocks")
        check(Sizer.footprint(sparseRoot) == dirMeasure.allocated,
              "footprint equals the allocated measure")
        check(Sizer.size(sparseRoot) == dirMeasure.logical,
              "size still reports the logical measure")

        // 纯稀疏文件占用就是 0，不能回退成逻辑长度
        let hollow = DiskEntry(id: "hollow", name: "hollow", path: "hollow",
                               size: logical, allocated: 0, isDirectory: false)
        check(hollow.footprint == 0, "fully sparse entry reports zero footprint")
        check(hollow.isInflated, "fully sparse entry is flagged as inflated")

        let dense = DiskEntry(id: "dense", name: "dense", path: "dense",
                              size: 1000, allocated: 1000, isDirectory: false)
        let sparseEntry = DiskEntry(id: "sparse", name: "sparse", path: "sparse",
                                    size: 999_999, allocated: 10, isDirectory: false)
        check([sparseEntry, dense].sorted { $0.footprint > $1.footprint }.first?.id == "dense",
              "footprint ordering is not misled by logical length")
        check(!dense.isInflated, "ordinary file is not flagged as inflated")

        try? FileManager.default.removeItem(atPath: sparseRoot)

        // MARK: Rake 逆向融合：孤儿扩展 / AI 资产 / 安全护栏 / 快照
        let fakeHome = root.appendingPathComponent("rake-home").path
        let vscodeExt = fakeHome + "/.vscode/extensions"
        try? FileManager.default.createDirectory(atPath: vscodeExt + "/ms-python.python-2026.8.0",
                                                 withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(atPath: vscodeExt + "/ms-python.python-2025.1.0",
                                                 withIntermediateDirectories: true)
        let extensionsJSON: [[String: Any]] = [[
            "relativeLocation": "ms-python.python-2026.8.0",
            "identifier": ["id": "ms-python.python"],
        ]]
        if let data = try? JSONSerialization.data(withJSONObject: extensionsJSON) {
            try? data.write(to: URL(fileURLWithPath: vscodeExt + "/extensions.json"))
        }
        let detectedOrphans = OrphanExtensions.detect(home: fakeHome, sizeOf: { _ in 1024 })
        check(detectedOrphans.count == 1, "only the superseded extension version is detected")
        check(detectedOrphans.first?.name == "ms-python.python-2025.1.0", "live extension directory is never listed")
        check(detectedOrphans.first?.editor == "VS Code", "orphan extension records its editor")
        try? FileManager.default.removeItem(atPath: vscodeExt + "/extensions.json")
        check(OrphanExtensions.detect(home: fakeHome).isEmpty, "missing extensions.json yields no orphan claims")

        let assetsHome = root.appendingPathComponent("rake-assets").path
        try? FileManager.default.createDirectory(atPath: assetsHome + "/.ollama/models",
                                                 withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(
            atPath: assetsHome + "/Library/Application Support/Claude/vm_bundles",
            withIntermediateDirectories: true)
        let assets = AIAssets.detect(home: assetsHome, sizeOf: { _ in 4096 })
        check(assets.count == 2, "only present AI assets are reported")
        check(assets.allSatisfy { $0.size == 4096 }, "AI assets use the injected size")
        check(assets.contains { $0.group == "本地模型" }, "local models are classified as manual-only")

        // Rake KEEP：照片库按组件后缀保护，钥匙串/云盘/备份按子树保护
        let realHome = NSHomeDirectory()
        check(PathSafety.isProtected(realHome + "/Pictures/Trip.photoslibrary/originals"),
              "a photo library is protected at any depth")
        check(!PathSafety.canTrash(realHome + "/Pictures/Trip.photoslibrary"),
              "a photo library is never sent to Trash")
        check(PathSafety.isProtected(realHome + "/Library/Keychains/login.keychain-db"),
              "keychains stay protected")
        check(PathSafety.isProtected(realHome + "/Library/CloudStorage/iCloud Drive"),
              "cloud storage stays protected")
        check(PathSafety.isProtected(realHome + "/Library/Application Support/MobileSync/Backup"),
              "iOS backups stay protected")

        // 快照按天比对，前一天作基线，当天文件不参与
        let snapshotDir = root.appendingPathComponent("rake-snapshots").path
        DiskOverviewStore.directoryOverride = snapshotDir
        DiskOverviewStore.save(day: "2026-11-20", map: ["npm": 100, "upd": 100])
        let latest = DiskOverviewStore.loadLatest(before: "2026-11-21")
        check(latest?.0 == "2026-11-20", "previous day snapshot is loaded")
        check(latest?.1["npm"] == 100, "snapshot bytes round-trip")
        check(DiskOverviewStore.loadLatest(before: "2026-11-20") == nil,
              "today's snapshot is not used as baseline")
        DiskOverviewStore.directoryOverride = nil

        check(DiskLens.allCases.contains(.overview), "disk analysis exposes the whole-disk overview")
        check(Module.allCases.count == 14, "dashboard, agent projects and the 12 original modules")
        check(Module.allCases.contains(.agentProjects), "agent project analysis is reachable from the sidebar")
        check(Module.allCases.contains(.dashboard), "dashboard is reachable as the home module")
        for original in [Module.clean, .largeFiles, .duplicates, .analyze, .status, .optimize,
                         .startup, .memory, .uninstall, .leftovers, .privacy, .history] {
            check(Module.allCases.contains(original), "original module \(original.rawValue) still present")
        }
        check(ModuleGroup.all.first?.modules == [.dashboard], "dashboard leads the sidebar")

        check(!Module.allCases.contains { $0.title.contains("专业版") },
              "no paid or professional module remains in navigation")

        // 智能体项目：项目标记、依赖签名、遗漏检查与安全文件分类
        let agentProject = root.appendingPathComponent("agent-demo")
        try fm.createDirectory(at: agentProject.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try fm.createDirectory(at: agentProject.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try fm.createDirectory(at: agentProject.appendingPathComponent("node_modules/pkg"), withIntermediateDirectories: true)
        try "{\n  \"dependencies\": { \"@modelcontextprotocol/sdk\": \"1.0.0\" }\n}".write(
            to: agentProject.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try "{}".write(to: agentProject.appendingPathComponent("package-lock.json"), atomically: true, encoding: .utf8)
        try "# Agent demo".write(to: agentProject.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try "node_modules\n.env".write(to: agentProject.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try "rules".write(to: agentProject.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
        try "secret-but-never-read".write(to: agentProject.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        try "PUBLIC_EXAMPLE=".write(to: agentProject.appendingPathComponent(".env.example"), atomically: true, encoding: .utf8)
        try "debug".write(to: agentProject.appendingPathComponent("debug.log"), atomically: true, encoding: .utf8)
        try "history".write(to: agentProject.appendingPathComponent(".aider.chat.history.md"), atomically: true, encoding: .utf8)
        try "dependency".write(to: agentProject.appendingPathComponent("node_modules/pkg/index.js"), atomically: true, encoding: .utf8)
        let agentKids = try fm.contentsOfDirectory(atPath: agentProject.path)
        let frameworks = AgentProjectEngine.agentFrameworks(at: agentProject, kids: agentKids)
        check(frameworks.contains("Agent 指令"), "AGENTS.md identifies an agent project")
        check(frameworks.contains("Claude Code"), ".claude identifies Claude Code")
        check(frameworks.contains("MCP"), "MCP dependency identifies an agent project")
        check(AgentProjectEngine.projectNotes(kids: agentKids, frameworks: frameworks).isEmpty,
              "complete agent fixture has no missing-file warnings")
        check(AgentProjectEngine.isScatterFile(".DS_Store"), "Finder metadata is a project scatter file")
        check(AgentProjectEngine.isScatterFile("debug.log"), "project logs are listed for review")
        check(!AgentProjectEngine.isScatterFile(".env"), "environment files are never scatter-cleaned")
        check(!AgentProjectEngine.isScatterFile("Sources.swift"), "source code is never scatter-cleaned")
        check(AgentProjectEngine.isProjectChatFile(".aider.chat.history.md"), "Aider chat history is recognized")
        check(!DevLeftoverEngine.cacheDirNames.contains(".terraform"), "Terraform state is not treated as disposable cache")

        let emptyChatHome = root.appendingPathComponent("empty-chat-home").path
        let collectedAgent = AgentProjectEngine.collect(roots: [agentProject.path], home: emptyChatHome,
                                                        sizeOf: { _ in 1024 })
        check(collectedAgent.projects.count == 1, "agent collector returns the agent project")
        check(collectedAgent.items.contains { $0.category == .residual && $0.path.hasSuffix("node_modules") },
              "agent collector finds development dependencies")
        check(collectedAgent.items.contains { $0.category == .scatter && $0.path.hasSuffix("debug.log") },
              "agent collector finds project scatter")
        check(collectedAgent.items.contains { $0.category == .chats && $0.path.hasSuffix(".aider.chat.history.md") },
              "agent collector finds project-local chats")
        check(!collectedAgent.items.contains { $0.path.hasSuffix(".env") }, "agent collector excludes environment secrets")

        let chatHome = root.appendingPathComponent("chat-home")
        let chatPaths = [
            ".claude/projects/demo/session.jsonl",
            ".claude/projects/demo/config.json",
            ".codex/sessions/2026/12/session.jsonl",
            ".codex/thread_history_1.sqlite",
            ".codex/auth.json",
            "Library/Application Support/Doubao/ClipboardTemp/paste.png",
            "Library/Application Support/Doubao/chats/2026-12-15/demo/result.txt",
        ]
        for relative in chatPaths {
            let url = chatHome.appendingPathComponent(relative)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "fixture".write(to: url, atomically: true, encoding: .utf8)
        }
        let chatItems = AgentProjectEngine.collectChatItems(home: chatHome.path, sizeOf: { _ in 128 })
        check(chatItems.count == 5, "chat scanner finds sessions, attachment cache and chat work directory")
        check(chatItems.allSatisfy { !$0.path.hasSuffix("config.json") && !$0.path.hasSuffix("auth.json") },
              "chat scanner never claims agent configuration or credentials")
        check(chatItems.contains { $0.path.hasSuffix("2026-12-15") && $0.needsReview },
              "Doubao chat work directories require explicit review")
        check(chatItems.contains { $0.path.hasSuffix("paste.png") && !$0.needsReview },
              "clipboard attachment cache is separated from chat content")

        // SWEEP_STARTUP_PROBE=1 只读打印本机用户级启动项的展示名称，便于核对命名效果
        if ProcessInfo.processInfo.environment["SWEEP_STARTUP_PROBE"] == "1" {
            let agents = NSHomeDirectory() + "/Library/LaunchAgents"
            if let names = try? fm.contentsOfDirectory(atPath: agents) {
                for name in names where name.hasSuffix(".plist") {
                    let url = URL(fileURLWithPath: agents).appendingPathComponent(name)
                    guard let parsed = LaunchPlist.parse(url: url) else { continue }
                    let item = LaunchItem(id: url.path, label: parsed.label, scope: .userAgent,
                                          path: url.path, program: parsed.program,
                                          runAtLoad: parsed.runAtLoad, loaded: true,
                                          restoredFromDisabledStore: false,
                                          programExists: StartupAdvisor.programExists(parsed.program),
                                          arguments: parsed.arguments,
                                          workingDirectory: parsed.workingDirectory,
                                          schedule: parsed.schedule)
                    print("PROBE \(item.label) => \(item.displayName) [\(item.schedule.tag)] :: \(item.displayDetail)")
                }
            }
        }

        print("\(checks - failures)/\(checks) checks passed")
        if failures > 0 { exit(1) }
    }
}
