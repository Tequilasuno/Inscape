import CryptoKit
import Foundation

// 实验室引导流程配置（规格 docs/工作流规格/实验室引导流程/实验室引导流程规格.md §0、§7.6）
// 三份 JSON：lab-flow（步骤 + 引导任务）/ lab-presets（映射与规则）/ lab-chat-intents（对话操作，M4 使用）
// 加载顺序：Application Support/AIWallpaper/LabFlow/ 磁盘副本（可现场调参）→ 包内版本
// 校验失败：整份回退包内版本 + 日志写明坏引用，绝不崩溃

// MARK: - lab-flow.json

struct FlowConfig: Decodable {
    let schemaVersion: Int
    let predicates: [String: String]
    let checks: [String: String]
    let guides: [String: GuideDef]
    let steps: [FlowStep]
}

struct FlowStep: Decodable, Identifiable, Equatable {
    let id: String
    let order: Int
    let kind: String              // single / compound / toggleList / guided / system / finish
    let performer: String
    let title: String
    let hint: String
    let requires: [String]?
    let skipIf: [String]?
    let options: [FlowOption]?
    let questions: [FlowQuestion]?
    let guide: String?
    let defaultRule: String?
    let preview: String?
    let invalidates: [String]?
    let itemsFrom: String?
    let maxItems: Int?
    let emptyState: String?
    let tasks: [String]?
    let repeatable: Bool?
    let listTitle: String?
}

struct FlowOption: Decodable, Identifiable, Equatable {
    struct Cost: Decodable, Equatable { let yuan: Double; let note: String? }
    let id: String
    let label: String
    let detail: String?
    let action: String?
    let preset: String?
    let guide: String?
    let cost: Cost?
}

struct FlowQuestion: Decodable, Identifiable, Equatable {
    let id: String
    let label: String
    let options: [FlowOption]
    let defaultRule: String?
}

struct GuideDef: Decodable, Equatable {
    struct CheckRef: Decodable, Equatable { let check: String; let say: String; let fix: String? }
    struct AskMaterial: Decodable, Equatable { let options: [String]; let preselect: String? }
    let input: String
    let tools: [String]?
    let defaultTool: String?
    let say: [String: String]
    let checks: [CheckRef]?
    let askMaterial: AskMaterial?
    let followUp: [String: String]?
    let points: [String]?
    let maxZones: Int?
    let autoSwitchToBrushAfterTinyWand: Int?
}

// MARK: - lab-presets.json（只解码 M1 用到的段；其余段由原始字典做路径校验）

