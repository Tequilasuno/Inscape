import AppKit
import SpriteKit
import SwiftUI

// 动效实验室控制器 · 引导流程版（规格 docs/工作流规格/实验室引导流程/实验室引导流程规格.md）
// 唯一状态持有者：工程（含流程状态）、分析结果、引导任务、撤销栈、预览场景。
// 业务规则分散在 FlowEngine / FlowDefaults / LabCommand / GuideChecks / MaterialGuesser，这里只做编排。

@MainActor
final class LabController: ObservableObject {

    enum RegionTool: String, CaseIterable { case wand, box, brush, erase }

    /// 教练气泡（规格 §5）
    struct CoachLine: Equatable {
        enum Tone { case info, warn, done }
        let text: String
        let tone: Tone
        var minor = false            // 同一提示重复两次后降为卡片小字，不再弹气泡
    }

    /// 进行中的引导任务
    struct GuideSession: Equatable {
        enum Phase { case select, anchor, flow }
        let id: String               // guides 里的任务名
        var phase: Phase = .select
        var editingEffectID: UUID?   // 修改已有区域时
        var material: Material?      // 用户选定
        var guessed: Material?       // 本地猜测
        var anchor: NormPoint?
        var taps: [NormPoint] = []   // tapSequence 任务（markRig）已点的点
        var strokes: [[NormPoint]] = []          // drawFlow：已画的流向笔画
        var currentStroke: [NormPoint] = []      // drawFlow：正在拖的这一笔
    }

    let config = LabFlowConfig.load()
    var presets: LabPresets { config.presets }

    @Published private(set) var project = LabProject()
    @Published private(set) var analysis: LabAnalysis?
    @Published private(set) var isAnalyzing = false
    @Published private(set) var scene: LabScene?
    @Published private(set) var sceneToken = UUID()
    @Published var previewPaused = false { didSet { scene?.isPaused = previewPaused } }

    // 引导任务
    @Published private(set) var guide: GuideSession?
    @Published private(set) var regionOverlay: CGImage?
    @Published var regionTool: RegionTool = .wand
    @Published private(set) var coach: CoachLine? {
        // 教练说过的话也记进对话抽屉（规格 §3.1），重复的不记
        didSet {
            guard let line = coach, !line.minor, chatMessages.last(where: { $0.role == .coach })?.text != line.text else { return }
            chatMessages.append(LabChatMessage(role: .coach, text: line.text))
        }
    }
    @Published private(set) var draftFrame: NormRect?
    private var region: RegionMask?
    private var draftEffect: MaterialEffect?
    private var checkHits: [String: Int] = [:]
    private var tinyWandCount = 0

    // 其他界面状态
    @Published var selectedAtmosphereID: UUID?
    @Published var showLibraryPicker = false
    @Published private(set) var resetSteps: Set<String> = []      // 「前面改了，这一步重新帮你选了」
    @Published private(set) var toast: String?
    @Published private(set) var canUndo = false

    // 即梦式界面（2026-11-19 拍板）：开始页（参考图 + 一句话 + 模板）→ AI 一键走完默认路径 → 工作台（画布 + 右侧栏 + 底部输入框 + 版本）
    // 步骤状态机照旧保留在后台：工作台里的每个操作仍落到原步骤 / 引导任务上
    struct StartOptions: Equatable {
        var feel: Feel?
        var wind: WindChoice?
        var parallax: ParallaxChoice?
        var templateID: String?
        var prompt = ""
    }
    struct LabVersion: Identifiable {
        let id = UUID()
        let name: String
        let project: LabProject
        let date = Date()
    }
    /// 自测里的旧用例按步骤逐步走，关掉一键默认
    static var autoDefaults = true
    @Published var onStartPage = false
    @Published var startImage: Wallpaper?                  // 开始页参考图槽
    @Published var startSolid: (top: UInt32, bottom: UInt32)?
    @Published var startOptions = StartOptions()
    @Published private(set) var isAutoRunning = false
    @Published private(set) var versions: [LabVersion] = []
    @Published private(set) var activeVersionID: UUID?
    @Published private(set) var appliedTemplateID: String?
    @Published var editingAtmosphere = false               // 右侧栏点「调位置」→ 画布上出现氛围框
    private var pendingStart: StartOptions?
    private static let versionLimit = 12

    private var undoStack: [LabProject] = []
    private var liveEditSnapshot: LabProject?
    private var sourceImage: CGImage?
    private var metadataHint: WallpaperMetadata?
    private var saveTask: Task<Void, Never>?
    private let previewSize = CGSize(width: 1920, height: 1080)
    private static let undoLimit = 50

    init() {
        LabStore.purgeLegacyProjects()
        Self.injectSceneConfig(config)
        if let saved = LabStore.loadCurrent() { load(saved, metadata: nil, resume: true) }
    }

    /// 把场景要用的配置（层深度、人物节奏、幅度倍率）注入 LabScene 静态参数；桌面渲染共用
    private static func injectSceneConfig(_ config: LabFlowConfig) {
        let depths = config.presets.parallax.slotDepth
        if let maxDepth = depths.values.max(), maxDepth > 0 {
            for slot in LabLayerSlot.allCases { if let d = depths[slot.rawValue] { LabScene.slotDepths[slot] = CGFloat(d / maxDepth) } }
        }
        for f in Feel.allCases { if let a = config.presets.feel[f.rawValue]?.personAmplitude { LabScene.personAmplitude[f] = a } }
        guard let person = config.presetsRaw["person"] as? [String: Any],
              let behaviors = person["behaviors"] as? [String: Any] else { return }
        func rhythm(_ name: String) -> [String: Any]? { (behaviors[name] as? [String: Any])?["rhythm"] as? [String: Any] }
        var r = LabScene.personRhythm
        if let b = rhythm("breathe") {
            r.breathePeriod = b["periodSec"] as? Double ?? r.breathePeriod
            r.maxDegreesPerBone = b["maxDegreesPerBone"] as? Double ?? r.maxDegreesPerBone
        }
        if let b = rhythm("blink") {
            r.blinkInterval = b["intervalSec"] as? Double ?? r.blinkInterval
            r.blinkJitter = b["jitterSec"] as? Double ?? r.blinkJitter
            r.blinkClose = b["closeSec"] as? Double ?? r.blinkClose
        }
        if let params = (behaviors["shadow"] as? [String: Any])?["params"] as? [String: Any] {
            r.shadowGray = params["gray"] as? Double ?? r.shadowGray
            r.shadowAlpha = params["alpha"] as? Double ?? r.shadowAlpha
            r.shadowScale = params["scale"] as? Double ?? r.shadowScale
            if let o = params["offset"] as? [Double], o.count == 2 { r.shadowOffset = CGVector(dx: o[0], dy: o[1]) }
        }
        LabScene.personRhythm = r
        var pp = PersonPartsShader.params
        if let h = rhythm("hair") {
            pp.hairMaxPx = h["maxPx"] as? Double ?? pp.hairMaxPx
            if let s = h["speed"] as? [Double], s.count == 2 { pp.hairSpeed = (s[0] + s[1]) / 2 }
        }
        if let a = rhythm("accessory") {
            pp.accessoryPeriod = a["periodSec"] as? Double ?? pp.accessoryPeriod
            if let tips = a["tipDegrees"] as? [Double], let last = tips.last { pp.accessoryTipDegrees = last }
            pp.accessoryMaxPx = a["maxPx"] as? Double ?? pp.accessoryMaxPx
        }
        if let e = rhythm("eyes") {
            pp.eyePeriod = e["periodSec"] as? Double ?? pp.eyePeriod
            pp.eyeMaxPx = e["maxPx"] as? Double ?? pp.eyeMaxPx
            pp.eyeNoise = e["noise"] as? Double ?? pp.eyeNoise
        }
        PersonPartsShader.params = pp
    }

    // MARK: - 进入实验室

    /// 「做成动态」入口：以一张壁纸为背景开新工程
    func start(imagePath: String, title: String, metadata: WallpaperMetadata?, options: StartOptions? = nil) {
        var p = LabProject()
        p.name = title
        p.background = .image(path: imagePath)
        p.originalImagePath = imagePath
        p.flow.enteredWithImage = true
        p.flow.currentStep = "analyze"
        pendingStart = options
        versions = []
        activeVersionID = nil
        appliedTemplateID = nil
        load(p, metadata: metadata, resume: false)
    }

    /// 开始页点「开始」：参考图 → 走「做成动态」同一路径；纯色 → 直接套默认
    func startFromStartPage() {
        let options = startOptions
        if let w = startImage {
            start(imagePath: w.imagePath, title: w.title, metadata: w.metadata, options: options)
        } else if let solid = startSolid {
            versions = []
            activeVersionID = nil
            appliedTemplateID = nil
            load(LabProject(), metadata: nil, resume: false)
            chooseSolidBackground(top: solid.top, bottom: solid.bottom)
            pendingStart = options
            onStartPage = false
            let generation = loadGeneration
            Task { await self.autoRun(generation) }
        }
    }

    /// 工作台「换一张图」：回开始页（当前工程保留，可「继续上次」）
    func backToStartPage() {
        cancelGuide()
        startImage = nil
        startSolid = nil
        startOptions = StartOptions()
        onStartPage = true
    }

