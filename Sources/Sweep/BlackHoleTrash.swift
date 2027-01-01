import AppKit
import Foundation

struct BlackHoleTrashResult: Sendable {
    let id: String
    let ok: Bool
    let error: String?
    let destination: URL?
}

enum BlackHoleTrash {
    static func canonicalURL(_ url: URL) -> URL {
        PathSafety.canonicalURLPreservingFinalSymlink(url)
    }

    static func validationError(for url: URL) -> String? {
        guard url.isFileURL else { return "请拖入本机文件或文件夹" }
        let path = canonicalURL(url).path
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path
        if path == home || PathSafety.protected.contains(where: { path == ($0 as NSString).standardizingPath }) {
            return "此目录受保护，请选择其中的具体文件"
        }
        if PathSafety.isTrashProtected(path) { return "此位置受保护" }
        guard PathSafety.canTrash(path, extraAllow: ["/Applications", "/Volumes"]) else {
            return "此系统位置不接受拖放回收" }
        let app = Bundle.main.bundleURL.path
        if app.hasSuffix(".app"), path == app || path.hasPrefix(app + "/") || app.hasPrefix(path + "/") {
            return "请保留正在运行的 Sweep" }
        var st = stat()
        guard lstat(path, &st) == 0 else { return "文件已不存在或没有访问权限" }
        return nil
    }

    static func candidates(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        let unique = urls.filter(\.isFileURL).map(canonicalURL).filter { seen.insert($0.path).inserted }
        return unique.filter { item in
            !unique.contains { parent in
                guard parent != item, item.path.hasPrefix(parent.path + "/"),
                      validationError(for: parent) == nil else { return false }
                var st = stat()
                return lstat(parent.path, &st) == 0 && st.st_mode & S_IFMT == S_IFDIR
            }
        }
    }

    static func moveToTrash(_ urls: [URL]) -> [BlackHoleTrashResult] {
        let results = candidates(urls).map { url -> BlackHoleTrashResult in
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            if let error = validationError(for: url) {
                return BlackHoleTrashResult(id: url.path, ok: false, error: error, destination: nil)
            }
            do {
                let destination = try Remover.trashItem(at: url,
                                                        extraAllow: ["/Applications", "/Volumes"])
                return BlackHoleTrashResult(id: url.path, ok: true, error: nil,
                                            destination: destination)
            } catch {
                return BlackHoleTrashResult(id: url.path, ok: false,
                                            error: error.localizedDescription, destination: nil)
            }
        }
        OperationsLog.write("BLACKHOLE TRASH ok=\(results.filter(\.ok).count) failed=\(results.filter { !$0.ok }.count)")
        return results
    }
}
