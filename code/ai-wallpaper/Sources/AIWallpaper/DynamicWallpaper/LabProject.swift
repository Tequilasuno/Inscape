import Foundation

// 动效实验室 v3 工程模型（规格 docs/工作流规格/动效实验室v3规格.md）
// 固定层级：背景（+ 像素效果）/ 氛围·人物后 / 人物（下一阶段）/ 氛围·人物前
// v5（2026-10-11）：推翻 v2–v4 的自由图层 + 效果栈 + 时间轴；旧工程文件不再读取
// v6（2026-11-18）：引导流程（规格 实验室引导流程/实验室引导流程规格.md §7.1）——只加字段、全部有默认值，v5 文件照常解码
// 坐标约定：所有区域坐标 = 图片归一化坐标，原点左上（与 SwiftUI 一致，不做翻转）

struct LabProject: Codable, Equatable {
    static let currentVersion = 6

    var version = Self.currentVersion
    var name = "未命名动态壁纸"
    var background: LabBackground = .solid(top: 0x1A1430, bottom: 0x3A2552)
    var materials: [MaterialEffect] = []
    var atmosphere: [AtmosphereEffect] = []
    var windDegrees: Double = 10          // 全局风向（0 = 向右，90 = 向下）；云、雾、花瓣、布料、树叶共用
    var parallax: Double = 0.4            // 鼠标视差强度 0–1
    var hiddenLayers: Set<LabLayerSlot> = []
    // —— v6 新增 ——
    var originalImagePath: String? = nil  // 分层前的原图（M2：background 可能换成补洞图）
    var framing: NormRect? = nil          // 取景矩形（图片归一化）；nil = 居中 aspect-fill
    var feel: Feel = .natural
    var wind: WindChoice = .leftToRight
    var parallaxChoice: ParallaxChoice = .subtle
    var person: PersonLayer? = nil        // M2：人物拆成独立图层（nil = 整张一起动）
    var flow = FlowState()
}

extension LabProject {
    /// 新字段缺失时取默认值（v5 工程无这些键）
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        version = try c.decode(Int.self, forKey: .version)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? name
        background = try c.decodeIfPresent(LabBackground.self, forKey: .background) ?? background
        materials = try c.decodeIfPresent([MaterialEffect].self, forKey: .materials) ?? []
        atmosphere = try c.decodeIfPresent([AtmosphereEffect].self, forKey: .atmosphere) ?? []
        windDegrees = try c.decodeIfPresent(Double.self, forKey: .windDegrees) ?? windDegrees
        parallax = try c.decodeIfPresent(Double.self, forKey: .parallax) ?? parallax
        hiddenLayers = try c.decodeIfPresent(Set<LabLayerSlot>.self, forKey: .hiddenLayers) ?? []
        originalImagePath = try c.decodeIfPresent(String.self, forKey: .originalImagePath)
        framing = try c.decodeIfPresent(NormRect.self, forKey: .framing)
        feel = try c.decodeIfPresent(Feel.self, forKey: .feel) ?? .natural
        wind = try c.decodeIfPresent(WindChoice.self, forKey: .wind) ?? .leftToRight
        parallaxChoice = try c.decodeIfPresent(ParallaxChoice.self, forKey: .parallaxChoice) ?? .subtle
        person = try c.decodeIfPresent(PersonLayer.self, forKey: .person)
        flow = try c.decodeIfPresent(FlowState.self, forKey: .flow) ?? FlowState()
    }
}

// MARK: - 人物图层（M2，规格 §4.4、§4.8、§9.2）