    /// 开始页「继续上次」
    var canResume: Bool { project.background.imagePath != nil || project.flow.answers["source"] != nil }
    func resume() { if canResume { onStartPage = false } }

    /// 菜单栏 / 生成页直达：没有当前工程时从「想用什么画面？」开始
    func startEmptyIfNeeded() {
        if scene == nil { load(LabProject(), metadata: nil, resume: false) }
    }

    /// 从 source 步骤选了纯色背景
    func chooseSolidBackground(top: UInt32 = 0x1A1430, bottom: UInt32 = 0x3A2552) {
        dispatch([.setSolidBackground(top: top, bottom: bottom)], answer: ("source", ["solid"], .user))
        analysis = .solid
        sourceImage = nil
        rebuildScene()
    }

    /// 每次 load 递增；异步分析回来时比对，过期结果直接丢弃（自测发现的竞态：启动时恢复旧工程的分析晚于新开工程返回）
    private var loadGeneration = 0

    private func load(_ p: LabProject, metadata: WallpaperMetadata?, resume: Bool) {
        loadGeneration += 1
        cancelGuide()
        undoStack = []
        canUndo = false
        resetSteps = []
        project = p
        metadataHint = metadata
        onStartPage = p.background.imagePath == nil && p.flow.answers["source"] == nil
        if let path = p.originalImagePath ?? p.background.imagePath, p.background.imagePath != nil,
           let image = NSImage(contentsOfFile: path) {
            sourceImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            analysis = nil
            runAnalysis(thenEnter: resume ? p.flow.currentStep : nil)
        } else {
            sourceImage = nil
            analysis = p.flow.answers["source"] != nil ? .solid : nil
            rebuildScene()
            goTo(resume ? p.flow.currentStep : "source")
        }
    }

    // MARK: - analyze 系统步骤

    private func runAnalysis(thenEnter resumeStep: String?) {
        guard let path = project.originalImagePath ?? project.background.imagePath else { return }
        isAnalyzing = true
        if resumeStep == nil { project.flow.currentStep = "analyze" }
        rebuildScene()
        let presets = self.presets
        let hint = metadataHint
        let generation = loadGeneration
        Task {
            let result = await LabAnalyzer.analyze(imagePath: path, metadata: hint, presets: presets)
            guard generation == self.loadGeneration else { return }   // 期间换了工程
            self.analysis = result
            self.isAnalyzing = false
            if let resumeStep {
                self.goTo(resumeStep)
            } else if Self.autoDefaults {
                Task { await self.autoRun(generation) }
            } else {
                // 分析完落到第一个需要用户的步骤（比例不对 → 取景；否则 → 哪里会动）
                let first = FlowEngine.visibleSteps(self.context).first { $0.id != "source" && $0.kind != "system" }
                self.goTo(first?.id ?? "feel")
            }
        }
    }

    // MARK: - 流程导航

    var context: FlowContext { FlowContext(project: project, analysis: analysis, config: config) }

    var currentStep: FlowStep? { FlowEngine.step(project.flow.currentStep, context) }

    /// 步骤条：可见且不是系统步骤
    var stepBar: [FlowStep] { FlowEngine.visibleSteps(context).filter { $0.kind != "system" } }

    func isReached(_ id: String) -> Bool { project.flow.reached.contains(id) || id == project.flow.currentStep }

    var canGoBack: Bool { FlowEngine.previous(before: project.flow.currentStep, context) != nil }

    func next() {
        leaveCurrentStep()
        if let n = FlowEngine.next(after: project.flow.currentStep, context) { goTo(n.id) }
    }

    func back() {
        leaveCurrentStep()
        if let p = FlowEngine.previous(before: project.flow.currentStep, context) { goTo(p.id) }
    }

    func goTo(_ id: String) {
        if id != project.flow.currentStep { leaveCurrentStep() }
        let target = isAnalyzing ? "analyze" : FlowEngine.normalized(id, context)
        project.flow.currentStep = target
        if !project.flow.reached.contains(target) { project.flow.reached.append(target) }
        enterStep(target)
        scheduleSave()
    }

    /// 套某一步的默认答案（AI 先答，source = .ai）；已有答案不动
    private func applyDefaults(_ id: String) {
        let answers = project.flow.answers
        switch id {
        case "framing":
            if answers["framing"] == nil {
                dispatch([.setFraming(FlowDefaults.framing(analysis: analysis, presets: presets))], answer: ("framing", ["auto"], .ai))
            }
        case "feel":
            if answers["feel.tempo"] == nil {
                let f = FlowDefaults.feel(analysis: analysis, presets: presets)
                dispatch([.setFeel(f)], answer: ("feel.tempo", [f.rawValue], .ai))
            }
            if answers["feel.wind"] == nil {
                let w = FlowDefaults.wind(presets: presets)
                dispatch([.setWind(w)], answer: ("feel.wind", [w.rawValue], .ai))
            }
        case "atmosphere":
            if answers["atmosphere"] == nil {
                let picks = FlowDefaults.atmosphereDefault(atmosphereRecommendations, presets: presets)
                dispatch(picks.map { .addAtmosphere($0) }, answer: ("atmosphere", picks.map(\.rawValue), .ai))
            }
        case "depth":
            if answers["depth"] == nil {
                let c = FlowDefaults.parallax(analysis: analysis, presets: presets)
                dispatch([.setParallax(c)], answer: ("depth", [c.rawValue], .ai))
            }
        case "person":
            if answers["person"] == nil, let person = project.person {
                project.flow.answers["person"] = StepAnswer(choice: person.behaviors.map(\.rawValue).sorted(), source: .ai)
            }
        default:
            break
        }
    }

    /// 进入步骤：先套默认答案，再开始该步骤的引导任务
    private func enterStep(_ id: String) {
        coach = nil
        applyDefaults(id)
        switch id {
        case "framing":
            draftFrame = project.framing ?? FlowDefaults.framing(analysis: analysis, presets: presets)
            say(guide: "dragFrame", key: "start", tone: .info)
        case "regions":
            if project.materials.isEmpty { beginMaterialGuide() }
            else { say(guide: "markMaterial", key: "done", tone: .done) }
            previewPaused = false
        case "feel":
            previewPaused = false
        case "atmosphere":
            selectedAtmosphereID = project.atmosphere.first?.id
            previewPaused = false
        case "depth":
            previewPaused = false
            scene?.playParallaxDemo()
        case "layers":
            enterLayers()
        case "person":
            previewPaused = false
        case "finish":
            project.flow.completed = true
        default:
            break
        }
    }

    // MARK: - 一键默认路径（即梦式：先出一版能动的，再接着改）

    /// 分析完：取景 → 拆人物（等它拆完）→ 感觉 / 氛围 / 人物动作 / 景深 全部套默认 → 落到工作台；
    /// 再套开始页的模板与胶囊选项、把那句话交给对话；AI 初版存为第一个版本。默认路径不让用户干活、不花钱
    private func autoRun(_ generation: Int) async {
        isAutoRunning = true
        defer { if generation == loadGeneration { isAutoRunning = false } }
        func visible() -> Set<String> { Set(FlowEngine.visibleSteps(context).map(\.id)) }
        if visible().contains("framing") { applyDefaults("framing") }
        if visible().contains("layers") {
            enterLayers()
            while isSplitting || (project.flow.answers["layers"] == nil && pendingPerson == nil && splitError == nil) {
                try? await Task.sleep(for: .milliseconds(100))
                guard generation == loadGeneration else { return }
            }
        }
        for id in ["feel", "atmosphere", "person", "depth"] where visible().contains(id) { applyDefaults(id) }
        goTo("finish")
        let options = pendingStart
        pendingStart = nil
        if let options { applyStartOptions(options) }
        undoStack = []                                  // AI 初版是起点，撤销不再退回默认值
        canUndo = false
        saveVersion(named: "初版 · " + (appliedTemplate?.label ?? "AI 推荐"))
        isAutoRunning = false
        if let options, !options.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { sendChat(options.prompt) }
        if let t = appliedTemplate { startTemplateGuide(t) }
    }

    private func applyStartOptions(_ o: StartOptions) {
        var commands: [LabCommand] = []
        var answers: [(key: String, choice: [String], source: AnswerSource)] = []
        if let t = o.templateID.flatMap(template(id:)) {
            let tc = templateCommands(t)
            commands += tc.commands
            answers += tc.answers
            appliedTemplateID = t.id
        }
        if let f = o.feel { commands.append(.setFeel(f)); answers.append(("feel.tempo", [f.rawValue], .user)) }
        if let w = o.wind { commands.append(.setWind(w)); answers.append(("feel.wind", [w.rawValue], .user)) }
        if let c = o.parallax { commands.append(.setParallax(c)); answers.append(("depth", [c.rawValue], .user)) }
        if !commands.isEmpty { dispatch(commands, answers: answers) }
    }

    // MARK: - 风格模板（lab-presets.json templates：感觉 / 风 / 景深 / 氛围的组合 + 可选的动手任务）

    struct LabTemplate: Identifiable, Equatable {
        let id: String, label: String, detail: String, category: String, icon: String
        let tint: [UInt32]
        let feel: Feel?, wind: WindChoice?, parallax: ParallaxChoice?
        let atmosphere: [AtmosphereKind]?
        let guide: String?
        let needsPerson: Bool
    }