struct LabPresets: Decodable {
    struct Anchor: Decodable { let anchor: [Double] }
    struct FeelP: Decodable {
        let materialStrength: Double, materialSpeed: Double
        let atmosphereDensity: Double, atmosphereSpeed: Double
        let personAmplitude: Double
    }
    struct WindP: Decodable { let degrees: Double; let swayFactor: Double; let atmosphereSpeedFactor: Double? }
    struct ParallaxP: Decodable {
        struct S: Decodable { let strength: Double }
        let off: S, subtle: S, strong: S
        let slotDepth: [String: Double]
    }
    struct MaterialP: Decodable { let label: String; let coverageMin: Double; let coverageMax: Double; let safeStrength: Double }
    struct GuessCond: Decodable {
        let lumaAbove: Double?, coverageBelow: Double?, surroundLumaBelow: Double?
        let hueRange: [Double]?, saturationAbove: Double?, saturationBelow: Double?, centerYAbove: Double?, centerYBelow: Double?
        let insideOrNearPerson: Bool?
    }
    struct GuessRule: Decodable { let material: String; let `if`: GuessCond }
    struct MaterialGuess: Decodable { let rules: [GuessRule] }
    struct RegionTools: Decodable { let wandTolerance: Double; let brushRadius: Double; let featherPx: Double }
    struct AtmosphereKindP: Decodable {
        let label: String
        let defaultRegion: [Double]
        let inFront: Bool
        let recommendIfKeywords: [String]?
        let recommendForSolid: Bool?
        let blockedIfBrightFlat: Bool?
        let recommendAlways: Bool?
        let recommendIfBrightFlat: Bool?
    }
    struct AtmosphereP: Decodable {
        struct BrightFlat: Decodable { let lumaAbove: Double; let saturationBelow: Double }
        let brightFlat: BrightFlat
        let kinds: [String: AtmosphereKindP]
        let orderPreference: [String]
    }
    struct DomainP: Decodable {
        let strengthCap: Double?
        let disabledMaterials: [String]?
        let disabledAtmosphere: [String]?
        let skipSteps: [String]?
    }
    struct DefaultRules: Decodable {
        struct FramingRule: Decodable { let start: [String]; let end: [String]; let fallback: String }
        struct LayersRule: Decodable { let ifPersonMaskConfidenceAtLeast: Double; let then: String; let `else`: String }
        struct ValueRule: Decodable { let value: String }
        struct TopPick: Decodable { let checkFirstN: Int }
        struct Checked: Decodable { let checked: [String] }
        struct ParallaxRule: Decodable {
            let vast: String, open: String, medium: String, enclosed: String, fallback: String
            let domainOverride: [String: String]
        }
        let framingFromFocalPoint: FramingRule
        let layersDefault: LayersRule
        let feelFromEnergy: [String: String]
        let windDefault: ValueRule
        let atmosphereTopPick: TopPick
        let personFreeDefaults: Checked
        let parallaxFromDepth: ParallaxRule
    }

    let framing: [String: Anchor]
    let feel: [String: FeelP]
    let wind: [String: WindP]
    let parallax: ParallaxP
    let defaultRules: DefaultRules
    let domains: [String: DomainP]
    let materials: [String: MaterialP]
    let materialGuess: MaterialGuess
    let regionTools: RegionTools
    let atmosphere: AtmosphereP
}

// MARK: - lab-chat-intents.json（M1 只做引用校验）

struct ChatIntentsConfig: Decodable {
    struct Op: Decodable { let command: String }
    let ops: [String: Op]
}

// MARK: - 加载与校验

struct LabFlowConfig {
    let flow: FlowConfig
    let presets: LabPresets
    let presetsRaw: [String: Any]
    let chat: ChatIntentsConfig
    let chatRaw: [String: Any]    // 对话：ops 参数表、系统提示词、示例（LabChatService 读）
    let source: String            // "disk" / "bundle"

    static let fileNames = ["lab-flow", "lab-presets", "lab-chat-intents"]

    /// 代码里实现了的具名项（JSON 只能引用这些名字）
    static let knownPredicates: Set<String> = ["hasImage", "enteredWithImage", "aspectOff16x9", "hasPerson", "personSplit", "domainAbstract"]
    static let knownChecks: Set<String> = ["coverageTooBig", "coverageTooSmall", "overlapsPerson", "touchesEdgeOnly",
                                           "pointOutsideRegion", "pointsOutsidePerson", "eyesTooFar", "frameTooSmall"]
    static let knownRules: Set<String> = ["none", "framingFromFocalPoint", "layersDefault", "feelFromEnergy", "windDefault",
                                          "atmosphereTopPick", "personFreeDefaults", "parallaxFromDepth"]
    static let knownActions: Set<String> = ["openLibraryPicker", "openGenerator", "setSolidBackground", "applyToDesktop", "saveOnly"]
    static let knownItemSources: Set<String> = ["atmosphereRecommendations", "personBehaviors"]
    static let knownCommands: Set<String> = Set(LabCommand.names).union(["none", "undo"])