/// 人物从原图里拆出来的独立图层。坐标一律为原图归一化、原点左上
struct PersonLayer: Codable, Equatable {
    var cutoutPath: String                    // 透明人物 PNG（已裁到人物包围盒 + 边距）
    var rect: NormRect                        // 裁切图在原图中的位置
    var maskPNG: Data                         // 人物遮罩（RegionMask 网格，整张原图大小）——选区检查、减人物用
    var filledBackgroundPath: String          // 抠掉人物并补洞后的背景
    var maskConfidence: Double
    var rig: [NormPoint]? = nil               // 骨骼链：腰 → 胸口 → 下巴 → 头顶；nil = 整体轻摆降级
    var rigSource: RigSource = .none
    var behaviors: Set<PersonBehavior> = [.breathe]
    var blinkLayerPath: String? = nil         // 眨眼眼皮层（与 cutout 同一裁切范围）
    var spentYuan: Double = 0                 // 本工程已花费（预算闸门）
    var hairZones: [HairZone] = []            // M3：用户刷的发梢分区（最多 4）
    var accessories: [AccessoryPin] = []      // M3：用户点的饰品与挂点
    var eyeCenters: [NormPoint] = []          // 眼神灵动：用户点的两只眼睛中心（markEyes）
    var fineParts: [FinePart] = []            // AI 精细分层的部件（空 = 单层人物）

    init(cutoutPath: String, rect: NormRect, maskPNG: Data, filledBackgroundPath: String, maskConfidence: Double) {
        self.cutoutPath = cutoutPath
        self.rect = rect
        self.maskPNG = maskPNG
        self.filledBackgroundPath = filledBackgroundPath
        self.maskConfidence = maskConfidence
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cutoutPath = try c.decode(String.self, forKey: .cutoutPath)
        rect = try c.decode(NormRect.self, forKey: .rect)
        maskPNG = try c.decode(Data.self, forKey: .maskPNG)
        filledBackgroundPath = try c.decode(String.self, forKey: .filledBackgroundPath)
        maskConfidence = try c.decodeIfPresent(Double.self, forKey: .maskConfidence) ?? 0
        rig = try c.decodeIfPresent([NormPoint].self, forKey: .rig)
        rigSource = try c.decodeIfPresent(RigSource.self, forKey: .rigSource) ?? .none
        behaviors = try c.decodeIfPresent(Set<PersonBehavior>.self, forKey: .behaviors) ?? [.breathe]
        blinkLayerPath = try c.decodeIfPresent(String.self, forKey: .blinkLayerPath)
        spentYuan = try c.decodeIfPresent(Double.self, forKey: .spentYuan) ?? 0
        hairZones = try c.decodeIfPresent([HairZone].self, forKey: .hairZones) ?? []
        accessories = try c.decodeIfPresent([AccessoryPin].self, forKey: .accessories) ?? []
        eyeCenters = try c.decodeIfPresent([NormPoint].self, forKey: .eyeCenters) ?? []
        fineParts = try c.decodeIfPresent([FinePart].self, forKey: .fineParts) ?? []
    }
}

/// AI 精细分层的一个部件：与人物裁切图同尺寸的透明 PNG
struct FinePart: Codable, Equatable {
    enum Role: String, Codable { case backHair, body, face, crown, strand }
    var role: Role
    var path: String
    var top: Double                   // 部件在裁切图里的上下范围（0 顶 1 底），摆动「越往下越大」用
    var bottom: Double
    var sway: [Double]? = nil         // 幅度（原图像素，2560 宽折算）/ 相位差 / 曲率；nil = 不摆
}

/// 同类部件的「随机微差」（v3 §7.2 防机械感）：起播相位错开、速度逐个微调
struct PartTiming: Codable, Equatable {
    var phase: Double = 0          // 0–1，占一个周期的比例
    var speed: Double = 1          // 速度倍率（≈1 ± 微差）
}

/// 一缕会飘的头发：遮罩（原图网格）+ 发根（固定端）
struct HairZone: Codable, Equatable, Identifiable {
    var id = UUID()
    var maskPNG: Data
    var root: NormPoint
    var timing = PartTiming()
}

/// 一个饰品：饰品区域 + 挂点（摆动轴）
struct AccessoryPin: Codable, Equatable, Identifiable {
    var id = UUID()
    var tip: NormPoint
    var pivot: NormPoint
    var maskPNG: Data?
    var timing = PartTiming()
}

enum RigSource: String, Codable { case none, vision, userTaps }
enum PersonBehavior: String, Codable, CaseIterable { case breathe, shadow, blink, eyes, hair, accessory }