    var templateCategories: [String] {
        ((presetsRaw("templates") as? [String: Any])?["categories"] as? [String]) ?? []
    }

    var templates: [LabTemplate] {
        let items = (presetsRaw("templates") as? [String: Any])?["items"] as? [[String: Any]] ?? []
        return items.compactMap { d in
            guard let id = d["id"] as? String, let label = d["label"] as? String else { return nil }
            let tint = (d["tint"] as? [String] ?? []).compactMap { UInt32($0.replacingOccurrences(of: "#", with: ""), radix: 16) }
            return LabTemplate(id: id, label: label, detail: d["detail"] as? String ?? "", category: d["category"] as? String ?? "",
                               icon: d["icon"] as? String ?? "sparkles", tint: tint.count == 2 ? tint : [0x1A1430, 0x3A2552],
                               feel: (d["feel"] as? String).flatMap(Feel.init), wind: (d["wind"] as? String).flatMap(WindChoice.init),
                               parallax: (d["parallax"] as? String).flatMap(ParallaxChoice.init),
                               atmosphere: (d["atmosphere"] as? [String])?.compactMap(AtmosphereKind.init),
                               guide: d["guide"] as? String, needsPerson: d["needsPerson"] as? Bool ?? false)
        }
    }

    private func presetsRaw(_ key: String) -> Any? { config.presetsRaw[key] }

    func template(id: String) -> LabTemplate? { templates.first { $0.id == id } }
    var appliedTemplate: LabTemplate? { appliedTemplateID.flatMap(template(id:)) }

    private func templateCommands(_ t: LabTemplate) -> (commands: [LabCommand], answers: [(key: String, choice: [String], source: AnswerSource)]) {
        var commands: [LabCommand] = []
        var answers: [(key: String, choice: [String], source: AnswerSource)] = []
        if let f = t.feel { commands.append(.setFeel(f)); answers.append(("feel.tempo", [f.rawValue], .user)) }
        if let w = t.wind { commands.append(.setWind(w)); answers.append(("feel.wind", [w.rawValue], .user)) }
        if let c = t.parallax { commands.append(.setParallax(c)); answers.append(("depth", [c.rawValue], .user)) }
        if let kinds = t.atmosphere {
            let current = Set(project.atmosphere.map(\.kind))
            commands += current.subtracting(kinds).map { .removeAtmosphere($0) }
            commands += kinds.filter { !current.contains($0) }.map { .addAtmosphere($0) }
            answers.append(("atmosphere", kinds.map(\.rawValue), .user))
        }
        return (commands, answers)
    }

    /// 工作台里点模板：一次撤销步；带动手任务的接着开始任务
    func applyTemplate(_ t: LabTemplate) {
        cancelGuide()
        let tc = templateCommands(t)
        if !tc.commands.isEmpty { dispatch(tc.commands, answers: tc.answers) }
        appliedTemplateID = t.id
        startTemplateGuide(t)
    }

    private func startTemplateGuide(_ t: LabTemplate) {
        guard let g = t.guide else { return }
        if t.needsPerson && project.person == nil {
            showToast("这张图没分出人物，「\(t.label)」只套用了感觉和氛围")
            return
        }
        startGuide(g)
    }

    // MARK: - 版本（会话内快照；点一下回到那一版，可撤销）

    func saveVersion(named name: String? = nil) {
        let v = LabVersion(name: name ?? "版本 \(versions.count + 1)", project: project)
        versions.append(v)
        if versions.count > Self.versionLimit { versions.remove(at: 1) }      // 保留初版
        activeVersionID = v.id
    }

    func restoreVersion(_ v: LabVersion) {
        guard v.id != activeVersionID else { return }
        cancelGuide()
        pushUndo(project)
        let old = project
        var restored = v.project                       // 同撤销：当前所在步骤不回退（导航不是修改）
        restored.flow.currentStep = project.flow.currentStep
        restored.flow.reached = project.flow.reached
        project = restored
        refreshScene(from: old)
        scheduleSave()
        activeVersionID = v.id
    }

    /// 离开步骤：进行中的引导任务能保存就保存（区域 + 材质都有），否则丢弃
    private func leaveCurrentStep() {
        if project.flow.currentStep == "regions", let g = guide, g.id == "markMaterial",
           let r = region, !r.isEmpty, (g.material ?? g.guessed) != nil {
            commitMaterialGuide()
        }
        cancelGuide()
        draftFrame = nil
        resetSteps.remove(project.flow.currentStep)
    }

    // MARK: - 命令与撤销（规格 §7.5）

    /// 一次用户可见的修改：可含多条命令，合并为一个撤销步
    func dispatch(_ commands: [LabCommand], answer: (key: String, choice: [String], source: AnswerSource)? = nil) {
        dispatch(commands, answers: answer.map { [$0] } ?? [])
    }

    /// 多条命令 + 多个答案合并成一个撤销步（对话里一句话说了好几件事，规格 §8）
    func dispatch(_ commands: [LabCommand], answers: [(key: String, choice: [String], source: AnswerSource)]) {
        if !isAutoRunning { activeVersionID = nil }
        let before = project
        if answers.isEmpty || answers.contains(where: { $0.source != .ai }) { pushUndo(before) }
        var p = project
        let cap = FlowDefaults.strengthCap(analysis: analysis, presets: presets)
        for c in commands { p = LabCommandApplier.apply(c, to: p, presets: presets, strengthCap: cap) }
        for answer in answers {
            p.flow.answers[answer.key] = StepAnswer(choice: answer.choice, source: answer.source)
            if answer.source == .user {
                let stepID = String(answer.key.split(separator: ".").first ?? "")
                var flow = p.flow
                let reset = FlowEngine.invalidate(after: stepID, flow: &flow,
                                                  ctx: FlowContext(project: p, analysis: analysis, config: config)) { _, _ in true }
                p.flow = flow
                resetSteps.formUnion(reset)
            }
        }
        project = p
        refreshScene(from: before)
        scheduleSave()
    }

    private func pushUndo(_ snapshot: LabProject) {
        undoStack.append(snapshot)
        if undoStack.count > Self.undoLimit { undoStack.removeFirst() }
        canUndo = true
    }

    /// 撤销：恢复工程内容与答案；当前所在步骤和已到达记录不回退（导航不是修改）
    func undo() {
        guard let snapshot = undoStack.popLast() else { return }
        cancelGuide()
        let before = project
        var restored = snapshot
        restored.flow.currentStep = project.flow.currentStep
        restored.flow.reached = project.flow.reached
        project = restored
        canUndo = !undoStack.isEmpty
        refreshScene(from: before)
        scheduleSave()
        // 旧向导模式：停在「哪里会动」且没有区域时自动重新开始点选；工作台里不自动开任务
        if !Self.autoDefaults, project.flow.currentStep == "regions", project.materials.isEmpty { beginMaterialGuide() }
    }

    // MARK: - 场景刷新（能走 uniform 就不重建，规格目标 ≤300ms）

    private func previewProject() -> LabProject {
        var p = project
        if let draft = draftEffect {
            if let i = p.materials.firstIndex(where: { $0.id == draft.id }) { p.materials[i] = draft } else { p.materials.append(draft) }
        }
        return p
    }

    private func refreshScene(from old: LabProject) {
        let new = project
        let structural = old.background != new.background || old.framing != new.framing || old.parallax != new.parallax
            || old.person != new.person || (new.person != nil && old.feel != new.feel)
            || old.materials.map { [$0.id.uuidString, $0.material.rawValue, "\($0.regionPNG?.count ?? 0)", "\($0.anchor.map { "\($0.x),\($0.y)" } ?? "")"] }
            != new.materials.map { [$0.id.uuidString, $0.material.rawValue, "\($0.regionPNG?.count ?? 0)", "\($0.anchor.map { "\($0.x),\($0.y)" } ?? "")"] }
        guard let scene, !structural else { rebuildScene(); return }
        for effect in new.materials { scene.updateMaterial(effect, windDegrees: new.windDegrees) }
        if old.atmosphere != new.atmosphere || old.windDegrees != new.windDegrees {
            scene.rebuildAtmosphere(new.atmosphere, windDegrees: new.windDegrees)
        }
        scene.setHidden(new.hiddenLayers)
    }

