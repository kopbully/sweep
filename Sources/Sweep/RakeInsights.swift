import Foundation
import SwiftUI

// MARK: - 孤儿扩展（参考 Rake Rules.orphanExtensions）
//
// 编辑器扩展目录里，已被新版本替代、extensions.json 不再引用的旧版本。
// 只有扩展 id 仍在册的目录才算孤儿，手工装的野生扩展不动。

struct OrphanExtension: Identifiable, Hashable, Sendable {
    let path: String
    let name: String
    let editor: String
    let size: Int64
    var id: String { path }
}

enum OrphanExtensions {
    private struct Editor {
        let name: String
        let relativePath: String
    }

    private static let editors: [Editor] = [
        Editor(name: "VS Code", relativePath: ".vscode/extensions"),
        Editor(name: "Cursor", relativePath: ".cursor/extensions"),
    ]

    /// 只识别：目录名格式 `id-数字版本`，且 id 出现在 extensions.json 的 identifier.id 中，
    /// 但目录不在 relativeLocation 引用列表里。
    static func detect(home: String = NSHomeDirectory(),
                       sizeOf: (String) -> Int64 = { Sizer.allocated($0) }) -> [OrphanExtension] {
        var out: [OrphanExtension] = []
        for editor in editors {
            let dir = home + "/" + editor.relativePath
            guard let data = FileManager.default.contents(atPath: dir + "/extensions.json"),
                  let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { continue }

            let live = Set(entries.compactMap { $0["relativeLocation"] as? String })
            let ids = Set(entries.compactMap {
                (($0["identifier"] as? [String: Any])?["id"] as? String)?.lowercased()
            })
            guard !ids.isEmpty else { continue }

            let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted()
            for name in names {
                guard !live.contains(name), !name.hasPrefix("."), name != "extensions.json" else { continue }
                // ^(.+?)-\d 命中如 ms-python.python-2026.8.0，去掉末尾的 "-2" 得到 base id
                guard let match = name.range(of: #"^(.+?)-\d"#, options: .regularExpression) else { continue }
                let base = String(String(name[match]).dropLast(2)).lowercased()
                guard ids.contains(base) else { continue }
                let path = dir + "/" + name
                out.append(OrphanExtension(path: path, name: name, editor: editor.name, size: sizeOf(path)))
            }
        }
        return out.sorted { $0.size > $1.size }
    }
}

// MARK: - AI 资产（参考 Rake Rules.manual）
//
// 只识别、只量大小，不提供删除 token。删了会丢会话 / 镜像 / 需重新下载的产能，
// 由用户自己在「清理」页按类别显式确认。这里负责给出准确的占用与风险说明。

struct AIAsset: Identifiable, Hashable, Sendable {
    let path: String
    let name: String
    let group: String
    let why: String
    let size: Int64
    var id: String { path }
}

enum AIAssets {
    private struct Definition {
        let relativePath: String
        let name: String
        let group: String
        let why: String
    }

    private static let definitions: [Definition] = [
        Definition(relativePath: "Library/Application Support/Claude/vm_bundles",
                   name: "Claude 虚拟机镜像", group: "虚拟机",
                   why: "bundle 里除系统镜像还有会话数据盘，删除会丢什么尚未查清，只统计不清理"),
        Definition(relativePath: "Library/Application Support/Claude-3p/vm_bundles",
                   name: "Claude 第三方虚拟机镜像", group: "虚拟机",
                   why: "同上，属于会话级数据，只统计不清理"),
        Definition(relativePath: "Library/Caches/Doubao",
                   name: "豆包缓存", group: "应用缓存",
                   why: "AI 应用的下载与页面缓存，可在「清理」页按类别确认"),
        Definition(relativePath: "Library/Application Support/Doubao/gecko_cache",
                   name: "豆包运行时缓存", group: "应用缓存",
                   why: "应用内置的运行时缓存，删除后会在下次启动时重建"),
        Definition(relativePath: ".cache/codex-runtimes",
                   name: "Codex 运行时", group: "运行时",
                   why: "下载的运行时组件，删除后需重新获取"),
        Definition(relativePath: ".cache/huggingface",
                   name: "HuggingFace 模型缓存", group: "本地模型",
                   why: "已下载的模型权重，删除后需要重新下载，流量与耗时都不小"),
        Definition(relativePath: ".ollama/models",
                   name: "Ollama 模型", group: "本地模型",
                   why: "本地大模型仓库，删除后 pull 过的模型要重新下载"),
        Definition(relativePath: ".lmstudio/models",
                   name: "LM Studio 模型", group: "本地模型",
                   why: "本地大模型仓库，删除后需重新下载"),
    ]

    static func detect(home: String = NSHomeDirectory(),
                       sizeOf: (String) -> Int64 = { Sizer.allocated($0) }) -> [AIAsset] {
        var st = stat()
        return definitions.compactMap { def in
            let path = home + "/" + def.relativePath
            guard lstat(path, &st) == 0 else { return nil }
            return AIAsset(path: path, name: def.name, group: def.group, why: def.why, size: sizeOf(path))
        }
        .sorted { $0.size > $1.size }
    }
}

// MARK: - 汇总引擎

final class RakeInsightEngine: ObservableObject {
    @Published private(set) var orphanExtensions: [OrphanExtension] = []
    @Published private(set) var aiAssets: [AIAsset] = []
    @Published private(set) var scanning = false
    @Published private(set) var scannedAt: Date?

    func scan() {
        guard !scanning else { return }
        scanning = true
        DispatchQueue.global(qos: .utility).async {
            let extensions = OrphanExtensions.detect()
            let assets = AIAssets.detect()
            DispatchQueue.main.async {
                self.orphanExtensions = extensions
                self.aiAssets = assets
                self.scannedAt = Date()
                self.scanning = false
            }
        }
    }

    /// 孤儿扩展走废纸篓，可恢复。路径仍由统一删除守卫裁决。
    @discardableResult
    func trash(extension item: OrphanExtension) -> Bool {
        let result = Remover.remove([item.path], mode: .trash)
        guard result.removed == 1 else { return false }
        OperationHistory.record(kind: .trash,
                                summary: "孤儿扩展移入废纸篓：\(item.name)",
                                bytes: item.size, count: 1)
        orphanExtensions.removeAll { $0.id == item.id }
        return true
    }
}
