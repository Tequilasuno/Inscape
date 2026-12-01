import Foundation

// Mock 数据提供（后续按接入计划逐步替换为真实服务）
enum MockDataService {

    // MARK: - 种子库

    /// 种子图片文件名（bundle SeedLibrary 目录内）→ 标题 + 手写 10 维元数据
    private static let seedEntries: [(file: String, title: String, metadata: WallpaperMetadata)] = [
        ("seed-01.png", "仰望星河的少年", WallpaperMetadata(
            elements: ["少年", "星空", "数据光流", "城市剪影"],
            mood: ["憧憬", "宁静", "梦幻"],
            color: ColorInfo(dominant: ["深蓝", "金色", "青色"], brightness: "dark", warmth: "cool", contrast: "high"),
            scene: ["数字空间", "夜景"],
            theme: ["科幻插画", "赛博"],
            lighting: LightingInfo(sources: ["星光", "数据光流"], direction: "backlit", intensity: "medium"),
            depth: DepthInfo(openness: "vast", layers: 3),
            composition: CompositionInfo(focalPoint: "center", weight: "balanced", clearZones: ["upper-left", "upper-right"]),
            temporal: TemporalInfo(timeOfDay: "night", season: "any"),
            energy: .lowMedium)),
        ("seed-02.png", "破风前行", WallpaperMetadata(
            elements: ["奔跑的少年", "虚影人群", "星尘轨迹"],
            mood: ["奋进", "张力", "决心"],
            color: ColorInfo(dominant: ["深蓝", "青色", "金色"], brightness: "dark", warmth: "cool", contrast: "high"),
            scene: ["数字空间"],
            theme: ["科幻插画", "动漫"],
            lighting: LightingInfo(sources: ["星尘光带"], direction: "backlit", intensity: "medium"),
            depth: DepthInfo(openness: "open", layers: 2),
            composition: CompositionInfo(focalPoint: "right", weight: "right-heavy", clearZones: ["upper-center"]),
            temporal: TemporalInfo(timeOfDay: "night", season: "any"),
            energy: .high)),
        ("seed-03.png", "晨雾中的立石", WallpaperMetadata(
            elements: ["立石", "荒原", "晨雾", "远山"],
            mood: ["宁静", "苍茫", "沉思"],
            color: ColorInfo(dominant: ["米白", "灰绿", "暖橙"], brightness: "light", warmth: "warm", contrast: "low"),
            scene: ["自然", "荒原"],
            theme: ["风光摄影", "极简"],
            lighting: LightingInfo(sources: ["晨光"], direction: "sidelit", intensity: "low"),
            depth: DepthInfo(openness: "vast", layers: 4),
            composition: CompositionInfo(focalPoint: "right", weight: "balanced", clearZones: ["left", "upper-left"]),
            temporal: TemporalInfo(timeOfDay: "dawn", season: "autumn"),
            energy: .veryLow)),
        ("seed-04.png", "星尘漫游", WallpaperMetadata(
            elements: ["漂浮的少年", "光粒子漩涡", "气泡"],
            mood: ["梦幻", "自由", "沉浸"],
            color: ColorInfo(dominant: ["蓝紫", "金色", "青色"], brightness: "dark", warmth: "cool", contrast: "high"),
            scene: ["数字空间", "梦境"],
            theme: ["科幻插画", "动漫"],
            lighting: LightingInfo(sources: ["粒子光", "星光"], direction: "ambient", intensity: "high"),
            depth: DepthInfo(openness: "vast", layers: 3),
            composition: CompositionInfo(focalPoint: "center", weight: "balanced", clearZones: ["lower-left", "lower-right"]),
            temporal: TemporalInfo(timeOfDay: "night", season: "any"),
            energy: .mediumHigh)),
        ("seed-05.png", "荒原晨光", WallpaperMetadata(
            elements: ["立石", "荒原", "薄雾", "远山"],
            mood: ["宁静", "辽阔"],
            color: ColorInfo(dominant: ["暖白", "褐绿", "淡蓝"], brightness: "light", warmth: "warm", contrast: "low"),
            scene: ["自然", "荒原"],
            theme: ["风光摄影", "极简"],
            lighting: LightingInfo(sources: ["晨光"], direction: "sidelit", intensity: "medium"),
            depth: DepthInfo(openness: "vast", layers: 4),
            composition: CompositionInfo(focalPoint: "right", weight: "balanced", clearZones: ["left", "upper-center"]),
            temporal: TemporalInfo(timeOfDay: "morning", season: "autumn"),
            energy: .low)),
        ("seed-06.png", "雾海远山", WallpaperMetadata(
            elements: ["立石", "雾海", "远山", "草原"],
            mood: ["宁静", "空灵"],
            color: ColorInfo(dominant: ["淡金", "灰蓝", "米白"], brightness: "light", warmth: "mixed", contrast: "low"),
            scene: ["自然", "荒原"],
            theme: ["风光摄影", "极简"],
            lighting: LightingInfo(sources: ["晨光", "天光"], direction: "backlit", intensity: "low"),
            depth: DepthInfo(openness: "vast", layers: 5),
            composition: CompositionInfo(focalPoint: "right", weight: "balanced", clearZones: ["left", "center"]),
            temporal: TemporalInfo(timeOfDay: "dawn", season: "autumn"),
            energy: .veryLow)),
        ("seed-07.png", "触碰星球的人", WallpaperMetadata(
            elements: ["人物", "发光球体", "气泡", "光雨"],
            mood: ["好奇", "神秘", "专注"],
            color: ColorInfo(dominant: ["深蓝", "紫色", "金色"], brightness: "dark", warmth: "cool", contrast: "high"),
            scene: ["数字空间", "宇宙"],
            theme: ["科幻插画"],
            lighting: LightingInfo(sources: ["球体光"], direction: "frontlit", intensity: "high"),
            depth: DepthInfo(openness: "open", layers: 2),
            composition: CompositionInfo(focalPoint: "center", weight: "balanced", clearZones: ["upper-right", "lower-left"]),
            temporal: TemporalInfo(timeOfDay: "night", season: "any"),
            energy: .medium)),
        ("seed-08.png", "AI 时代", WallpaperMetadata(
            elements: ["文字标语", "星空", "行走的人", "光之路"],
            mood: ["激励", "希望"],
            color: ColorInfo(dominant: ["深蓝", "金色"], brightness: "dark", warmth: "cool", contrast: "high"),
            scene: ["星空", "概念"],
            theme: ["文字海报", "星空"],
            lighting: LightingInfo(sources: ["星光", "地面反光"], direction: "backlit", intensity: "medium"),
            depth: DepthInfo(openness: "vast", layers: 3),
            composition: CompositionInfo(focalPoint: "upper-center", weight: "top-heavy", clearZones: ["lower-left", "lower-right"]),
            temporal: TemporalInfo(timeOfDay: "night", season: "any"),
            energy: .medium)),
        ("seed-09.png", "悬崖与光立方", WallpaperMetadata(
            elements: ["少年", "发光立方体", "悬崖", "远处人群"],
            mood: ["抉择", "神秘", "孤独"],
            color: ColorInfo(dominant: ["深蓝", "青色"], brightness: "dark", warmth: "cool", contrast: "medium"),
            scene: ["数字空间", "梦境"],
            theme: ["科幻插画", "动漫"],
            lighting: LightingInfo(sources: ["立方体光"], direction: "frontlit", intensity: "medium"),
            depth: DepthInfo(openness: "open", layers: 3),
            composition: CompositionInfo(focalPoint: "upper-left", weight: "left-heavy", clearZones: ["lower-right", "center"]),
            temporal: TemporalInfo(timeOfDay: "night", season: "any"),
            energy: .lowMedium)),
        ("seed-10.png", "夜樱", WallpaperMetadata(
            elements: ["樱花树", "飘落花瓣", "夜色"],
            mood: ["温柔", "静谧", "浪漫"],
            color: ColorInfo(dominant: ["粉色", "黑色", "灰绿"], brightness: "dark", warmth: "warm", contrast: "high"),
            scene: ["自然", "夜景"],
            theme: ["摄影", "日系"],
            lighting: LightingInfo(sources: ["月光"], direction: "ambient", intensity: "low"),
            depth: DepthInfo(openness: "medium", layers: 2),
            composition: CompositionInfo(focalPoint: "upper-left", weight: "left-heavy", clearZones: ["right", "lower-right"]),
            temporal: TemporalInfo(timeOfDay: "night", season: "spring"),
            energy: .low)),
        ("seed-11.jpg", "液态星尘", WallpaperMetadata(
            elements: ["液态金属形体", "星点"],
            mood: ["极简", "冷冽", "未来感"],
            color: ColorInfo(dominant: ["黑色", "银白"], brightness: "dark", warmth: "cool", contrast: "high"),
            scene: ["抽象", "宇宙"],
            theme: ["抽象艺术", "单色"],
            lighting: LightingInfo(sources: ["高光反射"], direction: "ambient", intensity: "medium"),
            depth: DepthInfo(openness: "vast", layers: 2),
            composition: CompositionInfo(focalPoint: "center", weight: "balanced", clearZones: ["upper-right", "lower-right"]),
            temporal: TemporalInfo(timeOfDay: "night", season: "any"),
            energy: .lowMedium)),
        ("seed-12.jpg", "雪山银河", WallpaperMetadata(
            elements: ["银河", "雪山", "星空", "流星"],
            mood: ["壮阔", "宁静", "敬畏"],
            color: ColorInfo(dominant: ["深蓝", "暖橙", "白色"], brightness: "dark", warmth: "mixed", contrast: "high"),
            scene: ["自然", "星空"],
            theme: ["风光摄影", "星空"],
            lighting: LightingInfo(sources: ["银河", "地平线余晖"], direction: "backlit", intensity: "medium"),
            depth: DepthInfo(openness: "vast", layers: 3),
            composition: CompositionInfo(focalPoint: "center", weight: "bottom-heavy", clearZones: ["upper-left", "upper-right"]),
            temporal: TemporalInfo(timeOfDay: "night", season: "any"),
            energy: .low)),
        ("seed-13.jpg", "日出千机", WallpaperMetadata(
            elements: ["爆发的太阳", "云海", "山谷", "环形轨道"],
            mood: ["炽烈", "史诗", "张力"],
            color: ColorInfo(dominant: ["红橙", "黑色", "白色"], brightness: "dark", warmth: "warm", contrast: "high"),
            scene: ["概念", "天空"],
            theme: ["复古版画", "艺术插画"],
            lighting: LightingInfo(sources: ["太阳"], direction: "backlit", intensity: "high"),
            depth: DepthInfo(openness: "vast", layers: 4),
            composition: CompositionInfo(focalPoint: "upper-center", weight: "top-heavy", clearZones: ["lower-left", "lower-right"]),
            temporal: TemporalInfo(timeOfDay: "dawn", season: "any"),
            energy: .veryHigh)),
    ]