    private func rebuildScene() {
        let built = LabScene.build(project: previewProject(), size: previewSize)
        built.isPaused = previewPaused
        scene = built
        sceneToken = UUID()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let snapshot = project
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            LabStore.saveCurrent(snapshot)
        }
    }

    // MARK: - 教练

    private func guideDef(_ id: String) -> GuideDef? { config.flow.guides[id] }

    private func fill(_ text: String, _ vars: [String: String]) -> String {
        vars.reduce(text) { $0.replacingOccurrences(of: "{\($1.key)}", with: $1.value) }
    }

    private func say(guide id: String, key: String, tone: CoachLine.Tone, vars: [String: String] = [:]) {
        guard let text = guideDef(id)?.say[key] else { return }
        coach = CoachLine(text: fill(text, vars), tone: tone)
    }

    /// 跑任务的检查列表；命中第一条就提示（重复两次后降为小字），返回是否命中
    @discardableResult
    private func runChecks(guide id: String, input: GuideCheckInput, vars: [String: String]) -> Bool {
        for ref in guideDef(id)?.checks ?? [] where GuideChecks.run(ref.check, input, presets: presets) {
            if ref.fix == "subtractPerson", let region = input.region, let personMask = personMask {
                region.subtract(personMask)                       // 自动修正：去掉人物部分
                regionOverlay = region.overlayImage()
            }
            checkHits[ref.check, default: 0] += 1
            coach = CoachLine(text: fill(ref.say, vars), tone: .warn, minor: checkHits[ref.check, default: 0] > 2)
            return true
        }
        return false
    }

    // MARK: - 引导任务：取景（dragFrame）

    var imagePixelSize: CGSize {
        sourceImage.map { CGSize(width: $0.width, height: $0.height) } ?? .zero
    }

    func updateDraftFrame(_ rect: NormRect) { draftFrame = rect }

    func commitDraftFrame() {
        guard let rect = draftFrame else { return }
        let input = GuideCheckInput(frame: rect, imagePixelSize: imagePixelSize)
        if !runChecks(guide: "dragFrame", input: input, vars: [:]) {
            say(guide: "dragFrame", key: "done", tone: .done)
        }
        dispatch([.setFraming(rect)], answer: ("framing", ["custom"], .user))
    }

    // MARK: - 引导任务：哪里会动（markMaterial → markClothAnchor）

    func beginMaterialGuide(editing id: UUID? = nil) {
        guard let cg = sourceImage else { return }
        let aspect = CGFloat(cg.width) / CGFloat(cg.height)
        let existing = id.flatMap { eid in project.materials.first { $0.id == eid } }
        region = existing?.regionPNG.flatMap { RegionMask(png: $0, aspect: aspect) } ?? RegionMask(aspect: aspect)
        guide = GuideSession(id: "markMaterial", editingEffectID: id, material: existing?.material)
        regionTool = .wand
        regionOverlay = region?.overlayImage()
        draftEffect = nil
        checkHits = [:]
        tinyWandCount = 0
        say(guide: "markMaterial", key: "start", tone: .info)
    }

    func cancelGuide() {
        let hadDraft = draftEffect != nil
        guide = nil
        region = nil
        regionOverlay = nil
        draftEffect = nil
        if hadDraft { rebuildScene() }
    }

    /// 画布输入（坐标 = 图片归一化，原点左上）；ended = 一次操作结束（松手），此时跑检查与猜测
    func regionInput(_ point: CGPoint, ended: Bool) {
        guard var g = guide, let region, let cg = sourceImage else { return }
        if g.phase == .flow {
            flowInput(NormPoint(x: point.x, y: point.y), ended: ended)
            return
        }
        if g.id == "brushHair", g.phase == .anchor {
            guard ended else { return }
            hairRootTap(NormPoint(x: point.x, y: point.y))
            return
        }
        if g.id == "markAccessory" {
            guard ended else { return }
            accessoryTap(NormPoint(x: point.x, y: point.y))
            return
        }
        if g.id == "markEyes" {
            guard ended else { return }
            eyeTap(NormPoint(x: point.x, y: point.y))
            return
        }
        if g.phase == .anchor {
            guard ended else { return }
            let pin = NormPoint(x: point.x, y: point.y)
            if runChecks(guide: "markClothAnchor", input: GuideCheckInput(region: region, point: pin), vars: [:]) { return }
            g.anchor = pin
            guide = g
            say(guide: "markClothAnchor", key: "done", tone: .done)
            commitMaterialGuide()
            return
        }
        if g.id == "markRig" {
            guard ended else { return }
            rigTap(NormPoint(x: point.x, y: point.y))
            return
        }
        let tools = presets.regionTools
        switch regionTool {
        case .wand: if ended { region.wand(at: point, source: cg, tolerance: tools.wandTolerance) }
        case .brush: region.brush(at: point, radius: tools.brushRadius)
        case .erase: region.brush(at: point, radius: tools.brushRadius, add: false)
        case .box: return
        }
        regionOverlay = region.overlayImage()
        if ended, g.id == "markMaterial" { selectionChanged() }
        if ended, g.id == "brushHair" {
            // 刷到人物外：提示（不自动裁，让用户看见哪里多了）
            _ = runChecks(guide: "brushHair", input: GuideCheckInput(region: region, personMask: personMask), vars: [:])
        }
    }

    func regionBox(_ rect: CGRect) {
        guard let region else { return }
        region.fill(rect: rect, add: true)
        regionOverlay = region.overlayImage()
        selectionChanged()
    }

    var regionCoverage: Double { region?.coverage ?? 0 }

    /// 自测用：当前选区的颜色统计
    var debugRegionStats: MaterialGuesser.Stats? {
        guard let region, let cg = sourceImage else { return nil }
        return MaterialGuesser.stats(region: region, source: cg)
    }

    /// 选区变了：猜材质 → 检查 → 预览立刻按材质动起来（规格 §4.5）
    private func selectionChanged() {
        guard var g = guide, let region, let cg = sourceImage else { return }
        guard !region.isEmpty else { draftEffect = nil; rebuildScene(); return }
        if let stats = MaterialGuesser.stats(region: region, source: cg) {
            g.guessed = MaterialGuesser.guess(stats, presets: presets)
        }
        guide = g
        let material = g.material ?? g.guessed
        let percent = "\(Int((region.coverage * 100).rounded()))"
        let input = GuideCheckInput(region: region, material: material, personMask: personMask)
        if !runChecks(guide: "markMaterial", input: input, vars: ["percent": percent]) {
            say(guide: "markMaterial", key: "afterSelect", tone: .info, vars: ["percent": percent])
        }
        // 魔棒在低对比画面（水彩、厚涂）上常常只选中一小块：连续 N 次太少就换画笔（用户刷比 AI 猜更准，规格 §1.1）
        let minCoverage = material.flatMap { presets.materials[$0.rawValue]?.coverageMin } ?? 0.01
        if regionTool == .wand, region.coverage < minCoverage,
           let limit = guideDef("markMaterial")?.autoSwitchToBrushAfterTinyWand {
            tinyWandCount += 1
            if tinyWandCount >= limit {
                regionTool = .brush
                say(guide: "markMaterial", key: "switchToBrush", tone: .info)
            }
        }
        updateDraft()
    }

    func pickMaterial(_ m: Material) {
        guard var g = guide else { return }
        g.material = m
        guide = g
        if let region {
            let percent = "\(Int((region.coverage * 100).rounded()))"
            runChecks(guide: "markMaterial", input: GuideCheckInput(region: region, material: m), vars: ["percent": percent])
        }
        updateDraft()
    }

    /// 草稿效果只进预览、不进工程（不占撤销栈）；完成时才作为一条命令提交
    private func updateDraft() {
        guard let g = guide, let region, let material = g.material ?? g.guessed, let png = region.pngData() else {
            if draftEffect != nil { draftEffect = nil; rebuildScene() }
            return
        }
        var effect = g.editingEffectID.flatMap { id in project.materials.first { $0.id == id } }
            ?? draftEffect ?? MaterialEffect(material: material)
        effect.material = material
        effect.regionPNG = png
        effect.regionCoverage = region.coverage
        draftEffect = LabCommandApplier.restyle(LabProject(materials: [effect], feel: project.feel, wind: project.wind),
                                                presets: presets).materials.first.map { styled in
            var e = effect
            if !e.userTuned { e.strength = styled.strength; e.secondary = styled.secondary }
            return e
        } ?? effect
        rebuildScene()
    }

    /// 「完成这一处」：布料先要点固定端（followUp），其余直接提交
    func finishMaterialGuide() {
        guard var g = guide, let region, !region.isEmpty, let material = g.material ?? g.guessed else { return }
        g.material = material
        if g.phase == .select, let follow = guideDef("markMaterial")?.followUp?[material.rawValue], g.anchor == nil {
            g.phase = follow == "drawFlow" ? .flow : .anchor
            if g.phase == .flow {
                g.strokes = g.editingEffectID.flatMap { id in project.materials.first { $0.id == id }?.flowStrokes } ?? []
                regionTool = .brush                       // 画布手势：拖动时连续给点
            }
            guide = g
            say(guide: follow, key: "start", tone: .info)
            return
        }
        guide = g
        commitMaterialGuide()
    }

    // MARK: - M5：画流向（drawFlow）

    private func flowInput(_ point: NormPoint, ended: Bool) {
        guard var g = guide, g.phase == .flow, let region else { return }
        g.currentStroke.append(point)
        guard ended else { guide = g; return }
        let stroke = g.currentStroke
        g.currentStroke = []
        guide = g
        // 太短（点了一下而不是拖）不算一笔
        guard stroke.count >= 2, let a = stroke.first, let b = stroke.last, hypot(a.x - b.x, a.y - b.y) > 0.02 else { return }
        let mid = stroke[stroke.count / 2]
        if runChecks(guide: "drawFlow", input: GuideCheckInput(region: region, point: mid), vars: [:]) { return }
        g.strokes.append(stroke)
        guide = g
        say(guide: "drawFlow", key: "progress", tone: .info, vars: ["count": "\(g.strokes.count)"])
    }

    func undoLastStroke() {
        guard var g = guide, g.phase == .flow, !g.strokes.isEmpty else { return }
        g.strokes.removeLast()
        guide = g
    }

    /// 画完流向（或跳过 = 跟风向）→ 提交这一处流水
    func finishFlow() {
        guard guide?.phase == .flow else { return }
        say(guide: "drawFlow", key: "done", tone: .done)
        commitMaterialGuide()
    }

    /// 布料不点固定端：退回 v3 的包围盒顶边
    func finishMaterialGuideSkippingAnchor() {
        commitMaterialGuide()
    }

    /// 取消当前这一处（已完成的区域保留）
    func cancelGuideKeepingList() {
        cancelGuide()
        coach = nil
    }

    private func commitMaterialGuide() {
        guard let g = guide, let region, let material = g.material ?? g.guessed, let png = region.pngData() else { return }
        let coverage = region.coverage
        let tooBig = (presets.materials[material.rawValue].map { coverage > $0.coverageMax }) ?? false
        var commands: [LabCommand] = []
        var ids = project.materials.map(\.id)
        if let id = g.editingEffectID {
            commands = [.updateMaterialRegion(id: id, png: png, coverage: coverage), .setMaterialKind(id: id, material: material),
                        .setClothAnchor(id: id, anchor: material == .cloth ? g.anchor : nil),
                        .setFlowStrokes(id: id, strokes: material == .flow ? g.strokes : [])]
        } else {
            var effect = draftEffect ?? MaterialEffect(material: material)
            effect.material = material
            effect.regionPNG = png
            effect.regionCoverage = coverage
            effect.anchor = material == .cloth ? g.anchor : nil
            effect.flowStrokes = material == .flow ? g.strokes : []
            effect.timing = nextTiming(index: project.materials.filter { $0.material == material }.count)   // 同材质多处不同步
            if tooBig, let safe = presets.materials[material.rawValue]?.safeStrength {
                effect.strength = min(effect.strength, safe)     // 用户坚持大选区：降到安全强度并固定
                effect.userTuned = true
            }
            commands = [.addMaterialRegion(effect)]
            ids.append(effect.id)
        }
        guide = nil
        self.region = nil
        regionOverlay = nil
        draftEffect = nil
        dispatch(commands, answer: ("regions", ids.map(\.uuidString), .user))
        say(guide: "markMaterial", key: "done", tone: .done)
    }

    /// 工作台右侧栏「改」：回到「哪里会动」并编辑这一处
    func editMaterial(_ id: UUID) {
        if project.flow.currentStep != "regions" { goTo("regions") }
        cancelGuide()
        beginMaterialGuide(editing: id)
    }

    /// 画面里认出了人物（有「人物分层」这一步）
    var imageHasPerson: Bool { analysis?.hasPerson ?? false }

    func removeMaterial(_ id: UUID) {
        let remaining = project.materials.filter { $0.id != id }.map(\.id.uuidString)
        dispatch([.removeMaterial(id: id)], answer: ("regions", remaining, .user))
        if project.materials.isEmpty { beginMaterialGuide() }
    }

    // MARK: - layers：人物分层（M2，规格 §4.4）

    @Published private(set) var isSplitting = false
    @Published private(set) var pendingPerson: PersonLayer?      // 分出来、还没确认的人物层（预览描边）
    @Published private(set) var splitError: String?

    /// 已确认的人物遮罩（选区检查、减人物只认已分层的人物；选了「不分开」就没有人物）
    var personMask: RegionMask? {
        guard let png = project.person?.maskPNG else { return nil }
        return RegionMask(png: png, aspect: imageAspect)
    }

    /// 人物描边叠加（layers 步骤预览：已确认或刚分出来待确认的）
    var personOverlay: CGImage? {
        guard project.flow.currentStep == "layers", guide == nil,
              let png = (project.person ?? pendingPerson)?.maskPNG else { return nil }
        return RegionMask(png: png, aspect: imageAspect)?.overlayImage()
    }

    private func enterLayers() {
        if let person = project.person { pendingPerson = person; return }
        guard pendingPerson == nil, !isSplitting, let path = project.originalImagePath ?? project.background.imagePath else { return }
        isSplitting = true
        splitError = nil
        let generation = loadGeneration
        Task {
            do {
                let layer = try await PersonSplitter.split(imagePath: path)
                guard generation == self.loadGeneration else { return }
                self.isSplitting = false
                self.pendingPerson = layer
                // AI 先答：置信度够 → 「对」（分层）；不够 → 「不分开」
                if self.project.flow.answers["layers"] == nil {
                    let rule = self.presets.defaultRules.layersDefault
                    let ok = layer.maskConfidence >= rule.ifPersonMaskConfidenceAtLeast
                    self.dispatch([.setPersonLayer(ok ? layer : nil)], answer: ("layers", [ok ? rule.then : rule.else], .ai))
                }
            } catch {
                guard generation == self.loadGeneration else { return }
                self.isSplitting = false
                self.splitError = error.localizedDescription
                if self.project.flow.answers["layers"] == nil {
                    self.dispatch([.setPersonLayer(nil)], answer: ("layers", ["whole"], .ai))
                }
            }
        }
    }

    private func chooseLayers(_ id: String) {
        switch id {
        case "ok":
            guard let layer = project.person ?? pendingPerson else { return }
            dispatch([.setPersonLayer(layer)], answer: ("layers", ["ok"], .user))
        case "whole":
            dispatch([.setPersonLayer(nil)], answer: ("layers", ["whole"], .user))
        case "fix":
            beginPersonMaskGuide()
        default:
            break
        }
    }

    /// 「不太对，我刷一下」：在人物遮罩上用画笔加、橡皮减
    func beginPersonMaskGuide() {
        let pending = (project.person ?? pendingPerson).flatMap { RegionMask(png: $0.maskPNG, aspect: imageAspect) }
        guard let mask = pending ?? (sourceImage.map { _ in RegionMask(aspect: imageAspect) }) else { return }
        region = mask
        guide = GuideSession(id: "fixPersonMask")
        regionTool = .brush
        regionOverlay = mask.overlayImage()
        say(guide: "fixPersonMask", key: "start", tone: .info)
    }

    /// 刷完：用改后的遮罩重新抠人物、补背景
    func finishPersonMaskGuide() {
        guard guide?.id == "fixPersonMask", let edited = region, !edited.isEmpty,
              let path = project.originalImagePath ?? project.background.imagePath else { return }
        guide = nil
        region = nil
        regionOverlay = nil
        isSplitting = true
        let generation = loadGeneration
        let keep = project.person
        Task {
            do {
                var layer = try await PersonSplitter.split(imagePath: path, editedMask: edited)
                guard generation == self.loadGeneration else { return }
                if let keep {                         // 保留已选的动作、已付费的眼皮层
                    layer.behaviors = keep.behaviors
                    layer.spentYuan = keep.spentYuan
                }
                self.isSplitting = false
                self.pendingPerson = layer
                self.dispatch([.setPersonLayer(layer)], answer: ("layers", ["fix"], .user))
                self.say(guide: "fixPersonMask", key: "done", tone: .done)
            } catch {
                self.isSplitting = false
                self.splitError = error.localizedDescription
            }
        }
    }

    // MARK: - person：人物动作（M2，规格 §4.8）

    /// M2 已实现的动作（眼神灵动等 WE iris 参考；头发 / 饰品在 M3）
    static let availableBehaviors: [PersonBehavior] = [.breathe, .shadow, .blink, .eyes]

    @Published var pendingPaid: PersonBehavior?                  // 等待用户确认付费
    @Published private(set) var paidInProgress: PersonBehavior?

    func behaviorLabel(_ b: PersonBehavior) -> String { behaviorInfo(b)?["label"] as? String ?? b.rawValue }
    func behaviorDetail(_ b: PersonBehavior) -> String? { behaviorInfo(b)?["detail"] as? String }
    func behaviorCost(_ b: PersonBehavior) -> Double? { (behaviorInfo(b)?["cost"] as? [String: Any])?["yuan"] as? Double }

    private func behaviorInfo(_ b: PersonBehavior) -> [String: Any]? {
        ((config.presetsRaw["person"] as? [String: Any])?["behaviors"] as? [String: Any])?[b.rawValue] as? [String: Any]
    }

    /// 生成页「动态预备」约束文案（lab-presets person.animationFriendlyPrompt）
    var animationFriendlyPrompt: String? { (config.presetsRaw["person"] as? [String: Any])?["animationFriendlyPrompt"] as? String }

    var budgetCap: Double { (config.presetsRaw["person"] as? [String: Any])?["budgetCapYuan"] as? Double ?? 2 }

    /// 付费项是否还在预算内
    func withinBudget(_ b: PersonBehavior) -> Bool {
        (project.person?.spentYuan ?? 0) + (behaviorCost(b) ?? 0) <= budgetCap + 1e-9
    }

    func toggleBehavior(_ b: PersonBehavior) {
        guard let person = project.person else { return }
        let on = person.behaviors.contains(b)
        // 付费项第一次开启：先确认（已生成过的再开关不收费）
        if !on, b == .blink, person.blinkLayerPath == nil {
            guard withinBudget(b) else { showToast("这张壁纸的花费已到上限 ¥\(Int(budgetCap))"); return }
            pendingPaid = b
            return
        }
        // 眼神灵动：没标过眼睛 → 先点两下（用户动手，免费）
        if !on, b == .eyes, person.eyeCenters.count < 2 {
            beginEyesGuide()
            return
        }
        var behaviors = person.behaviors
        if on { behaviors.remove(b) } else { behaviors.insert(b) }
        dispatch([.toggleBehavior(b, on: !on)], answer: ("person", behaviors.map(\.rawValue).sorted(), .user))
    }

    func beginEyesGuide() {
        guard project.person != nil else { return }
        guide = GuideSession(id: "markEyes")
        region = personMask ?? RegionMask(aspect: imageAspect)
        regionOverlay = nil
        sayTapSequence("markEyes", fallback: ["左眼中心", "右眼中心"])
    }

    private func eyeTap(_ point: NormPoint) {
        guard var g = guide, g.id == "markEyes" else { return }
        let names = guideDef("markEyes")?.points ?? ["左眼中心", "右眼中心"]
        let current = g.taps.count < names.count ? names[g.taps.count] : ""
        let input = GuideCheckInput(point: point, personMask: personMask, previousPoint: g.taps.last)
        if runChecks(guide: "markEyes", input: input, vars: ["current": current]) { return }
        g.taps.append(point)
        guide = g
        guard g.taps.count >= 2 else { sayTapSequence("markEyes", fallback: names); return }
        let centers = Array(g.taps.prefix(2))
        guide = nil
        region = nil
        var behaviors = project.person?.behaviors ?? []
        behaviors.insert(.eyes)
        dispatch([.setEyeCenters(centers)], answer: ("person", behaviors.map(\.rawValue).sorted(), .user))
        say(guide: "markEyes", key: "done", tone: .done)
    }

    /// 用户确认付费 → 生成；只有成功才计费（失败不扣费、可重试）
    func confirmPaid() {
        guard let b = pendingPaid, b == .blink, let person = project.person,
              let original = project.originalImagePath ?? project.background.imagePath else { pendingPaid = nil; return }
        pendingPaid = nil
        paidInProgress = b
        let cost = behaviorCost(b) ?? 0.13
        let prompt = behaviorInfo(b)?["editPrompt"] as? String ?? BlinkService.defaultPrompt
        let generation = loadGeneration
        Task {
            do {
                let path = try await BlinkService.makeEyelidLayer(originalPath: original, person: person, prompt: prompt)
                guard generation == self.loadGeneration else { return }
                self.paidInProgress = nil
                var behaviors = person.behaviors
                behaviors.insert(b)
                self.dispatch([.setBlinkLayer(path: path, costYuan: cost)], answer: ("person", behaviors.map(\.rawValue).sorted(), .user))
                self.showToast("眨眼加好了")
            } catch {
                guard generation == self.loadGeneration else { return }
                self.paidInProgress = nil
                NSLog("[Blink] 失败：%@", "\(error)")
                self.showToast("生成失败，没有扣费，可以再试一次（\(Self.friendly(error))）")
            }
        }
    }

    func cancelPaid() { pendingPaid = nil }

    /// 给用户看的错误：我们自己的中文错误原样显示，系统 / 网络错误统一成一句话（英文错误码只进日志）
    static func friendly(_ error: Error) -> String {
        switch error {
        case let e as FineSplitService.FineError: return e.errorDescription ?? "处理失败"
        case let e as BlinkService.BlinkError: return e.errorDescription ?? "处理失败"
        case let e as PersonSplitter.SplitError: return e.errorDescription ?? "处理失败"
        default: return "网络或服务暂时不可用"
        }
    }

    // MARK: - AI 精细分层（付费升级）

    @Published var pendingFineSplit = false
    @Published private(set) var fineSplitInProgress = false

    private var fineSplitRaw: [String: Any]? { (config.presetsRaw["person"] as? [String: Any])?["fineSplit"] as? [String: Any] }

    /// 4 次改图 × 单价（眨眼另算）
    var fineSplitCost: Double { (fineSplitRaw?["perCallYuan"] as? Double ?? 0.13) * Double(FineSplitService.callCount) }

    var fineSplitWithinBudget: Bool { (project.person?.spentYuan ?? 0) + fineSplitCost <= budgetCap + 1e-9 }

    func requestFineSplit() {
        guard project.person != nil, !fineSplitInProgress else { return }
        guard fineSplitWithinBudget else { showToast("这张壁纸的花费已到上限 ¥\(Int(budgetCap))"); return }
        pendingFineSplit = true
    }

    /// 确认后生成；质检通过才计费（失败不扣费、可重试）
    func confirmFineSplit() {
        pendingFineSplit = false
        guard let person = project.person, let original = project.originalImagePath ?? project.background.imagePath else { return }
        fineSplitInProgress = true
        let cost = fineSplitCost
        let config = FineSplitService.Config(raw: fineSplitRaw)
        let generation = loadGeneration
        Task {
            do {
                let parts = try await FineSplitService.split(originalPath: original, person: person, config: config)
                guard generation == self.loadGeneration else { return }
                self.fineSplitInProgress = false
                var behaviors = person.behaviors
                behaviors.insert(.hair)
                self.dispatch([.setFineParts(parts, costYuan: cost)], answer: ("person", behaviors.map(\.rawValue).sorted(), .user))
                self.showToast("精细分层好了：\(parts.count) 层")
            } catch {
                guard generation == self.loadGeneration else { return }
                self.fineSplitInProgress = false
                NSLog("[FineSplit] 失败：%@", "\(error)")
                self.showToast("精细分层没成功，没有扣费（\(Self.friendly(error))）")
            }
        }
    }

    /// 恢复成单层人物（已付的不退，但可随时再切回来要重新生成）
    func revertFineSplit() {
        dispatch([.setFineParts([], costYuan: 0)], answer: ("person", (project.person?.behaviors ?? []).map(\.rawValue).sorted(), .user))
    }

    /// 骨骼没识别出来时（动漫半身图常见），呼吸先降级为整体轻摆；用户可以点 4 下标出身体
    var needsRigHelp: Bool {
        guard let person = project.person else { return false }
        return person.behaviors.contains(.breathe) && person.rigSource == .none
    }

    func beginRigGuide() {
        guard project.person != nil else { return }
        guide = GuideSession(id: "markRig")
        region = personMask
        regionOverlay = nil
        sayRig()
    }

    private var rigPointNames: [String] { guideDef("markRig")?.points ?? ["头顶", "下巴", "胸口", "腰"] }

    private func sayRig() {
        guard let g = guide, g.id == "markRig" else { return }
        let names = rigPointNames
        let next = g.taps.count < names.count ? names[g.taps.count] : ""
        say(guide: "markRig", key: g.taps.isEmpty ? "start" : "progress", tone: .info, vars: ["next": next])
    }

    private func rigTap(_ point: NormPoint) {
        guard var g = guide, g.id == "markRig" else { return }
        let names = rigPointNames
        let current = g.taps.count < names.count ? names[g.taps.count] : ""
        if runChecks(guide: "markRig", input: GuideCheckInput(point: point, personMask: personMask), vars: ["current": current]) { return }
        g.taps.append(point)
        guide = g
        if g.taps.count < names.count { sayRig(); return }
        // 用户点的顺序：头顶、下巴、胸口、腰 → 骨骼链需要 腰 → 胸口 → 下巴 → 头顶
        let chain = Array(g.taps.reversed())
        guide = nil
        region = nil
        dispatch([.setRigFromTaps(chain)], answer: ("person", (project.person?.behaviors ?? []).map(\.rawValue).sorted(), .user))
        say(guide: "markRig", key: "done", tone: .done)
    }

    /// 引导任务的「撤一笔」：tapSequence 去掉最后一个点
    func undoLastTap() {
        guard var g = guide, !g.taps.isEmpty else { return }
        g.taps.removeLast()
        if g.id == "markAccessory", g.taps.isEmpty { region = RegionMask(aspect: imageAspect); regionOverlay = nil }
        guide = g
        if g.id == "markRig" { sayRig() } else { sayTapSequence(g.id, fallback: []) }
    }

    // MARK: - M3：头发分区 / 饰品（引导任务；动画等 WE 参考文件到位后接入）

    /// 同类部件的随机微差：起播相位在 startPhaseRange 内错开，速度逐个 ±speedJitter（v3 §7.2，对标 Elisa 80–91% 起播）
    func nextTiming(index: Int) -> PartTiming {
        let jitter = (config.presetsRaw["person"] as? [String: Any])?["phaseJitter"] as? [String: Any]
        let range = jitter?["startPhaseRange"] as? [Double] ?? [0.8, 0.91]
        let speedJitter = jitter?["speedJitter"] as? Double ?? 0.01
        let golden = (Double(index) * 0.618033988749).truncatingRemainder(dividingBy: 1)   // 黄金比例散开，不扎堆
        let lo = range.first ?? 0.8, hi = range.last ?? 0.91
        let sign: Double = index % 2 == 0 ? 1 : -1
        return PartTiming(phase: lo + (hi - lo) * golden, speed: 1 + sign * speedJitter * Double((index + 1) / 2))
    }

    var maxHairZones: Int { guideDef("brushHair")?.maxZones ?? 4 }

    /// 刷一缕会飘的头发：画笔刷发梢 →「刷好了」→ 点发根
    func beginHairGuide() {
        guard let person = project.person else { return }
        guard person.hairZones.count < maxHairZones else { showToast("最多 \(maxHairZones) 缕"); return }
        region = RegionMask(aspect: imageAspect)
        guide = GuideSession(id: "brushHair")
        regionTool = .brush
        regionOverlay = nil
        say(guide: "brushHair", key: "start", tone: .info)
    }

    func finishHairStroke() {
        guard var g = guide, g.id == "brushHair", let region, !region.isEmpty else { return }
        g.phase = .anchor
        guide = g
        say(guide: "brushHair", key: "askRoot", tone: .info)
    }

    private func hairRootTap(_ root: NormPoint) {
        guard let region, let png = region.pngData() else { return }
        if runChecks(guide: "brushHair", input: GuideCheckInput(region: region, point: root), vars: [:]) { return }
        let index = (project.person?.hairZones.count ?? 0) + (project.materials.count)
        let zone = HairZone(maskPNG: png, root: root, timing: nextTiming(index: index))
        guide = nil
        self.region = nil
        regionOverlay = nil
        var behaviors = project.person?.behaviors ?? []
        behaviors.insert(.hair)
        dispatch([.addHairZone(zone)], answer: ("person", behaviors.map(\.rawValue).sorted(), .user))
        say(guide: "brushHair", key: "done", tone: .done)
    }

    /// 点饰品 → 点挂点；第一下同时在人物身上用魔棒选出饰品区域
    func beginAccessoryGuide() {
        guard project.person != nil else { return }
        region = RegionMask(aspect: imageAspect)
        guide = GuideSession(id: "markAccessory")
        regionOverlay = nil
        sayTapSequence("markAccessory", fallback: ["饰品", "挂点"])
    }

    private func sayTapSequence(_ id: String, fallback: [String]) {
        guard let g = guide else { return }
        let names = guideDef(id)?.points ?? fallback
        let next = g.taps.count < names.count ? names[g.taps.count] : ""
        say(guide: id, key: g.taps.isEmpty ? "start" : "progress", tone: .info, vars: ["next": next])
    }

    private func accessoryTap(_ point: NormPoint) {
        guard var g = guide, g.id == "markAccessory", let region, let cg = sourceImage else { return }
        let names = guideDef("markAccessory")?.points ?? ["饰品", "挂点"]
        let current = g.taps.count < names.count ? names[g.taps.count] : ""
        if runChecks(guide: "markAccessory", input: GuideCheckInput(point: point, personMask: personMask), vars: ["current": current]) { return }
        if g.taps.isEmpty {
            region.wand(at: CGPoint(x: point.x, y: point.y), source: cg, tolerance: presets.regionTools.wandTolerance)
            if let person = personMask { region.setPixels(zip(region.pixels, person.resampled(to: region)).map { $0 > 0 && $1 > 0 ? 255 : 0 }) }
            regionOverlay = region.overlayImage()
        }
        g.taps.append(point)
        guide = g
        guard g.taps.count >= 2 else { sayTapSequence("markAccessory", fallback: names); return }
        // 饰品区域太大（魔棒漏进身体）就不存遮罩，只按「挂点 → 尖端」摆动
        let mask = region.coverage > 0 && region.coverage < 0.02 ? region.pngData() : nil
        let index = (project.person?.accessories.count ?? 0) + (project.person?.hairZones.count ?? 0)
        let pin = AccessoryPin(tip: g.taps[0], pivot: g.taps[1], maskPNG: mask, timing: nextTiming(index: index))
        guide = nil
        self.region = nil
        regionOverlay = nil
        var behaviors = project.person?.behaviors ?? []
        behaviors.insert(.accessory)
        dispatch([.addAccessory(pin)], answer: ("person", behaviors.map(\.rawValue).sorted(), .user))
        say(guide: "markAccessory", key: "done", tone: .done)
    }

    func removeHairZone(_ id: UUID) {
        dispatch([.removeHairZone(id: id)], answer: ("person", (project.person?.behaviors ?? []).map(\.rawValue).sorted(), .user))
    }

    func removeAccessory(_ id: UUID) {
        dispatch([.removeAccessory(id: id)], answer: ("person", (project.person?.behaviors ?? []).map(\.rawValue).sorted(), .user))
    }

    // MARK: - M4：对话抽屉（规格 §8）

    @Published var chatOpen = false
    @Published private(set) var chatMessages: [LabChatMessage] = []
    @Published private(set) var isChatting = false

    func sendChat(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isChatting else { return }
        let history = chatMessages.filter { $0.role != .coach }.suffix(6).map { (role: $0.role == .user ? "user" : "assistant", text: $0.text) }
        chatMessages.append(LabChatMessage(role: .user, text: trimmed))
        isChatting = true
        let context = LabChatService.Context(
            projectSummary: recipe.map(\.text).joined(separator: "；"),
            currentStep: currentStep?.title ?? project.flow.currentStep,
            currentGuide: guide?.id ?? "",
            history: Array(history))
        let config = self.config
        let generation = loadGeneration
        Task {
            do {
                let result = try await LabChatService.reply(to: trimmed, context: context, config: config)
                guard generation == self.loadGeneration else { return }
                if !result.dropped.isEmpty { NSLog("[LabChat] 丢弃的操作：%@", result.dropped.joined(separator: "；")) }
                self.isChatting = false
                self.execute(result.ops)
                if !result.reply.isEmpty { self.chatMessages.append(LabChatMessage(role: .assistant, text: result.reply)) }
            } catch {
                guard generation == self.loadGeneration else { return }
                self.isChatting = false
                NSLog("[LabChat] 请求失败：%@", "\(error)")      // 原始报错只进日志，不给用户看英文错误码
                self.chatMessages.append(LabChatMessage(role: .assistant, text: "暂时连不上助手，可以直接在右边卡片里操作，或者稍后再问。"))
            }
        }
    }

    /// 校验过的操作 → 工程命令（合并成一个撤销步）+ 界面动作（切工具、开始任务、跳步骤）
    func execute(_ ops: [LabChatOp]) {
        var commands: [LabCommand] = []
        var answers: [(key: String, choice: [String], source: AnswerSource)] = []
        var touchesAtmosphere = false
        var after: [() -> Void] = []
        for op in ops {
            let a = op.args
            switch op.name {
            case "setFeel":
                if let v = a["value"] as? String, let f = Feel(rawValue: v) { commands.append(.setFeel(f)); answers.append(("feel.tempo", [v], .user)) }
            case "setWind":
                if let v = a["value"] as? String, let w = WindChoice(rawValue: v) { commands.append(.setWind(w)); answers.append(("feel.wind", [v], .user)) }
            case "setParallax":
                if let v = a["value"] as? String, let c = ParallaxChoice(rawValue: v) { commands.append(.setParallax(c)); answers.append(("depth", [v], .user)) }
            case "flipFlow":
                if project.materials.contains(where: { $0.material == .flow }) { commands.append(.flipFlow) }
            case "nudgeMaterial":
                if let m = (a["material"] as? String).flatMap(Material.init), let field = a["field"] as? String, let d = a["delta"] as? Int {
                    commands.append(.nudgeMaterial(material: m, field: field, delta: d))
                }
            case "toggleMaterial":
                guard let m = (a["material"] as? String).flatMap(Material.init), let on = a["on"] as? Bool else { break }
                if on {
                    if !project.materials.contains(where: { $0.material == m }) { after.append { self.startGuide("markMaterial") } }
                } else {
                    commands += project.materials.filter { $0.material == m }.map { .removeMaterial(id: $0.id) }
                }
            case "addAtmosphere":
                if let k = (a["kind"] as? String).flatMap(AtmosphereKind.init) { commands.append(.addAtmosphere(k)); touchesAtmosphere = true }
            case "removeAtmosphere":
                if let k = (a["kind"] as? String).flatMap(AtmosphereKind.init) { commands.append(.removeAtmosphere(k)); touchesAtmosphere = true }
            case "nudgeAtmosphere":
                if let k = (a["kind"] as? String).flatMap(AtmosphereKind.init), let field = a["field"] as? String, let d = a["delta"] as? Int {
                    commands.append(.nudgeAtmosphere(kind: k, field: field, delta: d))
                }
            case "toggleBehavior":
                guard let b = (a["behavior"] as? String).flatMap(PersonBehavior.init), let on = a["on"] as? Bool else { break }
                after.append { self.chatToggleBehavior(b, on: on) }
            case "setTool":
                // 真实模型实测（2026-11-19）：「你帮我把湖选出来」只回了 setTool、漏了 startGuide → 没有进行中的任务时代为开始选区
                // （人物步骤除外：那里的工具属于刷头发等任务，不把用户拽去别的步骤）
                if let t = (a["tool"] as? String).flatMap(RegionTool.init) {
                    after.append {
                        if self.guide == nil, self.project.flow.currentStep != "person", !ops.contains(where: { $0.name == "startGuide" }) {
                            self.startGuide("markMaterial")
                        }
                        self.regionTool = t
                    }
                }
            case "startGuide":
                if let g = a["guide"] as? String { after.append { self.startGuide(g) } }
            case "goToStep":
                if let st = a["step"] as? String { after.append { self.goTo(st) } }
            case "undo":
                after.append { self.undo() }
            default:
                break
            }
        }
        if !commands.isEmpty {
            dispatch(commands, answers: answers)          // 没有答案也入撤销栈（answers 为空 = 用户操作）
            if touchesAtmosphere {
                let order = presets.atmosphere.orderPreference
                project.flow.answers["atmosphere"] = StepAnswer(
                    choice: project.atmosphere.map(\.kind.rawValue).sorted { (order.firstIndex(of: $0) ?? 9) < (order.firstIndex(of: $1) ?? 9) },
                    source: .user)
            }
        }
        for action in after { action() }
    }

    /// 对话里的「开 / 关某个人物动作」：需要动手的进对应引导任务，收费的走确认弹窗（不直接扣费）
    private func chatToggleBehavior(_ b: PersonBehavior, on: Bool) {
        guard let person = project.person else { return }
        guard person.behaviors.contains(b) != on else { return }
        if project.flow.currentStep != "person" { goTo("person") }
        switch (b, on) {
        case (.hair, true): beginHairGuide()
        case (.accessory, true): beginAccessoryGuide()
        default: toggleBehavior(b)
        }
    }

    /// 对话里的 startGuide：跳到对应步骤并开始任务（已在做就不打断）
    func startGuide(_ id: String) {
        if guide?.id == id { return }
        switch id {
        case "dragFrame": goTo("framing")
        case "fixPersonMask": goTo("layers"); beginPersonMaskGuide()
        case "markMaterial", "markClothAnchor":
            if project.flow.currentStep != "regions" { goTo("regions") }
            if guide == nil { beginMaterialGuide() }
        case "drawFlow":
            // 已有流水 → 直接重画它的流向；没有 → 先去选区（选了「流水」会自动接画流向）
            if project.flow.currentStep != "regions" { goTo("regions") }
            if let flow = project.materials.first(where: { $0.material == .flow }) {
                beginMaterialGuide(editing: flow.id)
                finishMaterialGuide()
            } else if guide == nil {
                beginMaterialGuide()
            }
        case "markRig": goTo("person"); beginRigGuide()
        case "markEyes": goTo("person"); beginEyesGuide()
        case "brushHair": goTo("person"); beginHairGuide()
        case "markAccessory": goTo("person"); beginAccessoryGuide()
        default: break
        }
    }

    // MARK: - 单选 / 复合题

    func choose(step: String, question: String? = nil, option: FlowOption) {
        let key = question.map { "\(step).\($0)" } ?? step
        var commands: [LabCommand] = []
        switch key {
        case "feel.tempo": if let f = Feel(rawValue: option.id) { commands = [.setFeel(f)] }
        case "feel.wind": if let w = WindChoice(rawValue: option.id) { commands = [.setWind(w)] }
        case "depth":
            if let c = ParallaxChoice(rawValue: option.id) { commands = [.setParallax(c)] }
        case "layers":
            chooseLayers(option.id)
            return
        default: break
        }
        guard !commands.isEmpty else { return }
        dispatch(commands, answer: (key, [option.id], .user))
        if key == "depth" { scene?.playParallaxDemo() }
    }

    func selectedOption(step: String, question: String? = nil) -> String? {
        let key = question.map { "\(step).\($0)" } ?? step
        return project.flow.answers[key]?.choice.first
    }

    func answerSource(_ key: String) -> AnswerSource? { project.flow.answers[key]?.source }

    // MARK: - 氛围

    var atmosphereRecommendations: [AtmosphereKind] {
        let max = FlowEngine.step("atmosphere", context)?.maxItems ?? 3
        return FlowDefaults.atmosphereRecommendations(project: project, analysis: analysis, presets: presets, maxItems: max)
    }

    func toggleAtmosphere(_ kind: AtmosphereKind) {
        let on = project.atmosphere.contains { $0.kind == kind }
        var picked = Set(project.atmosphere.map(\.kind))
        if on { picked.remove(kind) } else { picked.insert(kind) }
        let order = presets.atmosphere.orderPreference
        dispatch([on ? .removeAtmosphere(kind) : .addAtmosphere(kind)],
                 answer: ("atmosphere", picked.map(\.rawValue).sorted { (order.firstIndex(of: $0) ?? 9) < (order.firstIndex(of: $1) ?? 9) }, .user))
        if !on { selectedAtmosphereID = project.atmosphere.first { $0.kind == kind }?.id }
    }

    /// 拖动区域框：拖动中实时改预览，松手才入撤销栈
    func liveMoveAtmosphere(_ id: UUID, region: NormRect) {
        if liveEditSnapshot == nil { liveEditSnapshot = project }
        guard let i = project.atmosphere.firstIndex(where: { $0.id == id }) else { return }
        project.atmosphere[i].region = region
        scene?.rebuildAtmosphere(project.atmosphere, windDegrees: project.windDegrees)
    }

    func endAtmosphereDrag(_ id: UUID) {
        guard let snapshot = liveEditSnapshot, let effect = project.atmosphere.first(where: { $0.id == id }) else { return }
        liveEditSnapshot = nil
        project = snapshot
        dispatch([.setAtmosphereRegion(id: id, region: effect.region)])
    }

    static func atmosphereName(_ kind: AtmosphereKind) -> String {
        switch kind {
        case .clouds: return "浮云"
        case .fog: return "薄雾"
        case .petals: return "花瓣"
        case .leaves: return "落叶"
        case .bamboo: return "竹叶"
        }
    }

    static func atmosphereIcon(_ kind: AtmosphereKind) -> String {
        switch kind {
        case .clouds: return "cloud"
        case .fog: return "cloud.fog"
        case .petals: return "camera.macro"
        case .leaves: return "leaf"
        case .bamboo: return "leaf.fill"
        }
    }

    // MARK: - 完成

    /// 配方页每行（规格 §4.10）
    var recipe: [(step: String, text: String)] {
        stepBar.filter { $0.id != "finish" }.compactMap { step in
            switch step.id {
            case "source":
                return (step.id, "画面：" + (project.background.imagePath == nil ? "纯色背景" : project.name))
            case "framing":
                return (step.id, "取景：" + (answerSource("framing") == .user ? "已调整" : "自动"))
            case "layers":
                return (step.id, "人物：" + (project.person == nil ? "整张一起动" : "单独一层"))
            case "person":
                let names = (project.person?.behaviors ?? []).sorted { $0.rawValue < $1.rawValue }.map { behaviorLabel($0) }
                return (step.id, "人物动作：" + (names.isEmpty ? "不动" : names.joined(separator: "、")))
            case "regions":
                let names = project.materials.map { presets.materials[$0.material.rawValue]?.label ?? $0.material.rawValue }
                return (step.id, "会动的地方：" + (names.isEmpty ? "没有" : names.joined(separator: "、")))
            case "feel":
                let tempo = optionLabel("feel", "tempo", project.feel.rawValue)
                let wind = optionLabel("feel", "wind", project.wind.rawValue)
                return (step.id, "感觉：\(tempo) · 风：\(wind)")
            case "atmosphere":
                let names = project.atmosphere.map { Self.atmosphereName($0.kind) }
                return (step.id, "氛围：" + (names.isEmpty ? "不加" : names.joined(separator: "、")))
            case "depth":
                return (step.id, "景深：" + optionLabel("depth", nil, project.parallaxChoice.rawValue))
            default:
                return nil
            }
        }
    }

    private func optionLabel(_ step: String, _ question: String?, _ id: String) -> String {
        guard let s = FlowEngine.step(step, context) else { return id }
        let options = question.flatMap { q in s.questions?.first { $0.id == q }?.options } ?? s.options ?? []
        return options.first { $0.id == id }?.label ?? id
    }

    func applyToDesktop(appState: AppState) {
        if activeVersionID == nil { saveVersion() }
        appState.setDynamicWallpaper(project: project)
        showToast("已设为桌面壁纸")
    }

    func saveOnly() {
        if activeVersionID == nil { saveVersion() }
        LabStore.saveCurrent(project)
        showToast("已保存，下次打开实验室接着改")
    }

    private func showToast(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            if self.toast == text { self.toast = nil }
        }
    }

    // MARK: - 画布坐标

    var hasImageBackground: Bool { sourceImage != nil }

    /// 图片在画布中的位置（与 LabScene 的取景一致：framing 矩形铺满画布）
    func imageFrame(in canvas: CGRect) -> CGRect {
        guard let size = scene?.textureSize, size.width > 0, size.height > 0 else { return canvas }
        let r = (sourceImage != nil ? project.framing : nil)?.cgRect ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let fill = max(canvas.width / (size.width * r.width), canvas.height / (size.height * r.height))
        let w = size.width * fill, h = size.height * fill
        return CGRect(x: canvas.midX - r.midX * w, y: canvas.midY - r.midY * h, width: w, height: h)
    }

    var imageAspect: CGFloat {
        sourceImage.map { CGFloat($0.width) / CGFloat(max($0.height, 1)) } ?? 16 / 9
    }

    var sourceNSImage: NSImage? {
        project.background.imagePath.flatMap { NSImage(contentsOfFile: $0) }
    }
}

private extension LabProject {
    init(materials: [MaterialEffect], feel: Feel, wind: WindChoice) {
        self.init()
        self.materials = materials
        self.feel = feel
        self.wind = wind
    }
}

struct LabChatMessage: Identifiable, Equatable {
    enum Role { case user, assistant, coach }
    let id = UUID()
    let role: Role
    let text: String
}
