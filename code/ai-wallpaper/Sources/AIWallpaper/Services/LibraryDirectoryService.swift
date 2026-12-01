import AppKit
import CryptoKit
import Foundation

// 本地库 v2：显式导入制（2026-07-09 用户拍板，替代目录实时同步）
// - 「＋导入」按钮 → 文件选择器（默认落在原壁纸文件夹）→ 复制进应用托管目录；用户原文件只读不动
// - 稳定 ID = 文件内容哈希：图被旋转/编辑后重新导入即得新 ID，缩略图/标注/超分缓存自然全链刷新
//   （旧机制按路径哈希：内容变了 ID 不变 → 全部缓存认旧，即"文件夹里旋转了图应用不更新"的根因）
enum LibraryStore {

    /// 用户的原素材文件夹（导入面板默认位置）
    static let sourceFolder = "/Users/tequilasuno/claude/AI情景壁纸/assets/种子库/壁纸库"

    private static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "webp", "tiff", "bmp"]

    private static var dir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIWallpaper/Library")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - 扫描托管目录

    static func scan() -> [Wallpaper] {
        migrateIfNeeded()
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        let generatedIDs = Set(ImageGenService.savedRecords().keys)
        return files
            .filter { imageExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .compactMap { url in
                guard let id = contentID(of: url) else { return nil }
                return Wallpaper(id: id, source: generatedIDs.contains(id) ? .generated : .seed,
                                 title: url.deletingPathExtension().lastPathComponent,
                                 imagePath: url.path, metadata: .placeholder)
            }
    }

    // MARK: - 导入 / 删除

    /// 复制进托管目录；同内容去重。返回实际新增数
    static func importImages(from urls: [URL]) -> Int {
        let existing = Set(scan().map(\.id))
        var added = 0
        for url in urls where imageExtensions.contains(url.pathExtension.lowercased()) {
            guard let data = try? Data(contentsOf: url) else { continue }
            let id = uuid(fromContent: data)
            guard !existing.contains(id) else { continue }   // 同内容已在库中
            var dest = dir.appendingPathComponent(url.lastPathComponent)
            if FileManager.default.fileExists(atPath: dest.path) {
                // 同名不同内容：加内容哈希前缀避撞
                dest = dir.appendingPathComponent("\(id.uuidString.prefix(8))-\(url.lastPathComponent)")
            }
            if (try? data.write(to: dest)) != nil { added += 1 }
        }
        return added
    }

    static func delete(id: UUID) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return
        }
        for url in files where contentID(of: url) == id {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - 内容哈希 ID

    static func contentID(of url: URL) -> UUID? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return uuid(fromContent: data)
    }

    private static func uuid(fromContent data: Data) -> UUID {
        let digest = Array(SHA256.hash(data: data).prefix(16))
        return UUID(uuid: (digest[0], digest[1], digest[2], digest[3],
                           digest[4], digest[5], digest[6], digest[7],
                           digest[8], digest[9], digest[10], digest[11],
                           digest[12], digest[13], digest[14], digest[15]))
    }

    // MARK: - 一次性迁移（旧目录同步制 → 托管导入制）

    private static func migrateIfNeeded() {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        guard files.filter({ imageExtensions.contains($0.pathExtension.lowercased()) }).isEmpty else { return }
        let source = URL(fileURLWithPath: sourceFolder)
        guard let olds = try? FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) else {
            return
        }
        var seen = Set<UUID>()
        for url in olds where imageExtensions.contains(url.pathExtension.lowercased()) {
            guard let data = try? Data(contentsOf: url) else { continue }
            let id = uuid(fromContent: data)
            guard !seen.contains(id) else { continue }
            seen.insert(id)
            try? data.write(to: dir.appendingPathComponent(url.lastPathComponent))
        }
    }
}