    static func seedWallpapers() -> [Wallpaper] {
        seedEntries.compactMap { entry in
            guard let url = seedImageURL(entry.file) else {
                print("⚠️ 种子图片缺失: \(entry.file)")
                return nil
            }
            return Wallpaper(source: .seed, title: entry.title,
                             imagePath: url.path, metadata: entry.metadata)
        }
    }

    private static func seedImageURL(_ fileName: String) -> URL? {
        let name = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        return Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "SeedLibrary")
    }

    // MARK: - 社区库（复用种子图片，换标题和元数据标注）

    private static let communityTitlePrefixes = [
        "静谧时刻", "光的呼吸", "夜航", "云端漫步", "无人之境", "微光", "远方",
        "沉浸", "梦的边缘", "第一缕光", "宇宙尘埃", "山海之间", "空白页",
        "慢下来", "临界点", "回声", "拂晓", "深空信号", "花期", "屏息",
        "流动", "新大陆", "静电", "余晖",
    ]

    static func communityWallpapers() -> [Wallpaper] {
        let seeds = seedWallpapers()
        guard !seeds.isEmpty else { return [] }
        return communityTitlePrefixes.enumerated().map { index, title in
            let base = seeds[index % seeds.count]
            return Wallpaper(source: .community,
                             title: "\(title) · \(base.title)",
                             imagePath: base.imagePath,
                             metadata: base.metadata,
                             createdAt: Date().addingTimeInterval(-Double(index) * 86_400))
        }
    }

    // MARK: - AI 对话 mock

    static let replyTemplates = [
        "根据你的描述，推荐这几张壁纸：",
        "这些壁纸可能符合你的想法：",
        "为你找到了以下匹配的壁纸：",
        "从库里挑了几张接近的，看看喜不喜欢：",
        "试试这几张，感觉和你说的氛围很搭：",
    ]

    /// 随机回复 + 随机推荐 1-2 张（mock 不理解上下文）
    static func mockReply(from pool: [Wallpaper]) -> ChatMessage {
        let picks = Array(pool.shuffled().prefix(Int.random(in: 1...2)))
        return ChatMessage(role: .assistant,
                           content: replyTemplates.randomElement()!,
                           wallpapers: picks.isEmpty ? nil : picks)
    }

    static var replyDelay: Duration { .milliseconds(Int.random(in: 500...1000)) }

    // MARK: - 自创建 mock

    /// 延迟后从种子库随机选 2 张作为"生成结果"
    static func mockGenerate(from pool: [Wallpaper]) -> [Wallpaper] {
        Array(pool.filter { $0.source == .seed }.shuffled().prefix(2))
    }

    static var generateDelay: Duration { .milliseconds(Int.random(in: 2000...3000)) }

    // MARK: - 引导页 vibe

    struct VibeOption: Identifiable {
        let id: String
        let name: String
        let seedFile: String
        var imagePath: String? { seedImageURL(seedFile)?.path }
    }

    static let vibeOptions: [VibeOption] = [
        VibeOption(id: "calm_nature", name: "宁静自然", seedFile: "seed-03.png"),
        VibeOption(id: "starry_cosmos", name: "星夜宇宙", seedFile: "seed-12.jpg"),
        VibeOption(id: "dreamy_illustration", name: "梦幻插画", seedFile: "seed-04.png"),
        VibeOption(id: "minimal_abstract", name: "极简抽象", seedFile: "seed-11.jpg"),
    ]
}
