import Foundation

// 本地库传统检索（2026-07-10 拍板：banner 一次性检索不走模型，零成本零延迟离线可用；
// 多轮对话仍走 ChatService 模型路径）。
//
// 核心技巧：反向词表匹配，不分词——拿受控词汇（全库标注收集 + 同义词字典）逐词
// query.contains() 反查，"安静的夜晚星空"无需分词即命中「安静」「夜晚」「星空」。
// 字典为磁盘 JSON（SearchDict.json，Templates.json 同款可微调惯例），
// 词表缺词/属性缺触发词 → 补一行字典即修（标定冲刺模式）。
enum LibrarySearch {

    struct Result {
        let wallpapers: [Wallpaper]
        let replyText: String
        let terms: String        // 命中词展示串，如「安静」「星空」
        let topScore: Double     // 最高分（调用方判定相关性高低，≥5 视为高相关）
    }

    // MARK: - 字典（磁盘 JSON，首次运行写默认值）

    struct SearchDict: Codable {
        var synonyms: [String: [String]]            // 规范词 → 变体（含规范词本身参与匹配）
        var attributes: [String: [String: [String]]]  // 维度 → (取值 → 触发词)
        var fillers: [String]                       // 填充词（归一化时剥除）
    }

    private static let dictURL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("AIWallpaper/SearchDict.json")

    private static let defaultDict = SearchDict(
        synonyms: [
            "星空": ["银河", "夜空", "星海", "星星"],
            "安静": ["静谧", "平静", "舒缓", "宁静", "安宁"],
            "梦幻": ["唯美", "浪漫"],
            "壮阔": ["宏伟", "震撼", "大气"],
            "山": ["雪山", "山脉", "山峰", "群山"],
            "海": ["海洋", "大海", "海面", "海边"],
            "城市": ["都市", "街道", "城景"],
            "动漫": ["二次元", "动画", "插画"],
            "科技": ["赛博", "未来", "机械", "科幻"],
            "自然": ["风景", "森林", "植物", "田野"],
            "治愈": ["清新", "温柔", "温暖"],
            // 颜色组不在此维护：由 VocabularyStore.searchSynonyms 从基础色字派生（单一事实源）
        ],
        attributes: [
            "brightness": ["dark": ["深色", "暗", "夜"], "light": ["浅色", "明亮", "亮", "白"]],
            "warmth": ["warm": ["暖"], "cool": ["冷", "清冷", "冷淡"]],
            "timeOfDay": ["night": ["夜", "晚上", "夜晚", "深夜"], "dawn": ["黎明", "日出", "清晨"],
                          "morning": ["早晨", "上午"], "evening": ["黄昏", "傍晚", "日落", "夕阳"]],
            "energy": ["high": ["活力", "热血", "动感", "燃"], "low": ["平静", "舒缓", "治愈", "安静", "放松"]],
        ],
        fillers: ["我想要", "想要一张", "想要", "来一张", "来张", "换一张", "换个", "给我",
                  "推荐", "找找", "找一张", "一点的", "一点", "点的", "壁纸", "背景", "风格", "的图", "的"])

    private static var cachedDict: SearchDict?

    private static func dict() -> SearchDict {
        if let cachedDict { return cachedDict }
        if let data = try? Data(contentsOf: dictURL),
           let loaded = try? JSONDecoder().decode(SearchDict.self, from: data) {
            cachedDict = loaded
            return loaded
        }
        // 首次运行落盘默认字典，供用户直接微调
        if let data = try? JSONEncoder().encode(defaultDict) {
            try? data.write(to: dictURL)
        }
        cachedDict = defaultDict
        return defaultDict
    }

    // MARK: - 检索