    static var diskDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIWallpaper/LabFlow", isDirectory: true)
    }

    private static func bundleURL(_ name: String) -> URL? {
        Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "LabFlow")
    }

    /// 把包内 JSON 同步到磁盘：
    /// - 磁盘没有 → 拷贝
    /// - 磁盘副本没被手改过（内容仍等于上次拷贝的包内版本）且包内版本更新了 → 跟着更新
    /// - 磁盘副本被手改过 → 不动（现场调参优先）
    /// 上次拷贝的内容哈希记在同目录 .<name>.seeded
    static func seedDiskCopiesIfNeeded() {
        let fm = FileManager.default
        try? fm.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
        for name in fileNames {
            guard let src = bundleURL(name), let bundled = try? Data(contentsOf: src) else { continue }
            let dst = diskDirectory.appendingPathComponent("\(name).json")
            let marker = diskDirectory.appendingPathComponent(".\(name).seeded")
            let bundledHash = digest(bundled)
            let seededHash = try? String(contentsOf: marker, encoding: .utf8)
            let disk = try? Data(contentsOf: dst)
            // 没有标记 = 引入同步机制之前拷的副本（M1 开发期才有），按未手改处理
            let untouched = disk.map { d in seededHash.map { digest(d) == $0 } ?? true } ?? true
            guard disk == nil || (untouched && seededHash != bundledHash) else { continue }
            try? bundled.write(to: dst)
            try? bundledHash.write(to: marker, atomically: true, encoding: .utf8)
        }
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func load() -> LabFlowConfig {
        seedDiskCopiesIfNeeded()
        let disk = fileNames.map { diskDirectory.appendingPathComponent("\($0).json") }
        do {
            let config = try decode(urls: disk, source: "disk")
            let problems = validate(config)
            if problems.isEmpty { return config }
            NSLog("[LabFlow] 磁盘配置引用校验失败，回退包内版本：\n%@", problems.joined(separator: "\n"))
        } catch {
            NSLog("[LabFlow] 磁盘配置解析失败，回退包内版本：%@", "\(error)")
        }
        let bundled = fileNames.compactMap(bundleURL)
        guard bundled.count == fileNames.count, let config = try? decode(urls: bundled, source: "bundle") else {
            fatalError("[LabFlow] 包内配置缺失或损坏——构建问题，必须修复")
        }
        let problems = validate(config)
        if !problems.isEmpty { NSLog("[LabFlow] 包内配置也有坏引用：\n%@", problems.joined(separator: "\n")) }
        return config
    }

    /// 递归去掉说明用的 "comment" 字段，便于类型化解码
    private static func stripComments(_ value: Any) -> Any {
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in dict where !(k == "comment" && v is String) { out[k] = stripComments(v) }
            return out
        }
        if let array = value as? [Any] { return array.map(stripComments) }
        return value
    }

    private static func cleanData(_ url: URL) throws -> (Data, [String: Any]) {
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        guard let dict = stripComments(raw) as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
        return (try JSONSerialization.data(withJSONObject: dict), dict)
    }

    private static func decode(urls: [URL], source: String) throws -> LabFlowConfig {
        let (flowData, _) = try cleanData(urls[0])
        let (presetData, presetDict) = try cleanData(urls[1])
        let (chatData, chatDict) = try cleanData(urls[2])
        let decoder = JSONDecoder()
        return LabFlowConfig(flow: try decoder.decode(FlowConfig.self, from: flowData),
                             presets: try decoder.decode(LabPresets.self, from: presetData),
                             presetsRaw: presetDict,
                             chat: try decoder.decode(ChatIntentsConfig.self, from: chatData),
                             chatRaw: chatDict,
                             source: source)
    }

    func presetExists(_ path: String) -> Bool {
        var cur: Any = presetsRaw
        for key in path.split(separator: ".") {
            guard let dict = cur as? [String: Any], let next = dict[String(key)] else { return false }
            cur = next
        }
        return true
    }

    /// 引用校验（规格 §7.6）：返回所有坏引用的描述，空数组 = 通过
    static func validate(_ c: LabFlowConfig) -> [String] {
        var bad: [String] = []
        let stepIDs = Set(c.flow.steps.map(\.id))
        let guideIDs = Set(c.flow.guides.keys)
        for name in c.flow.predicates.keys where !knownPredicates.contains(name) { bad.append("predicates.\(name)：代码未实现") }
        for name in c.flow.checks.keys where !knownChecks.contains(name) { bad.append("checks.\(name)：代码未实现") }
        for s in c.flow.steps {
            for p in (s.requires ?? []) + (s.skipIf ?? []) where !knownPredicates.contains(String(p.drop(while: { $0 == "!" }))) {
                bad.append("\(s.id)：未知条件 \(p)")
            }
            let rules = [s.defaultRule] + (s.questions ?? []).map(\.defaultRule)
            for r in rules.compactMap({ $0 }) where !knownRules.contains(r) { bad.append("\(s.id)：未知默认规则 \(r)") }
            if let g = s.guide, !guideIDs.contains(g) { bad.append("\(s.id)：未知引导任务 \(g)") }
            if let src = s.itemsFrom, !knownItemSources.contains(src) { bad.append("\(s.id)：未知条目来源 \(src)") }
            for i in s.invalidates ?? [] where !stepIDs.contains(i) { bad.append("\(s.id)：invalidates 未知步骤 \(i)") }
            let options = (s.options ?? []) + (s.questions ?? []).flatMap(\.options)
            for o in options {
                if let p = o.preset, !c.presetExists(p) { bad.append("\(s.id).\(o.id)：preset \(p) 不存在") }
                if let g = o.guide, !guideIDs.contains(g) { bad.append("\(s.id).\(o.id)：未知引导任务 \(g)") }
                if let a = o.action, !knownActions.contains(a) { bad.append("\(s.id).\(o.id)：未知动作 \(a)") }
            }
        }
        for (id, g) in c.flow.guides {
            for ref in g.checks ?? [] where !knownChecks.contains(ref.check) || c.flow.checks[ref.check] == nil {
                bad.append("guides.\(id)：未知检查 \(ref.check)")
            }
            for target in (g.followUp ?? [:]).values where !guideIDs.contains(target) { bad.append("guides.\(id)：followUp 未知任务 \(target)") }
        }
        if let rig = c.presetsRaw["rig"] as? [String: Any], let fb = rig["fallbackGuide"] as? String, !guideIDs.contains(fb) {
            bad.append("presets.rig.fallbackGuide 未知任务 \(fb)")
        }
        if let person = c.presetsRaw["person"] as? [String: Any], let behaviors = person["behaviors"] as? [String: Any] {
            for (name, value) in behaviors {
                guard let b = value as? [String: Any] else { continue }
                let routes = (b["routes"] as? [[String: Any]]) ?? []
                for g in ([b["guide"]] + routes.map { $0["guide"] }).compactMap({ $0 as? String }) where !guideIDs.contains(g) {
                    bad.append("presets.person.\(name)：未知引导任务 \(g)")
                }
            }
        }
        for (name, domain) in c.presets.domains {
            for s in domain.skipSteps ?? [] where !stepIDs.contains(s) { bad.append("presets.domains.\(name)：未知步骤 \(s)") }
        }
        for (name, op) in c.chat.ops where !knownCommands.contains(op.command) { bad.append("chat.ops.\(name)：未知命令 \(op.command)") }
        for m in c.presets.materialGuess.rules where Material(rawValue: m.material) == nil { bad.append("materialGuess：未知材质 \(m.material)") }
        for m in Material.allCases where c.presets.materials[m.rawValue] == nil { bad.append("presets.materials 缺少 \(m.rawValue)") }
        for k in AtmosphereKind.allCases where c.presets.atmosphere.kinds[k.rawValue] == nil { bad.append("presets.atmosphere.kinds 缺少 \(k.rawValue)") }
        for f in Feel.allCases where c.presets.feel[f.rawValue] == nil { bad.append("presets.feel 缺少 \(f.rawValue)") }
        for w in WindChoice.allCases where c.presets.wind[w.rawValue] == nil { bad.append("presets.wind 缺少 \(w.rawValue)") }
        return bad
    }
}
