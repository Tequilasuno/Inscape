import Foundation

// 元数据标注流水线：视觉模型（qwen3-vl-235b）看图 → 10 维标签 JSON → 本地缓存。
// 缓存按壁纸稳定 ID 存 Application Support/AIWallpaper/Annotations/<id>.json，
// 目录刷新时命中缓存直接回填，只有新图才调 API（增量标注）。
enum AnnotationService {

    static var model: String {
        UserDefaults.standard.string(forKey: "annotationModel") ?? "qwen/qwen3-vl-235b-a22b-instruct"
    }

    private static var cacheDir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIWallpaper/Annotations")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func cached(for id: UUID) -> WallpaperMetadata? {
        let url = cacheDir.appendingPathComponent("\(id.uuidString).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WallpaperMetadata.self, from: data)
    }

    private static func save(_ metadata: WallpaperMetadata, for id: UUID) {
        let url = cacheDir.appendingPathComponent("\(id.uuidString).json")
        if let data = try? JSONEncoder().encode(metadata) {
            try? data.write(to: url)
        }
    }

    /// 是否还是占位元数据（需要标注）
    static func needsAnnotation(_ wallpaper: Wallpaper) -> Bool {
        wallpaper.metadata.scene == ["待标注"] || wallpaper.metadata.elements == ["待标注"]
    }

    /// 标注单张：降采样 → 视觉模型 → 严格 JSON → 解码并缓存
    static func annotate(_ wallpaper: Wallpaper) async throws -> WallpaperMetadata {
        guard let dataURL = OpenRouterClient.imageDataURL(path: wallpaper.imagePath) else {
            throw OpenRouterClient.ClientError.badResponse("图片读取失败 \(wallpaper.title)")
        }
        let messages: [[String: Any]] = [
            // 提示词即规范：schema（结构层）+ 词表（词表层，Vocabulary.json 动态注入）
            ["role": "system", "content": systemPrompt + "\n\n词表约束：\n" + VocabularyStore.promptSection],
            ["role": "user", "content": [
                ["type": "image_url", "image_url": ["url": dataURL]],
                ["type": "text", "text": "请标注这张壁纸，只输出 JSON。"],
            ]],
        ]
        let reply = try await OpenRouterClient.chat(model: model, messages: messages,
                                                    temperature: 0.2, maxTokens: 900)
        guard let json = OpenRouterClient.extractJSON(reply),
              let metadata = try? JSONDecoder().decode(WallpaperMetadata.self, from: json) else {
            throw OpenRouterClient.ClientError.badResponse("标注 JSON 解析失败：\(reply.prefix(120))")
        }
        // 校验层：同义变体改写为规范词，词表外剔除进候选池，打词表版本号
        let validated = VocabularyStore.validate(metadata)
        save(validated, for: wallpaper.id)
        return validated
    }

    /// 词表版本过期判定（批量重标依据；仅对已真实标注的条目有意义）
    static func isOutdated(_ metadata: WallpaperMetadata) -> Bool {
        metadata.scene != ["待标注"]
            && (metadata.vocabVersion ?? 1) < VocabularyStore.current.version
    }

    static func deleteCache(for id: UUID) {
        try? FileManager.default.removeItem(at: cacheDir.appendingPathComponent("\(id.uuidString).json"))
    }

    /// 提示词即 schema：字段名/枚举值与 WallpaperMetadata 严格一致，解码失败=标注失败
    private static let systemPrompt = """
    你是壁纸元数据标注器。观察图片，输出且仅输出一个 JSON 对象，字段如下（值为中文短词，数组 1-4 项）：
    {
      "elements": ["图中主要元素，粒度规则见下方词表约束"],
      "mood": ["情绪氛围，只能用下方词表约束里给出的词"],
      "color": {"dominant": ["主色 1-3 项，色系规则见下方词表约束"], "brightness": "light|dark|mixed", "warmth": "warm|cool|mixed", "contrast": "high|medium|low"},
      "scene": ["场景类型，只能用下方词表约束里给出的词"],
      "theme": ["主题风格，只能用下方词表约束里给出的词"],
      "lighting": {"sources": ["光源"], "direction": "frontlit|backlit|sidelit|ambient", "intensity": "high|medium|low"},
      "depth": {"openness": "vast|open|medium|enclosed", "layers": 1到4的整数},
      "composition": {"focalPoint": "center|upper-left|upper-right|lower-left|lower-right|left|right", "weight": "top-heavy|bottom-heavy|left-heavy|right-heavy|balanced", "clearZones": ["画面中留白适合放桌面图标的区域，如 左上/右侧"]},
      "temporal": {"timeOfDay": "dawn|morning|afternoon|evening|night|any", "season": "spring|summer|autumn|winter|any"},
      "energy": "very-low|low|low-medium|medium|medium-high|high|very-high"
    }
    带 | 的字段必须从给定英文枚举中选；其余用中文。不要输出任何 JSON 以外的内容。
    """
}
