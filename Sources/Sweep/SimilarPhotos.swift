import Foundation
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// MARK: - 感知哈希（dHash，clean-room 实现）
//
// 参考 XicoClean 1.8.1 二进制取证中出现的 PhotosDuplicateGroup / similar-images /
// initWithCGImage:size: 行为线索，本文件用 Sweep 自己的代码独立实现「缩放后比较」思路：
// 把图片缩放到 9×8 灰度图，逐行比较相邻像素亮度得到 64 位差异哈希（dHash），
// 再用汉明距离判定视觉相似度。不复制任何闭源实现。

enum PerceptualHash {
    static let width = 9
    static let height = 8

    /// 返回 64 位差异哈希；非图片或解码失败返回 nil。
    static func dHash(imageAt path: String) -> UInt64? {
        let url = URL(fileURLWithPath: path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let space = CGColorSpaceCreateDeviceGray()
        var bytes = [UInt8](repeating: 0, count: width * height)
        let rendered = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            guard let ctx = CGContext(data: base, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width,
                                      space: space,
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .low
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { return nil }
        var hash: UInt64 = 0
        for y in 0..<height {
            for x in 0..<(width - 1) {
                let left = bytes[y * width + x]
                let right = bytes[y * width + x + 1]
                hash = (hash << 1) | (left > right ? 1 : 0)
            }
        }
        return hash
    }

    static func hammingDistance(_ a: UInt64, _ b: UInt64) -> Int {
        (a ^ b).nonzeroBitCount
    }
}

// MARK: - 相似图片扫描器

enum SimilarPhotoScanner {
    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "webp", "bmp", "gif",
    ]
    /// 64 位哈希的最大汉明距离；8/64 = 12.5% 差异仍视为相似。
    static let maxHammingDistance = 8
    /// 仅在按哈希排序后的滑动窗口内比较，避免百万张照片的 O(n²) 全比对。
    static let comparisonWindow = 64

    private struct Photo {
        let path: String
        let size: Int64
        let modified: Date?
        let hash: UInt64
    }

    /// 纯函数：把 (哈希, 原始下标) 按哈希排序后用滑动窗口 + 并查集聚类，返回每项 >1 的组。
    /// 独立出来便于回归测试，不依赖文件系统。
    static func cluster(_ entries: [(hash: UInt64, index: Int)],
                        maxDistance: Int = maxHammingDistance,
                        window: Int = comparisonWindow) -> [[Int]] {
        let sorted = entries.sorted { $0.hash < $1.hash }
        guard sorted.count > 1 else { return [] }
        var parent = Array(0..<sorted.count)

        func find(_ x: Int) -> Int {
            var root = x
            while parent[root] != root { root = parent[root] }
            var cur = x
            while parent[cur] != root {
                let next = parent[cur]
                parent[cur] = root
                cur = next
            }
            return root
        }
        func union(_ a: Int, _ b: Int) {
            let ra = find(a), rb = find(b)
            if ra != rb { parent[max(ra, rb)] = min(ra, rb) }
        }

        for i in sorted.indices {
            let upper = min(i + window, sorted.count - 1)
            guard upper > i else { continue }
            for j in (i + 1)...upper {
                if PerceptualHash.hammingDistance(sorted[i].hash, sorted[j].hash) <= maxDistance {
                    union(i, j)
                }
            }
        }

        var groups: [Int: [Int]] = [:]
        for i in sorted.indices {
            groups[find(i), default: []].append(sorted[i].index)
        }
        return groups.values.filter { $0.count > 1 }
    }

    static func isImage(_ path: String) -> Bool {
        imageExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    static func scan(minSize: Int64,
                     roots: [String] = [NSHomeDirectory()],
                     cancellation: CleanupCancellationToken,
                     progress: @Sendable (String, Int, Int) -> Void) -> [DuplicateGroup] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey,
                                      .isDirectoryKey, .isSymbolicLinkKey]
        let excluded = Set(LargeFileScanner.exclusions.map { ($0 as NSString).standardizingPath })
        var candidates: [(path: String, size: Int64, modified: Date?)] = []
        var visited = 0
        for root in roots {
            guard let en = fm.enumerator(at: URL(fileURLWithPath: root),
                                         includingPropertiesForKeys: keys,
                                         options: [.skipsHiddenFiles]) else { continue }
            while let url = en.nextObject() as? URL {
                if cancellation.isCancelled { return [] }
                let std = (url.path as NSString).standardizingPath
                let values = try? url.resourceValues(forKeys: Set(keys))
                if values?.isDirectory == true {
                    if excluded.contains(std) { en.skipDescendants() }
                    continue
                }
                guard values?.isRegularFile == true, values?.isSymbolicLink != true else { continue }
                guard isImage(std) else { continue }
                visited += 1
                if visited % 200 == 0 { progress("枚举图片", visited, 0) }
                guard let size = values?.fileSize, Int64(size) >= minSize else { continue }
                candidates.append((std, Int64(size), values?.contentModificationDate))
            }
        }
        progress("枚举图片", visited, visited)
        if cancellation.isCancelled || candidates.isEmpty { return [] }

        // 并行计算 64 位感知哈希
        progress("计算感知哈希", 0, candidates.count)
        var hashes = [UInt64?](repeating: nil, count: candidates.count)
        let lock = NSLock()
        var done = 0
        DispatchQueue.concurrentPerform(iterations: candidates.count) { index in
            if cancellation.isCancelled { return }
            let h = PerceptualHash.dHash(imageAt: candidates[index].path)
            lock.lock()
            hashes[index] = h
            done += 1
            let current = done
            lock.unlock()
            if current % 16 == 0 { progress("计算感知哈希", current, candidates.count) }
        }
        if cancellation.isCancelled { return [] }

        let photos = candidates.enumerated().compactMap { index, item -> Photo? in
            guard let h = hashes[index] else { return nil }
            return Photo(path: item.path, size: item.size, modified: item.modified, hash: h)
        }
        let entries = photos.enumerated().map { (hash: $0.element.hash, index: $0.offset) }
        let groupedIndices = cluster(entries)

        progress("整理结果", 1, 1)
        return groupedIndices.map { indices in
            let files = indices.map { photos[$0] }.map {
                DuplicateFile(id: $0.path, path: $0.path,
                              name: ($0.path as NSString).lastPathComponent,
                              size: $0.size, modified: $0.modified)
            }.sorted { $0.path < $1.path }
            let keeperPath = files.min {
                if $0.modified != $1.modified { return ($0.modified ?? .distantFuture) < ($1.modified ?? .distantFuture) }
                return $0.path.count < $1.path.count
            }?.path
            let wasted = files.filter { $0.path != keeperPath }.reduce(Int64(0)) { $0 + $1.size }
            return DuplicateGroup(id: "similar-\(files.first?.path ?? "")",
                                  size: files.first?.size ?? 0,
                                  files: files, wastedOverride: wasted)
        }
        .sorted { $0.wasted > $1.wasted }
    }
}