    /// 返回 nil = 零命中（调用方回退模型/情景推荐）
    static func search(_ query: String, in library: [Wallpaper], signals: ContextSignals) -> Result? {
        let d = dict()

        // 1. 归一化：剥填充词（长词优先，避免"想要"吃掉"我想要"的残段）
        var q = query
        for filler in d.fillers.sorted(by: { $0.count > $1.count }) {
            q = q.replacingOccurrences(of: filler, with: " ")
        }

        // 2a. 内容词命中：同义词组（词汇单一事实源派生 + SearchDict 查询侧补充），
        // 规范词或任一变体出现即整组入选——标注说的话和检索听的话同源
        let synonymGroups = VocabularyStore.searchSynonyms.merging(d.synonyms) { vocab, _ in vocab }
        var contentTerms = Set<String>()   // 参与字段匹配的词（含变体）
        var displayTerms = [String]()      // 回复文案里展示的命中词
        for (canon, variants) in synonymGroups {
            let group = [canon] + variants
            if group.contains(where: { q.contains($0) }) {
                contentTerms.formUnion(group)
                displayTerms.append(canon)
            }
        }
        // 2b. 库内受控词直接命中（标注产出的词不一定都进了同义词典）
        var vocab = Set<String>()
        for w in library {
            vocab.formUnion(w.metadata.elements)
            vocab.formUnion(w.metadata.mood)
            vocab.formUnion(w.metadata.scene)
            vocab.formUnion(w.metadata.theme)
            vocab.formUnion(w.metadata.color.dominant)
        }
        vocab = vocab.filter { $0 != "待标注" && $0.count >= 2 }
        for term in vocab where q.contains(term) && !contentTerms.contains(term) {
            contentTerms.insert(term)
            displayTerms.append(term)
        }
        // 2c. 属性触发：深色→brightness=dark 等
        var wanted = [String: String]()    // 维度 → 期望值
        for (field, values) in d.attributes {
            for (value, triggers) in values where triggers.contains(where: { q.contains($0) }) {
                wanted[field] = value
                if let hit = triggers.first(where: { q.contains($0) }) { displayTerms.append(hit) }
            }
        }
        guard !contentTerms.isEmpty || !wanted.isEmpty else {
            // 检索 miss 的查询词进候选池：语义缺口攒批后 LLM 判归属 + 人工审批入表（离线烘焙语义闭环）
            VocabularyStore.addCandidate(q.replacingOccurrences(of: " ", with: ""), dimension: "query")
            return nil
        }

        // 3. 加权评分（几百张内线性扫，毫秒级）
        func hits(_ field: [String]) -> Int {
            field.filter { v in contentTerms.contains(where: { v.contains($0) || $0.contains(v) }) }.count
        }
        let scored: [(Wallpaper, Double)] = library.map { w in
            let m = w.metadata
            var score = 0.0
            score += Double(hits(m.elements) + hits(m.scene) + hits(m.theme)) * 3
            score += Double(hits(m.mood)) * 2.5
            score += Double(hits(m.color.dominant)) * 2
            if let v = wanted["brightness"], m.color.brightness == v { score += 1.5 }
            if let v = wanted["warmth"], m.color.warmth == v { score += 1.5 }
            if let v = wanted["timeOfDay"], m.temporal.timeOfDay == v { score += 1.5 }
            if let v = wanted["energy"] {
                let low: Set<EnergyLevel> = [.veryLow, .low, .lowMedium]
                let high: Set<EnergyLevel> = [.mediumHigh, .high, .veryHigh]
                if (v == "low" && low.contains(m.energy)) || (v == "high" && high.contains(m.energy)) { score += 1.5 }
            }
            if contentTerms.contains(where: { w.title.contains($0) }) { score += 1 }
            // 情景信号加成：查询没指定该维度时才生效（复用规则推荐思路）
            if wanted["brightness"] == nil, signals.appearance == .dark, m.color.brightness == "dark" { score += 0.5 }
            if wanted["timeOfDay"] == nil, (signals.hour >= 20 || signals.hour < 6), m.temporal.timeOfDay == "night" { score += 0.5 }
            return (w, score)
        }

        // 4. 阈值 + Top4：纯属性查询 1.5（如只说"深色"）；有内容词 2.0——
        // 单一颜色（×2）或情绪（×2.5）命中即可返回（"粉色"单查曾因 3.0 阈值漏掉颜色命中）
        let threshold = contentTerms.isEmpty ? 1.5 : 2.0
        let top = scored.filter { $0.1 >= threshold }.sorted { $0.1 > $1.1 }.prefix(4)
        guard !top.isEmpty else { return nil }

        var seen = Set<String>()
        let uniqueTerms = displayTerms.filter { seen.insert($0).inserted }
        let terms = uniqueTerms.prefix(4).map { "「\($0)」" }.joined()
        print("检索[\(query)] → 命中\(terms) 返回 \(top.count) 张（最高分 \(top.first!.1)）")
        return Result(wallpapers: top.map(\.0),
                      replyText: "按\(terms)找到 \(top.count) 张，点卡片可查看或设为壁纸",
                      terms: terms,
                      topScore: top.first!.1)
    }
}
