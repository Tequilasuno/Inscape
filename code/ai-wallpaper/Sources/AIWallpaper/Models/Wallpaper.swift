import Foundation

struct Wallpaper: Identifiable, Hashable {
    let id: UUID
    let source: WallpaperSource
    var title: String
    var imagePath: String              // 本地文件路径
    var metadata: WallpaperMetadata
    var isFavorite: Bool
    var createdAt: Date

    init(id: UUID = UUID(),
         source: WallpaperSource,
         title: String,
         imagePath: String,
         metadata: WallpaperMetadata,
         isFavorite: Bool = false,
         createdAt: Date = Date()) {
        self.id = id
        self.source = source
        self.title = title
        self.imagePath = imagePath
        self.metadata = metadata
        self.isFavorite = isFavorite
        self.createdAt = createdAt
    }
}

enum WallpaperSource: String, Codable, CaseIterable {
    case seed, community, generated

    var displayName: String {
        switch self {
        case .seed: return "种子库"
        case .community: return "社区"
        case .generated: return "自创建"
        }
    }
}