// MARK: - 引导流程状态（规格 §7.1、§7.4）

enum Feel: String, Codable, CaseIterable { case calm, natural, lively }
enum WindChoice: String, Codable, CaseIterable { case leftToRight, rightToLeft, still }
enum ParallaxChoice: String, Codable, CaseIterable { case off, subtle, strong }

/// 归一化点，原点左上
struct NormPoint: Codable, Equatable { var x: Double; var y: Double }

struct FlowState: Codable, Equatable {
    var currentStep = "source"
    var answers: [String: StepAnswer] = [:]   // key = 步骤 id；compound 用 "feel.tempo" / "feel.wind"
    var reached: [String] = []                // 已到达过的步骤（步骤条可点），界面导航用，不随撤销回退
    var completed = false
    var enteredWithImage = false              // 从本地库 / 生成页带图进入（source 步骤跳过）
}

extension FlowState {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        currentStep = try c.decodeIfPresent(String.self, forKey: .currentStep) ?? currentStep
        answers = try c.decodeIfPresent([String: StepAnswer].self, forKey: .answers) ?? [:]
        reached = try c.decodeIfPresent([String].self, forKey: .reached) ?? []
        completed = try c.decodeIfPresent(Bool.self, forKey: .completed) ?? false
        enteredWithImage = try c.decodeIfPresent(Bool.self, forKey: .enteredWithImage) ?? false
    }
}

struct StepAnswer: Codable, Equatable {
    var choice: [String]
    var source: AnswerSource                  // .ai = 默认值，.user = 用户点过
}

enum AnswerSource: String, Codable { case ai, user }

enum LabBackground: Codable, Equatable {
    case image(path: String)
    case solid(top: UInt32, bottom: UInt32)      // top == bottom 即纯色

    var imagePath: String? {
        if case .image(let path) = self { return path }
        return nil
    }
}

/// 固定图层槽位（不可增删，只能开关可见性）
enum LabLayerSlot: String, Codable, CaseIterable, Identifiable {
    case foreground, atmosphereFront, person, atmosphereBack, background
    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .foreground: return "前景"
        case .atmosphereFront: return "氛围 · 人物前"
        case .person: return "人物"
        case .atmosphereBack: return "氛围 · 人物后"
        case .background: return "背景"
        }
    }
}

// MARK: - 像素效果（让原图里已有的东西动）

enum Material: String, Codable, CaseIterable, Identifiable {
    case water, foliage, cloth, light
    case flow, sky                        // M5：流水（沿流向流动）、原图里的云
    var id: String { rawValue }
}

struct MaterialEffect: Codable, Equatable, Identifiable {
    var id = UUID()
    var material: Material
    var strength: Double = 0.55           // 0–1，映射到材质的「可见下限 ~ 安全上限」
    var secondary: Double = 0.6           // 材质特有的第二参数（水=波光多少；其余=速度）
    var regionPNG: Data?                  // 区域位图（灰度，白=生效；原点左上）
    var regionCoverage: Double = 0        // 区域占画面比例（质检用）
    // —— v6 ——
    var anchor: NormPoint? = nil          // 布料固定端（用户点的）；nil 时沿用包围盒顶边
    var userTuned = false                 // 用户单独调过 / 被安全降档 → feel 档位不覆盖
    var timing = PartTiming()             // M3：同材质多处区域相位错开，不同步
    var speedScale = 1.0                  // M4：速度倍率（对话「慢一点 / 快一点」；水面的 secondary 是波光不是速度，必须单独一个倍率）
    var flowStrokes: [[NormPoint]] = []   // M5：流水的流向笔画（原图归一化、左上原点）；空 = 跟全局风向
}

