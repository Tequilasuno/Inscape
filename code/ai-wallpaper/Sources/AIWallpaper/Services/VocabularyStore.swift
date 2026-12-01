import Foundation

// 标注词汇单一事实源（标注规范规格 v1，2026-07-13）：
// 一处定义、四处使用——标注 prompt 注入 / 返回校验 / 检索同义组派生 / 版本化批量重标。
// 磁盘可调（Vocabulary.json），词表外的词进候选池（VocabCandidates.json）人工审批后入表。
struct Vocabulary: Codable {
    var version: Int
    var mood: [String: [String]]     // 规范词 → 同义变体
    var scene: [String: [String]]
    var theme: [String: [String]]
    var colorBases: [String]         // 基础色字（修饰字+基础色字组成两字词）
    var elementsRule: String         // elements 粒度规则（进 prompt，不做词表）
}

enum VocabularyStore {

    /// 候选池写入串行化（标注在后台线程、检索在主线程都会写）
    private static let candidateQueue = DispatchQueue(label: "vocab.candidates")

    private static let fileURL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("AIWallpaper/Vocabulary.json")
    private static let candidatesURL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("AIWallpaper/VocabCandidates.json")

    /// 词表 v2 = 数据驱动初版（两代 21 份标注聚合归并，2026-07-13 定稿）；v1 = 无词表时代
    static let builtinDefault = Vocabulary(
        version: 2,
        mood: [
            "宁静": ["安静", "静谧", "平和", "平静"],
            "治愈": ["温柔", "舒缓"],
            "梦幻": ["唯美", "浪漫"],
            "孤寂": ["孤独", "寂寥"],
            "神秘": ["幽邃", "诡秘"],
            "壮阔": ["震撼", "史诗", "宏伟", "大气"],
            "热烈": ["活力", "热血", "燃", "动感"],
            "忧郁": ["哀愁", "低沉"],
            "温馨": ["温暖", "惬意"],
            "清新": ["明快", "轻盈"],
            "紧张": ["压迫", "不安"],
            "庄严": ["肃穆", "神圣"],
        ],
        scene: [
            "星空": ["夜空"], "海边": ["海洋", "海岸"], "山地": ["群山", "山峦", "山脉"],
            "城市": ["都市", "街道"], "森林": ["丛林", "树林"], "田野": ["草原", "草地"],
            "天空": ["云海"], "雨景": [], "雪景": [], "沙漠": [], "室内": [],
            "废墟": ["城市废墟"], "火山": [], "抽象": ["几何", "纹理"],
        ],
        theme: [
            "动漫插画": ["二次元", "动画", "插画"], "写实摄影": ["摄影"],
            "赛博朋克": ["科幻霓虹", "未来都市"], "奇幻": ["魔幻"], "极简": ["简约"],
            "自然风光": ["风景"], "像素风": [], "水彩": ["水墨"],
            "3D渲染": ["三维"], "复古": ["怀旧"],
        ],
        colorBases: ["黑", "白", "灰", "蓝", "青", "绿", "黄", "橙", "红", "粉", "紫", "棕", "金", "银"],
        elementsRule: "2-4 字具体名词，可数可指（写「雪山」不写「自然」）；1-4 项按视觉显著度排序；禁止形容词单独成词")

    private static var cached: Vocabulary?

    static var current: Vocabulary {
        if let cached { return cached }
        if let data = try? Data(contentsOf: fileURL),
           let loaded = try? JSONDecoder().decode(Vocabulary.self, from: data) {
            cached = loaded
            return loaded
        }
        if let data = try? JSONEncoder().encode(builtinDefault) {
            try? data.write(to: fileURL)   // 首次落盘，供直接微调
        }
        cached = builtinDefault
        return builtinDefault
    }

    // MARK: - prompt 注入片段

    static var promptSection: String {
        let v = current
        func line(_ dict: [String: [String]]) -> String { dict.keys.sorted().joined(separator: "/") }
        return """
        mood 必须从这些词里选（1-3 项）：\(line(v.mood))
        scene 必须从这些词里选（1-2 项）：\(line(v.scene))
        theme 必须从这些词里选（1-2 项）：\(line(v.theme))
        color.dominant（1-3 项）：基础色系必须从 \(v.colorBases.joined(separator: "/")) 里选，可加一个修饰字组成两字词（如 深蓝/暖橙/淡粉），修饰字不得替换基础色字；画面有可感知的粉/紫等次要色调也要列出
        elements：\(v.elementsRule)
        """
    }

    // MARK: - 校验（就近映射 + 候选池，拍板③）

    /// 逐维验收：同义变体改写为规范词；词表外剔除并进候选池；打上词表版本号
    static func validate(_ metadata: WallpaperMetadata) -> WallpaperMetadata {
        let v = current
        var m = metadata
        m.mood = normalize(m.mood, against: v.mood, dimension: "mood")
        m.scene = normalize(m.scene, against: v.scene, dimension: "scene")
        m.theme = normalize(m.theme, against: v.theme, dimension: "theme")
        m.color.dominant = m.color.dominant.filter { word in
            let ok = v.colorBases.contains { word.contains($0) } && word.count <= 3
            if !ok { addCandidate(word, dimension: "color") }
            return ok
        }
        m.vocabVersion = v.version
        return m
    }

    private static func normalize(_ words: [String],
                                  against table: [String: [String]],
                                  dimension: String) -> [String] {
        var out: [String] = []
        for word in words {
            if table[word] != nil {
                out.append(word)                                    // 已是规范词
            } else if let canon = table.first(where: { $0.value.contains(word) })?.key {
                out.append(canon)                                   // 同义变体 → 改写
            } else {
                addCandidate(word, dimension: dimension)            // 词表外 → 候选池
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    /// 候选池：词表外的标注词 / 检索 miss 的查询词，攒批后 LLM 判归属 + 人工审批入表
    static func addCandidate(_ word: String, dimension: String) {
        guard !word.isEmpty, word.count <= 8, word != "待标注" else { return }
        candidateQueue.async {
            var pool = (try? JSONDecoder().decode([String: [String: Int]].self,
                                                  from: (try? Data(contentsOf: candidatesURL)) ?? Data())) ?? [:]
            pool[dimension, default: [:]][word, default: 0] += 1
            if let data = try? JSONEncoder().encode(pool) {
                try? data.write(to: candidatesURL)
            }
            print("候选池 +[\(dimension)] \(word)")
        }
    }

    // MARK: - 检索同义组派生（检索端与标注端同源）

    /// mood/scene/theme 的同义组 + 由基础色字生成的颜色组（「粉色」→ 含"粉"的任何标注词）
    static var searchSynonyms: [String: [String]] {
        let v = current
        var merged = v.mood.merging(v.scene) { a, _ in a }.merging(v.theme) { a, _ in a }
        for base in v.colorBases {
            merged["\(base)色", default: []].append(base)
        }
        return merged
    }
}
