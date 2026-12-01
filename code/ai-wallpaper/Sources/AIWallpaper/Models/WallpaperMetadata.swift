import Foundation

// 10 维元数据
struct WallpaperMetadata: Codable, Hashable {
    var elements: [String]           // 图中元素
    var mood: [String]               // 情绪氛围
    var color: ColorInfo             // 色调
    var scene: [String]              // 场景类型
    var theme: [String]              // 主题风格
    var lighting: LightingInfo       // 光影
    var depth: DepthInfo             // 空间感
    var composition: CompositionInfo // 构图
    var temporal: TemporalInfo       // 时间感
    var energy: EnergyLevel          // 能量级别
    var vocabVersion: Int?           // 标注时的词表版本（nil=v1 无词表时代；批量重标按此判旧）
}

struct ColorInfo: Codable, Hashable {
    var dominant: [String]
    var brightness: String           // light / dark / mixed
    var warmth: String               // warm / cool / mixed
    var contrast: String             // high / medium / low
}

struct LightingInfo: Codable, Hashable {
    var sources: [String]
    var direction: String            // frontlit / backlit / sidelit / ambient
    var intensity: String            // high / medium / low
}

struct DepthInfo: Codable, Hashable {
    var openness: String             // vast / open / medium / enclosed
    var layers: Int
}

struct CompositionInfo: Codable, Hashable {
    var focalPoint: String           // center / upper-left / upper-right / ...
    var weight: String               // top-heavy / balanced / ...
    var clearZones: [String]         // 适合放图标的区域
}

struct TemporalInfo: Codable, Hashable {
    var timeOfDay: String            // dawn / morning / afternoon / evening / night
    var season: String               // spring / summer / autumn / winter / any
}

extension WallpaperMetadata {
    /// 目录实时读取的壁纸暂无标注，用占位元数据（后续接真实标注流水线替换）
    static let placeholder = WallpaperMetadata(
        elements: ["待标注"],
        mood: ["待标注"],
        color: ColorInfo(dominant: ["待标注"], brightness: "unknown", warmth: "unknown", contrast: "unknown"),
        scene: ["待标注"],
        theme: ["待标注"],
        lighting: LightingInfo(sources: [], direction: "unknown", intensity: "unknown"),
        depth: DepthInfo(openness: "unknown", layers: 1),
        composition: CompositionInfo(focalPoint: "unknown", weight: "unknown", clearZones: []),
        temporal: TemporalInfo(timeOfDay: "any", season: "any"),
        energy: .medium)
}

enum EnergyLevel: String, Codable, Hashable {
    case veryLow = "very-low"
    case low
    case lowMedium = "low-medium"
    case medium
    case mediumHigh = "medium-high"
    case high
    case veryHigh = "very-high"

    var displayName: String {
        switch self {
        case .veryLow: return "极低"
        case .low: return "低"
        case .lowMedium: return "中低"
        case .medium: return "中"
        case .mediumHigh: return "中高"
        case .high: return "高"
        case .veryHigh: return "极高"
        }
    }
}