extension MaterialEffect {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(material: try c.decode(Material.self, forKey: .material))
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? id
        strength = try c.decodeIfPresent(Double.self, forKey: .strength) ?? strength
        secondary = try c.decodeIfPresent(Double.self, forKey: .secondary) ?? secondary
        regionPNG = try c.decodeIfPresent(Data.self, forKey: .regionPNG)
        regionCoverage = try c.decodeIfPresent(Double.self, forKey: .regionCoverage) ?? 0
        anchor = try c.decodeIfPresent(NormPoint.self, forKey: .anchor)
        userTuned = try c.decodeIfPresent(Bool.self, forKey: .userTuned) ?? false
        timing = try c.decodeIfPresent(PartTiming.self, forKey: .timing) ?? PartTiming()
        speedScale = try c.decodeIfPresent(Double.self, forKey: .speedScale) ?? 1
        flowStrokes = try c.decodeIfPresent([[NormPoint]].self, forKey: .flowStrokes) ?? []
    }
}

// MARK: - 氛围叠加（往图上加新东西）

enum AtmosphereKind: String, Codable, CaseIterable, Identifiable {
    case clouds, fog, petals, leaves, bamboo
    var id: String { rawValue }
}

struct AtmosphereEffect: Codable, Equatable, Identifiable {
    var id = UUID()
    var kind: AtmosphereKind
    var region = NormRect(x: 0, y: 0, width: 1, height: 1)   // 归一化，原点左上
    var inFront = false                   // false = 人物后，true = 人物前
    var density: Double = 0.6             // 0–1
    var speed: Double = 0.4               // 0–1
    var userTuned = false                 // v6：用户拖过区域 / 单独调过 → feel 档位不覆盖
}

extension AtmosphereEffect {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kind: try c.decode(AtmosphereKind.self, forKey: .kind))
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? id
        region = try c.decodeIfPresent(NormRect.self, forKey: .region) ?? region
        inFront = try c.decodeIfPresent(Bool.self, forKey: .inFront) ?? false
        density = try c.decodeIfPresent(Double.self, forKey: .density) ?? density
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? speed
        userTuned = try c.decodeIfPresent(Bool.self, forKey: .userTuned) ?? false
    }
}

struct NormRect: Codable, Equatable {
    var x: Double, y: Double, width: Double, height: Double
    var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    init(_ rect: CGRect) {
        self.init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }
}

// MARK: - 持久化（当前工程自动保存 + 桌面动效重启恢复）

enum LabStore {
    private static var directory: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIWallpaper/DynamicProjects", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    private static var currentProjectURL: URL { directory.appendingPathComponent("lab-current.json") }
    private static var desktopURL: URL { directory.appendingPathComponent("_currentDesktop.json") }

    static func decode(_ data: Data) -> LabProject? {
        guard var project = try? JSONDecoder().decode(LabProject.self, from: data),
              project.version >= 5 else { return nil }   // v2–v4 旧工程不兼容，直接忽略
        if project.version == 5 {
            // v5 工程没有流程记录：视为已做完，直接进配方页（规格 M1 验收）
            project.flow = FlowState(currentStep: "finish", answers: [:],
                                     reached: ["feel", "atmosphere", "depth", "finish"], completed: true,
                                     enteredWithImage: project.background.imagePath != nil)
            project.version = LabProject.currentVersion
        }
        return project
    }

    static func saveCurrent(_ project: LabProject) {
        if let data = try? JSONEncoder().encode(project) { try? data.write(to: currentProjectURL) }
    }
    static func loadCurrent() -> LabProject? {
        (try? Data(contentsOf: currentProjectURL)).flatMap(decode)
    }

    static func saveDesktop(_ project: LabProject) {
        if let data = try? JSONEncoder().encode(project) { try? data.write(to: desktopURL) }
    }
    static func loadDesktop() -> LabProject? {
        guard let data = try? Data(contentsOf: desktopURL) else { return nil }
        guard let project = decode(data) else {
            try? FileManager.default.removeItem(at: desktopURL)   // 旧格式（v2–v4）桌面记录：清掉，不再恢复
            return nil
        }
        return project
    }
    static func clearDesktop() {
        try? FileManager.default.removeItem(at: desktopURL)
    }

    /// 一次性清理 v2–v4 旧工程文件（用户拍板：旧实验室工程直接删除）
    static func purgeLegacyProjects() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for url in files where url.pathExtension == "json"
            && url.lastPathComponent != "lab-current.json" && url.lastPathComponent != "_currentDesktop.json" {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
