import AppKit
import ImageIO
import UniformTypeIdentifiers
import SpriteKit
import SwiftUI
import simd

// 实验室引导流程 M1 无界面自测（规格 §11 M1 验收）。
// 用法：AIWALLPAPER_LABFLOW_SELFTEST=<16:9 风景图> AIWALLPAPER_LABFLOW_SELFTEST_TALL=<非 16:9 图> AIWALLPAPER_LABFLOW_OUT=<输出目录> AIWallpaper
// 直接驱动 LabController（与界面同一套方法），逐条断言并输出离屏截图；测试前后备份 / 恢复用户的当前工程与磁盘配置。

@MainActor
enum LabFlowSelfTest {

    static var isRequested: Bool { ProcessInfo.processInfo.environment["AIWALLPAPER_LABFLOW_SELFTEST"] != nil }

    private static var results: [(String, Bool, String)] = []
    private static var outDir = URL(fileURLWithPath: NSTemporaryDirectory())

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        results.append((name, ok, detail))
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  —  \(detail)")")
    }

    static func run() async {
        let env = ProcessInfo.processInfo.environment
        guard let wide = env["AIWALLPAPER_LABFLOW_SELFTEST"] else { return }
        // 旧用例按步骤逐步走（测步骤与引导任务本身）；一键默认路径单独测（testOneClickWorkspace）
        LabController.autoDefaults = false
        let tall = env["AIWALLPAPER_LABFLOW_SELFTEST_TALL"]
        let half = env["AIWALLPAPER_LABFLOW_SELFTEST_HALF"]
        if let out = env["AIWALLPAPER_LABFLOW_OUT"] { outDir = URL(fileURLWithPath: out) }
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        // 备份：用户当前工程 + 磁盘配置
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AIWallpaper")
        let current = support.appendingPathComponent("DynamicProjects/lab-current.json")
        let backup = try? Data(contentsOf: current)
        let presetsURL = LabFlowConfig.diskDirectory.appendingPathComponent("lab-presets.json")
        let flowURL = LabFlowConfig.diskDirectory.appendingPathComponent("lab-flow.json")
        let presetsBackup = try? Data(contentsOf: presetsURL)
        let flowBackup = try? Data(contentsOf: flowURL)
        defer {
            if let backup { try? backup.write(to: current) } else { try? FileManager.default.removeItem(at: current) }
            if let presetsBackup { try? presetsBackup.write(to: presetsURL) }
            if let flowBackup { try? flowBackup.write(to: flowURL) }
        }

        let meta = WallpaperMetadata(
            elements: ["草地", "小溪", "大树", "积云"], mood: ["宁静"],
            color: ColorInfo(dominant: ["绿"], brightness: "light", warmth: "warm", contrast: "medium"),
            scene: ["田园", "草地"], theme: ["手绘"],
            lighting: LightingInfo(sources: ["阳光"], direction: "ambient", intensity: "medium"),
            depth: DepthInfo(openness: "open", layers: 3),
            composition: CompositionInfo(focalPoint: "center", weight: "balanced", clearZones: []),
            temporal: TemporalInfo(timeOfDay: "afternoon", season: "summer"), energy: .low)

        // 真实对话模型跑 7 个示例（几分钱，需用户同意后用 AIWALLPAPER_CHAT_LIVE=1 单独跑）
        if env["AIWALLPAPER_CHAT_LIVE"] == "1" {
            await testChatLive(wide, meta)
            let failed = results.filter { !$0.1 }
            print("\n== 真实对话结束：\(results.count - failed.count)/\(results.count) 通过 ==")
            exit(failed.isEmpty ? 0 : 1)
        }
        // 真实接口眨眼（会花约 ¥0.13，需用户同意后用 AIWALLPAPER_BLINK_LIVE=1 单独跑）
        if env["AIWALLPAPER_BLINK_LIVE"] == "1" {
            await testBlinkLive(wide, meta)
            let failed = results.filter { !$0.1 }
            print("\n== 真实眨眼结束：\(results.count - failed.count)/\(results.count) 通过 ==")
            exit(failed.isEmpty ? 0 : 1)
        }
        // 真实接口精细分层（4 次改图约 ¥0.52，需用户同意后用 AIWALLPAPER_FINESPLIT_LIVE=1 单独跑）
        if env["AIWALLPAPER_FINESPLIT_LIVE"] == "1" {
            await testFineSplitLive(spikeDir: URL(fileURLWithPath: wide).deletingLastPathComponent().deletingLastPathComponent())
            let failed = results.filter { !$0.1 }
            print("\n== 真实精细分层结束：\(results.count - failed.count)/\(results.count) 通过 ==")
            exit(failed.isEmpty ? 0 : 1)
        }
        await testOneClickWorkspace(wide, meta)
        await testDefaultPath(wide, meta)
        await testRegions(wide, meta)
        await testFeelUniformAndUndo(wide, meta)
        await testAtmosphereUserTuned(wide, meta)
        if let tall { await testFraming(tall, meta) }
        testConfigOverrideAndFallback(presetsURL: presetsURL, flowURL: flowURL)
        testV5Decode()
        await testResume(wide, meta)
        // —— M2 人物 ——
        await testPersonLayer(wide, meta)
        if let half { await testHalfBodyRig(half); await testHairAccessory(half); await testPartsAnimation(half) }
        await testTimeOffset(wide, meta)
        await testChat(wide, meta)
        await testFlowSkyFoliage(wide, meta)
        await testFineSplit(spikeDir: URL(fileURLWithPath: wide).deletingLastPathComponent().deletingLastPathComponent(), wrong: wide)
        await testBlinkAndBudget(wide, meta)

        let failed = results.filter { !$0.1 }
        print("\n== 自测结束：\(results.count - failed.count)/\(results.count) 通过 ==")
        exit(failed.isEmpty ? 0 : 1)
    }

    // MARK: - 工具

    private static func started(_ path: String, _ meta: WallpaperMetadata?) async -> LabController {
        let lab = LabController()
        lab.start(imagePath: path, title: "自测", metadata: meta)
        await waitAnalysis(lab)
        return lab
    }

    private static func waitAnalysis(_ lab: LabController) async {
        for _ in 0..<200 where lab.isAnalyzing { try? await Task.sleep(for: .milliseconds(50)) }
        // 人物图会自动进入分层步骤并在后台拆人物：等拆完（AI 默认答案落定）
        for _ in 0..<300 where lab.isSplitting || (lab.project.flow.currentStep == "layers" && lab.project.flow.answers["layers"] == nil) {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private static func choose(_ lab: LabController, _ optionID: String) {
        guard let step = lab.currentStep, let o = step.options?.first(where: { $0.id == optionID }) else { return }
        lab.choose(step: step.id, option: o)
    }

    /// 人物图先到分层步骤：按需选「不分开」或「对」，再去「哪里会动」
    private static func toRegions(_ lab: LabController, whole: Bool) {
        if lab.project.flow.currentStep == "layers" { choose(lab, whole ? "whole" : "ok") }
        lab.goTo("regions")
    }

    /// 离屏渲染预览场景（播放 t 秒后的一帧）
    private static func snapshotScene(_ lab: LabController, _ name: String, seconds: Double = 1.5) async {
        guard let scene = lab.scene else { return }
        let view = SKView(frame: CGRect(origin: .zero, size: CGSize(width: 960, height: 540)))
        view.presentScene(scene)
        scene.isPaused = false
        try? await Task.sleep(for: .seconds(seconds))
        guard let texture = view.texture(from: scene) else { return }
        let cg = texture.cgImage()
        let rep = NSBitmapImageRep(cgImage: cg)
        try? rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("\(name).png"))
    }

    /// 离屏渲染整页界面（SpriteView 在离屏渲染里为空，画布区另见场景截图）
    /// 用离屏窗口里的 NSHostingView 截图：ImageRenderer 画不出输入框 / 下拉 / 开关（显示成黄色禁止符号）；
    /// 画布里的 SpriteView 仍是空的（Metal），画布内容另见场景截图
    private static func snapshotUI(_ lab: LabController, _ name: String) {
        let size = NSSize(width: 1280, height: 760)
        let host = NSHostingView(rootView: LabView(lab: lab).environmentObject(AppState.shared)
            .environment(\.labStaticLayout, true).frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: outDir.appendingPathComponent("\(name).png"))
    }

    // MARK: - 用例

    /// 即梦式界面：开始页（参考图 + 一句话 + 模板）→ 点「开始」零操作出第一版 → 模板 / 版本 / 撤销 / 浮动工具条
    private static func testOneClickWorkspace(_ path: String, _ meta: WallpaperMetadata) async {
        LabController.autoDefaults = true
        defer { LabController.autoDefaults = false }
        let lab = LabController()
        lab.backToStartPage()
        check("开始页：没放图时「开始」不可用", lab.onStartPage && lab.startImage == nil && lab.startSolid == nil)
        lab.startImage = Wallpaper(source: .generated, title: "田园小红帽", imagePath: path, metadata: meta)
        lab.startOptions.templateID = "sakura"
        lab.startOptions.prompt = "动得活泼一点"
        snapshotUI(lab, "16-开始页")
        // 那句话交给对话（模拟模型回复，不调接口）
        LabChatService.replyOverride = { _ in #"{"ops":[{"op":"setFeel","value":"lively"}],"reply":"好，活泼一点。"}"# }
        defer { LabChatService.replyOverride = nil }
        let t0 = Date()
        lab.startFromStartPage()
        for _ in 0..<600 where lab.isAnalyzing || lab.isAutoRunning || lab.isSplitting || lab.isChatting {
            try? await Task.sleep(for: .milliseconds(50))
        }
        check("点「开始」零操作出第一版：落到工作台", !lab.onStartPage && lab.project.flow.currentStep == "finish" && lab.scene != nil,
              String(format: "%.1fs · 步骤 %@", Date().timeIntervalSince(t0), lab.project.flow.currentStep))
        check("模板生效：樱花飘落 → 有花瓣", lab.project.atmosphere.contains { $0.kind == .petals } && lab.appliedTemplateID == "sakura",
              "氛围 \(lab.project.atmosphere.map(\.kind.rawValue))")
        check("人物图自动分层 + 默认呼吸（免费项）", lab.project.person?.behaviors.contains(.breathe) == true,
              lab.project.person == nil ? (lab.splitError ?? "没分出人物") : "已分层")
        check("开始页那句话交给对话执行：感觉 → 活泼", lab.project.feel == .lively, "\(lab.project.feel)")
        check("AI 初版存为第一个版本", lab.versions.first?.name.contains("樱花") == true, lab.versions.map(\.name).description)
        snapshotUI(lab, "17-工作台")
        // 工作台里换模板 → 一次撤销回来
        if let mist = lab.template(id: "morningMist") { lab.applyTemplate(mist) }
        check("换模板「晨雾」：氛围只剩雾", lab.project.atmosphere.map(\.kind) == [.fog], "\(lab.project.atmosphere.map(\.kind.rawValue))")
        lab.undo()
        check("撤销 → 回到花瓣", lab.project.atmosphere.contains { $0.kind == .petals })
        lab.applyTemplate(lab.template(id: "morningMist")!)
        lab.saveVersion()
        check("存为版本 → 2 个版本", lab.versions.count == 2 && lab.activeVersionID == lab.versions.last?.id)
        lab.restoreVersion(lab.versions[0])
        check("点初版 → 回到那一版（花瓣）", lab.project.atmosphere.contains { $0.kind == .petals } && lab.activeVersionID == lab.versions[0].id)
        lab.undo()
        check("回版本也能撤销", lab.project.atmosphere.map(\.kind) == [.fog])
        // 右侧栏「再选一处」→ 画布浮动工具条（引导任务）
        lab.startGuide("markMaterial")
        check("「再选一处」→ 开始点选任务", lab.guide?.id == "markMaterial")
        lab.regionInput(CGPoint(x: 0.62, y: 0.84), ended: true)
        snapshotUI(lab, "18-工作台-选区工具条")
        lab.cancelGuideKeepingList()
        // 换一张图 → 开始页，可继续上次
        lab.backToStartPage()
        check("换一张图 → 开始页，可「继续上次」", lab.onStartPage && lab.canResume)
        lab.resume()
        check("继续上次 → 回工作台", !lab.onStartPage)
    }

    /// 只点「下一步」到配方页：跳过 source / framing，≤6 次，有氛围在动
    private static func testDefaultPath(_ path: String, _ meta: WallpaperMetadata) async {
        let lab = await started(path, meta)
        check("16:9 人物图跳过 source 与 framing，落在「人物和背景分开了吗」", lab.project.flow.currentStep == "layers",
              "当前 \(lab.project.flow.currentStep)；步骤条 \(lab.stepBar.map(\.id))")
        snapshotUI(lab, "01-layers-开场")
        var clicks = 0
        while lab.project.flow.currentStep != "finish" && clicks < 12 { lab.next(); clicks += 1 }
        check("只点下一步到配方页 ≤6 次", lab.project.flow.currentStep == "finish" && clicks <= 6, "点了 \(clicks) 次")
        check("默认路径有氛围在动", !lab.project.atmosphere.isEmpty, "氛围 \(lab.project.atmosphere.map(\.kind.rawValue))")
        check("默认路径不让用户干活：会动的地方为空也不出错", lab.project.materials.isEmpty && lab.scene != nil)
        check("feel 默认按能量（低 → 安静）", lab.project.feel == .calm, "\(lab.project.feel)")
        check("景深默认按空间感（open → 明显）", lab.project.parallaxChoice == .strong, "\(lab.project.parallaxChoice)")
        print("      配方：\(lab.recipe.map(\.text))")
        snapshotUI(lab, "02-finish-配方页")
        await snapshotScene(lab, "02-finish-预览")
    }

    /// 点湖面 → 选中 + 猜「水面」+ 预览动；大选区提示；布料固定端
    private static func testRegions(_ path: String, _ meta: WallpaperMetadata) async {
        let lab = await started(path, meta)
        toRegions(lab, whole: true)              // 本用例测背景上的区域（含斗篷当布料），先不分人物
        check("进入 regions 自动开始点选任务", lab.guide?.id == "markMaterial" && lab.coach != nil, lab.coach?.text ?? "无气泡")
        // 小溪（画面右下）：水彩画面对比低，魔棒点一下只选中一小块 → 教练提示「选得有点少」
        var actions = 0
        lab.regionInput(CGPoint(x: 0.62, y: 0.84), ended: true); actions += 1
        let tapCoverage = lab.regionCoverage
        print(String(format: "      魔棒点一下覆盖 %.2f%%；气泡：%@", tapCoverage * 100, lab.coach?.text ?? "无"))
        lab.regionInput(CGPoint(x: 0.66, y: 0.80), ended: true); actions += 1
        print(String(format: "      再点一下覆盖 %.2f%%；工具 %@；气泡：%@", lab.regionCoverage * 100, lab.regionTool.rawValue, lab.coach?.text ?? "无"))
        if lab.regionTool != .brush { lab.regionTool = .brush }      // 用户自己换（或已被自动换）
        // 沿小溪刷一笔
        let stroke: [CGPoint] = [CGPoint(x: 0.55, y: 0.72), CGPoint(x: 0.6, y: 0.76), CGPoint(x: 0.656, y: 0.80), CGPoint(x: 0.71, y: 0.84),
                                 CGPoint(x: 0.758, y: 0.875), CGPoint(x: 0.80, y: 0.90), CGPoint(x: 0.852, y: 0.93), CGPoint(x: 0.91, y: 0.95),
                                 CGPoint(x: 0.969, y: 0.965)]
        for (i, p) in stroke.enumerated() { lab.regionInput(p, ended: i == stroke.count - 1) }
        actions += 1
        let coverage = lab.regionCoverage
        check("刷一笔选中小溪", coverage > 0.01 && coverage < 0.5, String(format: "覆盖 %.1f%%", coverage * 100))
        if let stats = lab.debugRegionStats {
            print(String(format: "      选区统计：色相 %.0f° 饱和 %.2f 亮度 %.2f 周边亮度 %.2f 重心y %.2f", stats.hue, stats.saturation, stats.luma, stats.surroundLuma, stats.centerY))
        }
        check("本地猜材质 = 水面", lab.guide?.guessed == .water, "猜的是 \(lab.guide?.guessed?.rawValue ?? "nil")")
        check("预览立刻按猜的材质动起来（草稿进场景）", lab.scene?.materialShaders.isEmpty == false)
        snapshotUI(lab, "03-regions-刷了小溪")
        if lab.guide?.guessed != .water { lab.pickMaterial(.water); actions += 1 }   // 猜错时用户点一下按钮
        lab.finishMaterialGuide(); actions += 1
        check("一处区域 ≤5 次操作完成（含魔棒试错）", lab.project.materials.count == 1 && lab.project.materials[0].material == .water && actions <= 5,
              "\(actions) 次；\(lab.project.materials.map(\.material.rawValue))")

        // 树冠：刷一笔 → 应猜为树叶（确认新的「浅色水」规则没误伤）
        lab.beginMaterialGuide()
        lab.regionTool = .brush
        for (i, p) in [CGPoint(x: 0.72, y: 0.12), CGPoint(x: 0.8, y: 0.1), CGPoint(x: 0.88, y: 0.14), CGPoint(x: 0.84, y: 0.22)].enumerated() {
            lab.regionInput(p, ended: i == 3)
        }
        check("刷树冠 → 猜为树叶", lab.guide?.guessed == .foliage, "猜的是 \(lab.guide?.guessed?.rawValue ?? "nil")")
        lab.cancelGuideKeepingList()

        // 大片草地 → 树叶 → 覆盖过大提示
        lab.beginMaterialGuide()
        lab.regionTool = .box
        lab.regionBox(CGRect(x: 0, y: 0.35, width: 1, height: 0.65))
        lab.pickMaterial(.foliage)
        check("选区过大出现「选得有点多」提示", lab.coach?.tone == .warn && (lab.coach?.text.contains("选得有点多") ?? false),
              lab.coach?.text ?? "无")
        lab.cancelGuideKeepingList()

        // 斗篷 → 布料 → 点固定端
        lab.beginMaterialGuide()
        lab.regionTool = .wand
        lab.regionInput(CGPoint(x: 0.295, y: 0.74), ended: true)
        lab.pickMaterial(.cloth)
        lab.finishMaterialGuide()
        check("选布料后自动进入「点固定的一头」", lab.guide?.phase == .anchor, lab.coach?.text ?? "")
        lab.regionInput(CGPoint(x: 0.295, y: 0.66), ended: true)
        let cloth = lab.project.materials.first { $0.material == .cloth }
        check("布料带用户锚点提交", cloth?.anchor != nil, cloth?.anchor.map { "锚点 (\($0.x), \($0.y))" } ?? "无锚点")
        await snapshotScene(lab, "04-regions-水面+布料-预览")
    }

    /// feel 切档不重建场景、≤300ms；20 次修改 + 20 次撤销回到初始
    private static func testFeelUniformAndUndo(_ path: String, _ meta: WallpaperMetadata) async {
        let lab = await started(path, meta)
        toRegions(lab, whole: true)
        lab.regionTool = .brush
        for (i, p) in [CGPoint(x: 0.6, y: 0.76), CGPoint(x: 0.7, y: 0.84), CGPoint(x: 0.8, y: 0.9)].enumerated() {
            lab.regionInput(p, ended: i == 2)
        }
        lab.pickMaterial(.water)
        lab.finishMaterialGuide()
        lab.next()                                         // → feel（AI 默认已套）
        let token = lab.sceneToken
        let t0 = Date()
        for option in ["lively", "natural", "calm"] {
            if let o = lab.currentStep?.questions?.first?.options.first(where: { $0.id == option }) {
                lab.choose(step: "feel", question: "tempo", option: o)
            }
        }
        let ms = Date().timeIntervalSince(t0) * 1000 / 3
        check("feel 切档不重建场景", lab.sceneToken == token)
        check("feel 切档每次 ≤300ms", ms <= 300, String(format: "%.1f ms/次", ms))
        let water = lab.project.materials.first
        check("安静档写入水面强度 = presets.feel.calm", abs((water?.strength ?? 0) - (lab.presets.feel["calm"]?.materialStrength ?? -1)) < 1e-9,
              "\(water?.strength ?? -1)")

        var initial = lab.project
        let feel = lab.currentStep!.questions!
        for i in 0..<20 {
            let q = feel[i % 2]
            lab.choose(step: "feel", question: q.id, option: q.options[(i + 1) % q.options.count])
        }
        for _ in 0..<20 { lab.undo() }
        var after = lab.project
        initial.flow.reached = []; after.flow.reached = []
        initial.flow.currentStep = ""; after.flow.currentStep = ""
        check("20 次修改后撤销 20 次，工程逐字段相等（含 flow.answers）", initial == after)
    }

    /// 回到 feel 改档：AI 默认的氛围重算，用户拖过的保留
    private static func testAtmosphereUserTuned(_ path: String, _ meta: WallpaperMetadata) async {
        let lab = await started(path, meta)
        lab.goTo("atmosphere")
        let recs = lab.atmosphereRecommendations
        for kind in recs where !lab.project.atmosphere.contains(where: { $0.kind == kind }) { lab.toggleAtmosphere(kind) }
        guard lab.project.atmosphere.count >= 2 else { check("氛围推荐至少 2 条", false, "\(recs)"); return }
        let dragged = lab.project.atmosphere[0]
        var moved = dragged.region; moved.y = 0.5
        lab.liveMoveAtmosphere(dragged.id, region: moved)
        lab.endAtmosphereDrag(dragged.id)
        let other = lab.project.atmosphere[1]
        lab.goTo("feel")
        let target = lab.project.feel == .lively ? "calm" : "lively"
        if let o = lab.currentStep?.questions?.first?.options.first(where: { $0.id == target }) {
            lab.choose(step: "feel", question: "tempo", option: o)
        }
        let d = lab.project.atmosphere.first { $0.id == dragged.id }
        let o = lab.project.atmosphere.first { $0.id == other.id }
        check("用户拖过的氛围位置与浓度保留", d?.region == moved && d?.density == dragged.density)
        check("AI 默认的氛围按新档位重算", o?.density != other.density, "\(other.density) → \(o?.density ?? -1)")
    }

    /// 非 16:9：出现取景框，框为 16:9，拖动后桌面取景与框一致
    private static func testFraming(_ path: String, _ meta: WallpaperMetadata) async {
        let lab = await started(path, meta)
        check("非 16:9 图出现取景步骤", lab.project.flow.currentStep == "framing", "当前 \(lab.project.flow.currentStep)")
        let px = lab.imagePixelSize
        if let f = lab.draftFrame {
            let ratio = (f.width * px.width) / (f.height * px.height)
            check("取景框为 16:9", abs(ratio - 16.0 / 9) < 0.01, String(format: "%.3f", ratio))
            var moved = f; moved.y = 1 - f.height        // 贴到最下
            lab.updateDraftFrame(moved)
            lab.commitDraftFrame()
            let canvas = CGRect(x: 0, y: 0, width: 1600, height: 900)
            let img = lab.imageFrame(in: canvas)
            let frameInCanvas = CGRect(x: img.minX + moved.x * img.width, y: img.minY + moved.y * img.height,
                                       width: moved.width * img.width, height: moved.height * img.height)
            check("拖动后预览取景 = 框（框铺满画布）", abs(frameInCanvas.minX) < 1 && abs(frameInCanvas.minY) < 1
                  && abs(frameInCanvas.width - 1600) < 1 && abs(frameInCanvas.height - 900) < 1, "\(frameInCanvas)")
            check("取景答案记为用户", lab.answerSource("framing") == .user)
            check("图本身小、框已最大时不提示「框有点小」", !(lab.coach?.text.contains("框有点小") ?? false), lab.coach?.text ?? "无")
        } else {
            check("取景框存在", false)
        }
        snapshotUI(lab, "05-framing")
        lab.next()
        await snapshotScene(lab, "05-framing-之后预览", seconds: 0.5)
    }

    /// 磁盘配置可调；坏引用回退包内版本
    private static func testConfigOverrideAndFallback(presetsURL: URL, flowURL: URL) {
        let presetsData = try? Data(contentsOf: presetsURL), flowData = try? Data(contentsOf: flowURL)
        defer { try? presetsData?.write(to: presetsURL); try? flowData?.write(to: flowURL) }
        if var json = (try? JSONSerialization.jsonObject(with: Data(contentsOf: presetsURL))) as? [String: Any],
           var feel = json["feel"] as? [String: Any], var calm = feel["calm"] as? [String: Any] {
            calm["materialStrength"] = 0.2
            feel["calm"] = calm; json["feel"] = feel
            try? JSONSerialization.data(withJSONObject: json).write(to: presetsURL)
            let c = LabFlowConfig.load()
            check("改磁盘 lab-presets 立即生效（重新加载）", c.source == "disk" && c.presets.feel["calm"]?.materialStrength == 0.2,
                  "source=\(c.source) calm=\(c.presets.feel["calm"]?.materialStrength ?? -1)")
        }
        if let text = try? String(contentsOf: flowURL, encoding: .utf8) {
            try? text.replacingOccurrences(of: "\"check\": \"coverageTooBig\"", with: "\"check\": \"noSuchCheck\"")
                .write(to: flowURL, atomically: true, encoding: .utf8)
            let c = LabFlowConfig.load()
            check("引用不存在的 check：不崩溃，回退包内版本", c.source == "bundle", "source=\(c.source)")
        }
    }

    /// v5 工程：内容不丢，进配方页
    private static func testV5Decode() {
        var p = LabProject()
        p.background = .image(path: "/tmp/x.jpg")
        p.materials = [MaterialEffect(material: .water)]
        p.atmosphere = [AtmosphereEffect(kind: .fog)]
        guard var json = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(p))) as? [String: Any] else { return }
        json["version"] = 5
        for k in ["originalImagePath", "framing", "feel", "wind", "parallaxChoice", "flow"] { json.removeValue(forKey: k) }
        if var mats = json["materials"] as? [[String: Any]] {
            for i in mats.indices { mats[i].removeValue(forKey: "anchor"); mats[i].removeValue(forKey: "userTuned") }
            json["materials"] = mats
        }
        if var atm = json["atmosphere"] as? [[String: Any]] {
            for i in atm.indices { atm[i].removeValue(forKey: "userTuned") }
            json["atmosphere"] = atm
        }
        let decoded = (try? JSONSerialization.data(withJSONObject: json)).flatMap(LabStore.decode)
        check("v5 工程解码：内容不丢、进配方页", decoded?.materials.count == 1 && decoded?.atmosphere.count == 1
              && decoded?.flow.currentStep == "finish" && decoded?.version == 6)
    }

    // MARK: - M2 人物

    /// 全身动漫人物：自动分层 + Vision 骨骼 + 呼吸变形；选区碰到人物自动减掉；投影；撤销分层
    private static func testPersonLayer(_ path: String, _ meta: WallpaperMetadata) async {
        let lab = await started(path, meta)
        guard let person = lab.project.person else { check("人物图自动分层（AI 默认「对」）", false, "person = nil，\(lab.splitError ?? "")"); return }
        check("人物图自动分层（AI 默认「对」）", lab.answerSource("layers") == .ai, String(format: "置信度 %.2f", person.maskConfidence))
        let r = person.rect
        check("人物裁切框落在小红帽上", r.x < 0.27 && r.x + r.width > 0.33 && r.y < 0.62 && r.y + r.height > 0.86,
              String(format: "x %.2f–%.2f y %.2f–%.2f", r.x, r.x + r.width, r.y, r.y + r.height))
        check("背景换成补洞图、原图保留", lab.project.background.imagePath == person.filledBackgroundPath && lab.project.originalImagePath == path)
        check("全身图 Vision 自动绑骨", person.rigSource == .vision && (person.rig?.count ?? 0) == 4, "\(person.rigSource)")
        check("场景里有人物图层且骨骼生效", lab.scene?.debugPerson?.hasPuppet == true, "\(String(describing: lab.scene?.debugPerson))")
        let g0 = lab.scene?.debugPersonWarp(at: 0), g3 = lab.scene?.debugPersonWarp(at: 3)
        var moved: Float = 0
        if let g0, let g3 {
            for i in 0..<min(g0.vertexCount, g3.vertexCount) { moved = max(moved, simd_distance(g0.destPosition(at: i), g3.destPosition(at: i))) }
        }
        check("呼吸：网格随时间变化且幅度很小（只转不移）", moved > 0.0005 && moved < 0.05, String(format: "最大位移 %.4f（裁切图归一化）", moved))
        snapshotUI(lab, "06-layers-人物描边")
        await snapshotScene(lab, "06-person-预览")

        lab.goTo("regions")
        lab.regionTool = .wand
        lab.regionInput(CGPoint(x: 0.295, y: 0.74), ended: true)   // 点在斗篷上
        check("选区碰到人物 → 自动去掉人物部分并提示", lab.coach?.text.contains("碰到人物") ?? false, lab.coach?.text ?? "无")
        lab.cancelGuideKeepingList()

        lab.goTo("person")
        let before = lab.scene?.debugPerson?.spriteCount ?? 0
        lab.toggleBehavior(.shadow)
        check("开投影 → 多一张投影贴图", (lab.scene?.debugPerson?.spriteCount ?? 0) == before + 1)
        check("层深度来自配置（人物 = 1.6 ÷ 2.4）", abs(Double(LabScene.slotDepths[.person] ?? 0) - 1.6 / 2.4) < 0.01)
        check("免费项不花钱", (lab.project.person?.spentYuan ?? -1) == 0)

        lab.goTo("layers")
        choose(lab, "whole")
        check("改成「不分开」→ 背景回到原图", lab.project.person == nil && lab.project.background.imagePath == path)
        lab.undo()
        check("撤销 → 人物层回来", lab.project.person != nil)
    }

    /// 半身图：Vision 找不到腰 → 整体轻摆降级；用户点 4 下（点到人外有提示）→ 骨骼生效
    private static func testHalfBodyRig(_ path: String) async {
        let lab = await started(path, nil)
        guard lab.project.person != nil else { check("半身图自动分层", false, lab.splitError ?? ""); return }
        check("半身图 Vision 骨骼校验不过 → 不绑骨（降级）", lab.project.person?.rigSource == RigSource.none, "\(lab.project.person?.rigSource ?? .none)")
        let c = lab.scene?.debugPerson?.container
        _ = lab.scene?.debugPersonWarp(at: 0); let a0 = c?.zRotation ?? 0
        _ = lab.scene?.debugPersonWarp(at: 3); let a3 = c?.zRotation ?? 0
        check("降级：整体轻摆在动", abs(a3 - a0) > 0.0001, String(format: "%.5f → %.5f rad", a0, a3))
        lab.goTo("person")
        check("呼吸条目下出现「点 4 下标出身体」", lab.needsRigHelp)
        lab.beginRigGuide()
        guard let p = lab.project.person else { return }
        lab.regionInput(CGPoint(x: 0.95, y: 0.1), ended: true)       // 点到人物外
        check("点到人物外 → 提示重点", (lab.coach?.text.contains("不在人物身上") ?? false) && lab.guide?.taps.isEmpty == true, lab.coach?.text ?? "无")
        // 依次点：头顶、下巴、胸口、腰（取人物遮罩中轴上的点）
        let r = p.rect
        let mask = RegionMask(png: p.maskPNG, aspect: lab.imageAspect)
        func onBody(_ fy: Double) -> CGPoint {
            let y = r.y + r.height * fy
            var xs: [Double] = []
            if let m = mask { for i in 0..<200 { let x = r.x + r.width * Double(i) / 200
                if m.distanceToRegion(from: CGPoint(x: x, y: y)) == 0 { xs.append(x) } } }
            return CGPoint(x: xs.isEmpty ? r.x + r.width / 2 : (xs.first! + xs.last!) / 2, y: y)
        }
        for fy in [0.08, 0.3, 0.45, 0.8] { lab.regionInput(onBody(fy), ended: true) }
        check("点完 4 下 → 骨骼生效", lab.project.person?.rigSource == .userTaps && lab.scene?.debugPerson?.hasPuppet == true,
              lab.coach?.text ?? "")
        await snapshotScene(lab, "07-半身-手标骨骼-预览")
    }

    /// 眨眼：确认前不扣费；生成失败不扣费；成功扣一次；预算闸门
    private static func testBlinkAndBudget(_ path: String, _ meta: WallpaperMetadata) async {
        let lab = await started(path, meta)
        guard let person = lab.project.person, let rig = person.rig else { check("眨眼用例需要人物 + 骨骼", false); return }
        lab.goTo("person")
        lab.toggleBehavior(.blink)
        check("点眨眼先弹确认、不扣费", lab.pendingPaid == .blink && person.spentYuan == 0)
        // 失败
        BlinkService.editOverride = { _ in throw URLError(.timedOut) }
        lab.confirmPaid()
        for _ in 0..<100 where lab.paidInProgress != nil { try? await Task.sleep(for: .milliseconds(50)) }
        check("生成失败：不扣费、提示可重试", (lab.project.person?.spentYuan ?? -1) == 0 && (lab.toast?.contains("没有扣费") ?? false), lab.toast ?? "无")
        // 成功：模拟闭眼图 = 原图上在双眼位置画两道深色
        let mockURL = outDir.appendingPathComponent("mock-closed.png")
        if let img = NSImage(contentsOfFile: path), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let W = CGFloat(cg.width), H = CGFloat(cg.height)
            let chin = rig[2], top = rig[3]
            let faceH = abs(chin.y - top.y) * H
            let eyeY = (chin.y + (top.y - chin.y) * 0.45) * H, midX = (chin.x + top.x) / 2 * W
            let rep = NSBitmapImageRep(cgImage: cg)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor(white: 0.1, alpha: 1).setFill()
            for dx in [-0.25, 0.25] {     // 闭眼线：约脸高 30% × 8%（缩到 1024 宽比对后仍有几十个像素）
                NSBezierPath(ovalIn: CGRect(x: midX + dx * faceH - faceH * 0.15, y: H - eyeY - faceH * 0.04,
                                            width: faceH * 0.3, height: faceH * 0.08)).fill()
            }
            NSGraphicsContext.restoreGraphicsState()
            try? rep.representation(using: .png, properties: [:])?.write(to: mockURL)
        }
        BlinkService.editOverride = { _ in mockURL.path }
        lab.toggleBehavior(.blink)
        lab.confirmPaid()
        for _ in 0..<100 where lab.paidInProgress != nil { try? await Task.sleep(for: .milliseconds(50)) }
        BlinkService.editOverride = nil
        let spent = lab.project.person?.spentYuan ?? -1
        check("生成成功：扣一次费、有眼皮层", abs(spent - (lab.behaviorCost(.blink) ?? 0.13)) < 1e-9 && lab.project.person?.blinkLayerPath != nil,
              String(format: "已花 ¥%.2f；%@", spent, lab.toast ?? ""))
        check("场景里有眼皮层", lab.scene?.debugPerson?.hasEyelid == true)
        let r = LabScene.personRhythm
        let closedFrames = stride(from: 0.0, to: 30, by: 0.05).filter { LabScene.blinkAlpha($0, rhythm: r, seed: 7) > 0.5 }.count
        check("30 秒里眨眼约 3 次（每次 0.33s）", closedFrames >= 9 && closedFrames <= 30, "\(closedFrames) 帧闭眼（50ms/帧）")
        lab.toggleBehavior(.blink); lab.toggleBehavior(.blink)
        check("已生成的眨眼再开关不再收费", abs((lab.project.person?.spentYuan ?? 0) - spent) < 1e-9 && lab.pendingPaid == nil)
        // 预算闸门：把花费推到 1.95（≥ 上限 − 一次眨眼）
        guard let lidPath = lab.project.person?.blinkLayerPath else { check("预算闸门（前置：眨眼已生成）", false); return }
        lab.dispatch([.setBlinkLayer(path: lidPath, costYuan: 1.95 - spent)])
        check("花费到上限附近 → 付费项被闸门挡住", !lab.withinBudget(.blink), String(format: "已花 ¥%.2f", lab.project.person?.spentYuan ?? 0))
        check("生成页「动态预备」约束可读", lab.animationFriendlyPrompt?.isEmpty == false)
        snapshotUI(lab, "08-person-卡片")
        await snapshotScene(lab, "08-person-眨眼-预览", seconds: 2.2)
    }

    /// 真实改图生成眼皮层：核对计费、产物，并输出睁眼 / 闭眼对比图
    private static func testBlinkLive(_ path: String, _ meta: WallpaperMetadata) async {
        let lab = await started(path, meta)
        guard let person = lab.project.person else { check("人物分层", false, lab.splitError ?? ""); return }
        lab.goTo("person")
        // 复用上一次真实改图的闭眼图（不再花钱）：AIWALLPAPER_BLINK_REPLAY=<闭眼图路径>
        if let replay = ProcessInfo.processInfo.environment["AIWALLPAPER_BLINK_REPLAY"] {
            BlinkService.editOverride = { _ in replay }
            print("      复用已生成的闭眼图（不调用接口）：\(replay)")
        }
        lab.toggleBehavior(.blink)
        let t0 = Date()
        lab.confirmPaid()
        for _ in 0..<1800 where lab.paidInProgress != nil { try? await Task.sleep(for: .milliseconds(100)) }
        let secs = Date().timeIntervalSince(t0)
        let spent = lab.project.person?.spentYuan ?? 0
        let usd = BlinkService.lastEdit?.costUSD
        check("真实改图生成眼皮层", lab.project.person?.blinkLayerPath != nil,
              String(format: "%.1fs；%@", secs, lab.toast ?? ""))
        print(String(format: "      计入 ¥%.2f；接口实际成本 %@；闭眼图 %@", spent,
                     usd.map { String(format: "$%.4f", $0) } ?? "未返回", BlinkService.lastEdit?.path ?? "无"))
        guard let lidPath = lab.project.person?.blinkLayerPath,
              let body = NSImage(contentsOfFile: person.cutoutPath)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let lid = NSImage(contentsOfFile: lidPath)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        // 头部放大对比：左 = 睁眼（人物层），右 = 闭眼（人物层 + 眼皮层）
        let w = body.width, h = Int(Double(body.height) * 0.5)
        let headRect = CGRect(x: 0, y: body.height - h, width: w, height: h)      // CG 原点左下：上半部
        guard let ctx = CGContext(data: nil, width: w * 2, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.setFillColor(NSColor(white: 0.85, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w * 2, height: h))
        for (i, layers) in [[body], [body, lid]].enumerated() {
            for img in layers {
                ctx.draw(img, in: CGRect(x: i * w, y: -(body.height - h), width: w, height: body.height))
            }
        }
        _ = headRect
        if let cg = ctx.makeImage() {
            try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?
                .write(to: outDir.appendingPathComponent("09-眨眼-真实-睁闭对比.png"))
        }
        if let closed = BlinkService.lastEdit?.path {
            try? FileManager.default.copyItem(atPath: closed, toPath: outDir.appendingPathComponent("09-眨眼-真实-闭眼整图.\((closed as NSString).pathExtension)").path)
        }
        try? FileManager.default.copyItem(atPath: lidPath, toPath: outDir.appendingPathComponent("09-眨眼-真实-眼皮层.png").path)
    }

    // MARK: - M3

    /// 人物遮罩中轴上第 fy 高度的点（原图归一化）
    private static func bodyPoint(_ lab: LabController, _ fy: Double, dx: Double = 0) -> CGPoint? {
        guard let p = lab.project.person, let m = RegionMask(png: p.maskPNG, aspect: lab.imageAspect) else { return nil }
        let r = p.rect
        let y = r.y + r.height * fy
        var xs: [Double] = []
        let py = min(m.height - 1, max(0, Int(y * Double(m.height))))
        for i in 0..<200 { let x = r.x + r.width * Double(i) / 200
            let px = min(m.width - 1, max(0, Int(x * Double(m.width))))
            if m.pixels[py * m.width + px] > 0 { xs.append(x) } }
        guard let a = xs.first, let b = xs.last else { return nil }
        return CGPoint(x: (a + b) / 2 + (b - a) / 2 * dx, y: y)
    }

    /// 刷一缕头发 + 点发根；刷到人物外有提示；点饰品 + 挂点；相位错开
    private static func testHairAccessory(_ path: String) async {
        let lab = await started(path, nil)
        guard lab.project.person != nil else { check("头发用例需要人物", false); return }
        lab.goTo("person")
        lab.beginHairGuide()
        check("开始刷头发任务", lab.guide?.id == "brushHair" && lab.regionTool == .brush, lab.coach?.text ?? "")
        // 先刷到人物外（画面最左上角）→ 提示
        lab.regionInput(CGPoint(x: 0.02, y: 0.05), ended: true)
        check("刷到人物外 → 提示用橡皮擦掉", lab.coach?.text.contains("人物外面") ?? false, lab.coach?.text ?? "无")
        lab.regionTool = .erase
        lab.regionInput(CGPoint(x: 0.02, y: 0.05), ended: true)
        lab.regionTool = .brush
        // 沿头部一侧刷一笔（人物上部 10%–30% 高度、偏右）
        let stroke = [0.10, 0.15, 0.2, 0.25, 0.3].compactMap { bodyPoint(lab, $0, dx: 0.6) }
        for (i, p) in stroke.enumerated() { lab.regionInput(p, ended: i == stroke.count - 1) }
        lab.finishHairStroke()
        check("刷好后进入「点发根」", lab.guide?.phase == .anchor, lab.coach?.text ?? "")
        lab.regionInput(CGPoint(x: 0.99, y: 0.99), ended: true)          // 离这缕头发很远
        check("发根点太远 → 提示", lab.coach?.text.contains("根部") ?? false, lab.coach?.text ?? "无")
        if let root = stroke.first { lab.regionInput(root, ended: true) }
        let zones = lab.project.person?.hairZones ?? []
        check("头发分区 + 发根已保存", zones.count == 1 && lab.project.person?.behaviors.contains(.hair) == true)
        if let t = zones.first?.timing {
            check("头发起播相位落在 0.80–0.91（对标 Elisa）", t.phase >= 0.8 && t.phase <= 0.91, String(format: "phase %.3f speed %.3f", t.phase, t.speed))
        }
        // 饰品：点人物外 → 提示；点人物上两下 → 保存
        lab.beginAccessoryGuide()
        lab.regionInput(CGPoint(x: 0.02, y: 0.05), ended: true)
        check("饰品点到人物外 → 提示", (lab.coach?.text.contains("不在人物身上") ?? false) && lab.guide?.taps.isEmpty == true, lab.coach?.text ?? "无")
        if let tip = bodyPoint(lab, 0.35, dx: 0.5), let pivot = bodyPoint(lab, 0.3, dx: 0.5) {
            lab.regionInput(tip, ended: true)
            lab.regionInput(pivot, ended: true)
        }
        let pins = lab.project.person?.accessories ?? []
        check("饰品 + 挂点已保存", pins.count == 1 && lab.project.person?.behaviors.contains(.accessory) == true)
        if let a = pins.first?.timing, let b = zones.first?.timing {
            check("不同部件相位不同（不同步）", abs(a.phase - b.phase) > 0.005 || abs(a.speed - b.speed) > 0.001,
                  String(format: "头发 %.3f/%.3f · 饰品 %.3f/%.3f", b.phase, b.speed, a.phase, a.speed))
        }
        lab.undo()
        check("撤销 → 饰品去掉", lab.project.person?.accessories.isEmpty == true)
        snapshotUI(lab, "10-person-头发饰品")
    }

    /// 头发 / 饰品 / 眼神真的在动：关掉呼吸，比较两个时刻的渲染帧；背景不动。并导出 GIF 供目测
    private static func testPartsAnimation(_ path: String) async {
        let lab = await started(path, nil)
        guard lab.project.person != nil else { check("细件动画用例需要人物", false); return }
        lab.goTo("person")
        if lab.project.person?.behaviors.contains(.breathe) == true { lab.toggleBehavior(.breathe) }   // 排除整体摆动
        // 头发：人物上部偏右刷一缕
        lab.beginHairGuide()
        let stroke = [0.08, 0.14, 0.2, 0.26, 0.32].compactMap { bodyPoint(lab, $0, dx: 0.7) }
        for (i, p) in stroke.enumerated() { lab.regionInput(p, ended: i == stroke.count - 1) }
        lab.finishHairStroke()
        if let root = stroke.first { lab.regionInput(root, ended: true) }
        // 饰品：人物中部偏左，挂点在上
        lab.beginAccessoryGuide()
        if let tip = bodyPoint(lab, 0.45, dx: -0.5), let pivot = bodyPoint(lab, 0.38, dx: -0.5) {
            lab.regionInput(tip, ended: true); lab.regionInput(pivot, ended: true)
        }
        // 眼睛：先点太远 → 提示；再点两下
        lab.toggleBehavior(.eyes)
        check("勾眼神灵动 → 进入「点两下眼睛」", lab.guide?.id == "markEyes", lab.coach?.text ?? "")
        let le = bodyPoint(lab, 0.12, dx: -0.15), re = bodyPoint(lab, 0.12, dx: 0.15), far = bodyPoint(lab, 0.85, dx: 0.95)
        if let le { lab.regionInput(le, ended: true) }
        if let far { lab.regionInput(far, ended: true) }
        check("两眼点得太远 → 提示", lab.coach?.text.contains("隔得有点远") ?? false, lab.coach?.text ?? "无")
        if let re { lab.regionInput(re, ended: true) }
        let person = lab.project.person
        check("头发、饰品、眼睛都标好", (person?.hairZones.count ?? 0) == 1 && (person?.accessories.count ?? 0) == 1
              && (person?.eyeCenters.count ?? 0) == 2 && person?.behaviors.contains(.eyes) == true)
        guard let scene = lab.scene, let parts = scene.debugParts else { check("人物挂上细件着色器", false); return }
        check("人物挂上细件着色器（WE-DERIVED）", true)

        // 渲染两帧比较
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 960, height: 540))
        view.presentScene(scene)
        scene.update(1000)
        func frame(_ t: Double) -> (CGImage, [UInt8])? {
            for _ in 0..<120 { scene.update(1000 + t) }      // 视差是逐帧平滑跟随，先收敛到位（同一时刻反复更新，动画不前进）
            guard let cg = view.texture(from: scene)?.cgImage() else { return nil }
            let w = cg.width, h = cg.height
            var buf = [UInt8](repeating: 0, count: w * h * 4)
            guard let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return (cg, buf)
        }
        guard let (cgA, a) = frame(0.5), let (_, b) = frame(1.6) else { check("离屏渲染", false); return }
        let W = cgA.width, H = cgA.height
        let imgFrame = lab.imageFrame(in: CGRect(x: 0, y: 0, width: W, height: H))
        func meanDiff(_ box: CGRect) -> Double {
            let x0 = max(0, Int(imgFrame.minX + box.minX * imgFrame.width)), x1 = min(W, Int(imgFrame.minX + box.maxX * imgFrame.width))
            let y0 = max(0, Int(imgFrame.minY + box.minY * imgFrame.height)), y1 = min(H, Int(imgFrame.minY + box.maxY * imgFrame.height))
            guard x1 > x0, y1 > y0 else { return 0 }
            var sum = 0.0
            for y in y0..<y1 { for x in x0..<x1 { let i = (y * W + x) * 4
                sum += Double(abs(Int(a[i]) - Int(b[i])) + abs(Int(a[i + 1]) - Int(b[i + 1])) + abs(Int(a[i + 2]) - Int(b[i + 2]))) / 3 } }
            return sum / Double((x1 - x0) * (y1 - y0))
        }
        let aspect = lab.imageAspect
        let hairBox = person?.hairZones.first.flatMap { RegionMask(png: $0.maskPNG, aspect: aspect)?.boundingBox() } ?? .zero
        let accBox: CGRect = {
            guard let pin = person?.accessories.first else { return .zero }
            if let png = pin.maskPNG, let b = RegionMask(png: png, aspect: aspect)?.boundingBox() { return b }
            return CGRect(x: min(pin.tip.x, pin.pivot.x) - 0.02, y: min(pin.tip.y, pin.pivot.y) - 0.02,
                          width: abs(pin.tip.x - pin.pivot.x) + 0.04, height: abs(pin.tip.y - pin.pivot.y) + 0.04)
        }()
        let bg = CGRect(x: 0.85, y: 0.05, width: 0.1, height: 0.1)           // 右上角天空，远离人物
        let dHair = meanDiff(hairBox), dAcc = meanDiff(accBox), dBg = meanDiff(bg)
        check("头发区在动", dHair > 0.3, String(format: "平均像素差 %.2f", dHair))
        check("饰品区在动", dAcc > 0.1, String(format: "平均像素差 %.2f", dAcc))
        check("背景不动", dBg < 0.05, String(format: "平均像素差 %.3f", dBg))
        parts.update(0.5); let i0 = parts.shader.uniformNamed("u_iris")?.vectorFloat2Value ?? .zero
        parts.update(4.0); let i1 = parts.shader.uniformNamed("u_iris")?.vectorFloat2Value ?? .zero
        check("眼神：虹膜偏移随时间变化（扫视）", simd_distance(i0, i1) > 1e-5, "\(i0) → \(i1)")

        // GIF：人物局部 4 秒 24 帧
        if let pr = person?.rect {
            let crop = CGRect(x: imgFrame.minX + pr.x * imgFrame.width, y: imgFrame.minY + pr.y * imgFrame.height,
                              width: pr.width * imgFrame.width, height: pr.height * imgFrame.height).integral
            let url = outDir.appendingPathComponent("11-头发饰品眼神.gif") as CFURL
            if let dest = CGImageDestinationCreateWithURL(url, UTType.gif.identifier as CFString, 24, nil) {
                CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
                for k in 0..<24 {
                    guard let (cg, _) = frame(Double(k) / 6), let part = cg.cropping(to: crop) else { continue }
                    CGImageDestinationAddImage(dest, part, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / 6]] as CFDictionary)
                }
                CGImageDestinationFinalize(dest)
            }
        }
    }

    // MARK: - M4 对话

    /// 准备一个有水面、有雾、有人物的工程
    private static func chatReadyLab(_ path: String, _ meta: WallpaperMetadata) async -> LabController {
        let lab = await started(path, meta)
        lab.goTo("regions")
        lab.regionTool = .brush
        for (i, p) in [CGPoint(x: 0.6, y: 0.76), CGPoint(x: 0.7, y: 0.84), CGPoint(x: 0.8, y: 0.9)].enumerated() { lab.regionInput(p, ended: i == 2) }
        lab.pickMaterial(.water)
        lab.finishMaterialGuide()
        lab.dispatch([.addAtmosphere(.fog)])
        return lab
    }

    private static func say(_ lab: LabController, _ text: String, modelOutput: Any?) async {
        if let out = modelOutput {
            if JSONSerialization.isValidJSONObject(out),          // 裸字符串直接序列化会抛 ObjC 异常
               let data = try? JSONSerialization.data(withJSONObject: out), let json = String(data: data, encoding: .utf8) {
                LabChatService.replyOverride = { _ in json }
            } else if let raw = out as? String {
                LabChatService.replyOverride = { _ in raw }
            }
        }
        lab.sendChat(text)
        for _ in 0..<100 where lab.isChatting { try? await Task.sleep(for: .milliseconds(20)) }
    }

    private static func same(_ a: LabProject, _ b: LabProject) -> Bool {
        var x = a, y = b
        x.flow.currentStep = ""; y.flow.currentStep = ""; x.flow.reached = []; y.flow.reached = []
        return x == y
    }

    private static func testChat(_ path: String, _ meta: WallpaperMetadata) async {
        let lab = await chatReadyLab(path, meta)
        let examples = (lab.config.chatRaw["examples"] as? [[String: Any]]) ?? []
        func output(_ user: String) -> Any? { examples.first { ($0["user"] as? String) == user }?["output"] }
        check("对话示例共 8 条（M5 加「水流反了」）", examples.count == 8, "\(examples.count)")

        await say(lab, "水再慢一点", modelOutput: output("水再慢一点"))
        let water = lab.project.materials.first { $0.material == .water }
        check("「水再慢一点」→ 水面速度倍率下降", (water?.speedScale ?? 1) < 1, String(format: "%.2f", water?.speedScale ?? -1))

        let beforeAtm = lab.project.atmosphere.map(\.kind)
        await say(lab, "不要雾了，加点花瓣", modelOutput: output("不要雾了，加点花瓣"))
        let kinds = lab.project.atmosphere.map(\.kind)
        check("「不要雾了，加点花瓣」→ 去雾加花瓣", !kinds.contains(.fog) && kinds.contains(.petals), "\(beforeAtm) → \(kinds)")
        lab.undo()
        check("一句话多个改动 = 一次撤销", lab.project.atmosphere.map(\.kind) == beforeAtm, "\(lab.project.atmosphere.map(\.kind))")

        await say(lab, "你帮我把湖选出来", modelOutput: output("你帮我把湖选出来"))
        check("「你帮我把湖选出来」→ 开始点选任务、魔棒就绪", lab.guide?.id == "markMaterial" && lab.regionTool == .wand
              && lab.project.flow.currentStep == "regions")
        // 真实模型漏了 startGuide、只给 setTool（2026-11-19 实测）：没有任务时应代为开始选区
        lab.cancelGuideKeepingList()
        await say(lab, "你帮我把湖选出来", modelOutput: ["ops": [["op": "setTool", "tool": "wand"]], "reply": "魔棒切好了，点一下湖面就行。"])
        check("只给 setTool 也会开始选区任务（兜底）", lab.guide?.id == "markMaterial" && lab.regionTool == .wand)
        await say(lab, "选到天空了怎么办", modelOutput: output("选到天空了怎么办"))
        check("「选到天空了怎么办」→ 切到橡皮、任务不中断", lab.regionTool == .erase && lab.guide?.id == "markMaterial")
        lab.cancelGuideKeepingList()

        await say(lab, "头发能动吗", modelOutput: output("头发能动吗"))
        check("「头发能动吗」→ 进入刷头发任务（先推荐免费做法）", lab.guide?.id == "brushHair" && lab.project.flow.currentStep == "person",
              "\(lab.guide?.id ?? "nil") @ \(lab.project.flow.currentStep)")
        lab.cancelGuideKeepingList()

        let spent = lab.project.person?.spentYuan ?? 0
        await say(lab, "能让她眨眼吗", modelOutput: output("能让她眨眼吗"))
        check("「能让她眨眼吗」→ 只弹确认、不扣费", lab.pendingPaid == .blink && (lab.project.person?.spentYuan ?? 0) == spent)
        lab.cancelPaid()

        var snapshot = lab.project
        await say(lab, "下点雨", modelOutput: output("下点雨"))
        check("「下点雨」→ 不改工程，回复说明做不到", same(snapshot, lab.project) && (lab.chatMessages.last?.text.contains("下雨") ?? false),
              lab.chatMessages.last?.text ?? "")

        snapshot = lab.project
        await say(lab, "调一下", modelOutput: ["ops": [["op": "setFeel", "value": "crazy"], ["op": "makeItRain"]], "reply": "好的"])
        check("模型编的操作 / 不合法参数 → 丢弃、不改工程、回复照常", same(snapshot, lab.project) && lab.chatMessages.last?.text == "好的")
        await say(lab, "随便聊聊", modelOutput: "今天天气不错呀")
        check("模型没按 JSON 回 → 原文当回复、不改工程", same(snapshot, lab.project) && lab.chatMessages.last?.text == "今天天气不错呀")
        LabChatService.replyOverride = { _ in throw URLError(.notConnectedToInternet) }
        lab.sendChat("快一点")
        for _ in 0..<100 where lab.isChatting { try? await Task.sleep(for: .milliseconds(20)) }
        check("网络失败 → 提示、不改工程", same(snapshot, lab.project) && (lab.chatMessages.last?.text.contains("连不上") ?? false))
        LabChatService.replyOverride = nil
        check("教练说过的话记进对话历史", lab.chatMessages.contains { $0.role == .coach })
        lab.chatOpen = true
        snapshotUI(lab, "12-对话抽屉")
    }

    /// 真实对话模型：7 个示例的用户原话，看模型给出的操作是否与示例一致（只比 op 名）
    private static func testChatLive(_ path: String, _ meta: WallpaperMetadata) async {
        let lab = await chatReadyLab(path, meta)
        let examples = (lab.config.chatRaw["examples"] as? [[String: Any]]) ?? []
        LabChatService.replyOverride = nil
        for ex in examples {
            guard let user = ex["user"] as? String, let out = ex["output"] as? [String: Any] else { continue }
            let expected = ((out["ops"] as? [[String: Any]]) ?? []).compactMap { $0["op"] as? String }
            let context = LabChatService.Context(projectSummary: lab.recipe.map(\.text).joined(separator: "；"),
                                                 currentStep: lab.currentStep?.title ?? "", currentGuide: lab.guide?.id ?? "", history: [])
            do {
                let r = try await LabChatService.reply(to: user, context: context, config: lab.config)
                let got = r.ops.map(\.name)
                check("真实模型「\(user)」", Set(got) == Set(expected), "期望 \(expected) · 实得 \(got) · 回复：\(r.reply)\(r.dropped.isEmpty ? "" : " · 丢弃 \(r.dropped)")")
            } catch {
                check("真实模型「\(user)」", false, "\(error)")
            }
        }
    }

    // MARK: - M5

    /// 渲染 scene 在 t 时刻的一帧（RGBA 缓冲，行 0 = 顶）
    private static func renderFrame(_ view: SKView, _ scene: LabScene, _ t: Double) -> (Int, Int, [UInt8])? {
        for _ in 0..<120 { scene.update(1000 + t) }          // 视差逐帧平滑，先收敛
        guard let cg = view.texture(from: scene)?.cgImage() else { return nil }
        let w = cg.width, h = cg.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (w, h, buf)
    }

    /// 两帧在图片归一化矩形内的平均像素差
    private static func regionDiff(_ lab: LabController, _ a: (Int, Int, [UInt8]), _ b: [UInt8], _ box: CGRect) -> Double {
        let (W, H, fa) = a
        let f = lab.imageFrame(in: CGRect(x: 0, y: 0, width: W, height: H))
        let x0 = max(0, Int(f.minX + box.minX * f.width)), x1 = min(W, Int(f.minX + box.maxX * f.width))
        let y0 = max(0, Int(f.minY + box.minY * f.height)), y1 = min(H, Int(f.minY + box.maxY * f.height))
        guard x1 > x0, y1 > y0 else { return 0 }
        var sum = 0.0
        for y in y0..<y1 { for x in x0..<x1 { let i = (y * W + x) * 4
            sum += Double(abs(Int(fa[i]) - Int(b[i])) + abs(Int(fa[i + 1]) - Int(b[i + 1])) + abs(Int(fa[i + 2]) - Int(b[i + 2]))) / 3 } }
        return sum / Double((x1 - x0) * (y1 - y0))
    }

    /// 把稀疏的点补成密集拖动（真实拖动每 1–2px 一个事件）
    private static func dense(_ pts: [CGPoint], step: Double = 0.004) -> [CGPoint] {
        guard pts.count > 1 else { return pts }
        var out: [CGPoint] = []
        for (a, b) in zip(pts, pts.dropFirst()) {
            let n = max(1, Int(hypot(b.x - a.x, b.y - a.y) / step))
            for k in 0..<n { out.append(CGPoint(x: a.x + (b.x - a.x) * Double(k) / Double(n), y: a.y + (b.y - a.y) * Double(k) / Double(n))) }
        }
        out.append(pts.last!)
        return out
    }

    /// 方向图在某点的编码方向（图片坐标，y 向下）
    private static func flowDir(_ effect: MaterialEffect, _ lab: LabController, at p: CGPoint) -> CGVector? {
        guard let png = effect.regionPNG, let region = RegionMask(png: png, aspect: lab.imageAspect),
              let src = NSImage(contentsOfFile: lab.project.originalImagePath ?? "")?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let tex = region.weightTexture(source: src, material: .flow, flowStrokes: effect.flowStrokes)
        let cg = tex.cgImage()
        guard let px = RegionMask.rgbPixels(cg, width: region.width, height: region.height) else { return nil }
        let x = min(region.width - 1, Int(p.x * Double(region.width))), y = min(region.height - 1, Int(p.y * Double(region.height)))
        let i = (y * region.width + x) * 4
        return CGVector(dx: (Double(px[i + 1]) / 255 - 0.5) * 2, dy: -(Double(px[i + 2]) / 255 - 0.5) * 2)
    }

    private static func testFlowSkyFoliage(_ path: String, _ meta: WallpaperMetadata) async {
        let lab = await started(path, meta)
        toRegions(lab, whole: true)
        if lab.project.flow.answers["depth"] == nil { lab.dispatch([.setParallax(.off)], answer: ("depth", ["off"], .user)) }
        // 流水：刷小溪 → 选「流水」→ 进入画流向
        lab.regionTool = .brush
        let stream: [CGPoint] = [CGPoint(x: 0.55, y: 0.72), CGPoint(x: 0.6, y: 0.76), CGPoint(x: 0.656, y: 0.80), CGPoint(x: 0.71, y: 0.84),
                                 CGPoint(x: 0.758, y: 0.875), CGPoint(x: 0.80, y: 0.90), CGPoint(x: 0.852, y: 0.93), CGPoint(x: 0.91, y: 0.95)]
        let streamBrush = dense(stream)
        for (i, p) in streamBrush.enumerated() { lab.regionInput(p, ended: i == streamBrush.count - 1) }
        lab.pickMaterial(.flow)
        lab.finishMaterialGuide()
        check("选「流水」→ 进入画流向", lab.guide?.phase == .flow, lab.coach?.text ?? "")
        // 在天上拖一笔 → 提示
        for (i, p) in [CGPoint(x: 0.2, y: 0.1), CGPoint(x: 0.4, y: 0.12)].enumerated() { lab.regionInput(p, ended: i == 1) }
        check("流向画到水外 → 提示", (lab.coach?.text.contains("离刚才选的水") ?? false) && lab.guide?.strokes.isEmpty == true, lab.coach?.text ?? "无")
        // 顺着溪水拖两笔（上游 → 拐弯 → 下游）
        let s1 = dense(Array(stream.prefix(4))), s2 = dense(Array(stream.suffix(5)))
        for (i, p) in s1.enumerated() { lab.regionInput(p, ended: i == s1.count - 1) }
        for (i, p) in s2.enumerated() { lab.regionInput(p, ended: i == s2.count - 1) }
        check("画了两笔", lab.guide?.strokes.count == 2, "\(lab.guide?.strokes.count ?? 0)")
        lab.finishFlow()
        guard let flow = lab.project.materials.first(where: { $0.material == .flow }) else { check("流水已保存", false); return }
        check("流水 + 流向已保存", flow.flowStrokes.count == 2)
        if let d = flowDir(flow, lab, at: CGPoint(x: 0.62, y: 0.78)) {
            check("方向图：溪水中段朝右下（顺着拖的方向）", d.dx > 0.3 && d.dy > 0.1, String(format: "(%.2f, %.2f)", d.dx, d.dy))
        }
        if let d = flowDir(flow, lab, at: CGPoint(x: 0.88, y: 0.94)) {
            check("方向图：下游跟第二笔（更平）", d.dx > 0.6, String(format: "(%.2f, %.2f)", d.dx, d.dy))
        }

        // 渲染：流水区域在动、天空不动（全尺寸渲染 + 活泼档，像素级位移才看得出）
        lab.dispatch([.setFeel(.lively)], answer: ("feel.tempo", ["lively"], .user))
        guard let scene = lab.scene else { return }
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        view.presentScene(scene)
        if let a = renderFrame(view, scene, 0.4), let b = renderFrame(view, scene, 1.3) {
            let dFlow = regionDiff(lab, a, b.2, CGRect(x: 0.635, y: 0.79, width: 0.05, height: 0.025))   // 溪水中段（框只罩水）
            let dSky = regionDiff(lab, a, b.2, CGRect(x: 0.05, y: 0.05, width: 0.15, height: 0.1))
            check("流水区域在流动", dFlow > 1, String(format: "平均像素差 %.2f", dFlow))
            check("区域外（天空）不动", dSky < 0.05, String(format: "平均像素差 %.3f", dSky))
        }

        // 对话「水流反了」→ 笔画反向
        let firstBefore = flow.flowStrokes.first?.first
        LabChatService.replyOverride = { _ in #"{"ops":[{"op":"flipFlow"}],"reply":"反过来了"}"# }
        lab.sendChat("水流反了")
        for _ in 0..<100 where lab.isChatting { try? await Task.sleep(for: .milliseconds(20)) }
        LabChatService.replyOverride = nil
        let after = lab.project.materials.first { $0.material == .flow }
        check("「水流反了」→ 流向反转", after?.flowStrokes.first?.last == firstBefore, "")
        lab.undo()

        // 不画流向：跟风向；改风向 → 着色器风向跟着变
        lab.removeMaterial(flow.id)
        lab.cancelGuideKeepingList()
        lab.beginMaterialGuide()
        lab.regionTool = .brush
        for (i, p) in streamBrush.enumerated() { lab.regionInput(p, ended: i == streamBrush.count - 1) }
        lab.pickMaterial(.flow)
        lab.finishMaterialGuide()
        lab.finishFlow()
        if let f2 = lab.project.materials.first(where: { $0.material == .flow }), let d = flowDir(f2, lab, at: CGPoint(x: 0.62, y: 0.78)) {
            check("不画流向 → 方向图为空（跟风向）", abs(d.dx) < 0.05 && abs(d.dy) < 0.05, String(format: "(%.2f, %.2f)", d.dx, d.dy))
            lab.dispatch([.setWind(.rightToLeft)], answer: ("feel.wind", ["rightToLeft"], .user))
            let wind = lab.scene?.materialShaders[f2.id]?.uniformNamed("u_wind")?.vectorFloat2Value
            check("改风向 → 流水跟着掉头", (wind?.x ?? 1) < 0, "\(String(describing: wind))")
        }

        // 原图里的云：天空左上那团积云
        lab.cancelGuideKeepingList()
        lab.beginMaterialGuide()
        lab.regionTool = .brush
        let cloud = dense([CGPoint(x: 0.17, y: 0.2), CGPoint(x: 0.22, y: 0.16), CGPoint(x: 0.27, y: 0.2), CGPoint(x: 0.24, y: 0.27), CGPoint(x: 0.19, y: 0.25)])
        for (i, p) in cloud.enumerated() { lab.regionInput(p, ended: i == cloud.count - 1) }
        check("刷天上的云 → 猜为「云」", lab.guide?.guessed == .sky, "猜的是 \(lab.guide?.guessed?.rawValue ?? "nil")")
        lab.pickMaterial(.sky)
        lab.finishMaterialGuide()
        check("云已保存", lab.project.materials.contains { $0.material == .sky })

        // 树叶（WE foliagesway 派生）：刷树冠
        lab.beginMaterialGuide()
        lab.regionTool = .brush
        let canopy = dense([CGPoint(x: 0.72, y: 0.12), CGPoint(x: 0.8, y: 0.1), CGPoint(x: 0.88, y: 0.14), CGPoint(x: 0.84, y: 0.22)])
        for (i, p) in canopy.enumerated() { lab.regionInput(p, ended: i == canopy.count - 1) }
        lab.pickMaterial(.foliage)
        lab.finishMaterialGuide()
        guard let scene2 = lab.scene else { return }
        let view2 = SKView(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        view2.presentScene(scene2)
        if let a = renderFrame(view2, scene2, 0.4), let b = renderFrame(view2, scene2, 4.4) {
            let dCloud = regionDiff(lab, a, b.2, CGRect(x: 0.18, y: 0.15, width: 0.08, height: 0.1))
            let dLeaf = regionDiff(lab, a, b.2, CGRect(x: 0.74, y: 0.08, width: 0.12, height: 0.12))
            let dGrass = regionDiff(lab, a, b.2, CGRect(x: 0.05, y: 0.6, width: 0.1, height: 0.1))
            check("原图里的云在飘", dCloud > 0.3, String(format: "平均像素差 %.2f", dCloud))
            check("树叶在摇（foliagesway 派生）", dLeaf > 0.3, String(format: "平均像素差 %.2f", dLeaf))
            check("没选的地方（左边草地）不动", dGrass < 0.05, String(format: "平均像素差 %.3f", dGrass))
        }
        // GIF：整张图 3 秒 18 帧（看流水、云、树叶）
        let url = outDir.appendingPathComponent("13-流水云树叶.gif") as CFURL
        if let dest = CGImageDestinationCreateWithURL(url, UTType.gif.identifier as CFString, 18, nil) {
            CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            for k in 0..<18 {
                for _ in 0..<60 { scene2.update(1000 + Double(k) / 6) }
                guard let cg = view2.texture(from: scene2)?.cgImage() else { continue }
                CGImageDestinationAddImage(dest, cg, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / 6]] as CFDictionary)
            }
            CGImageDestinationFinalize(dest)
        }
    }

    // MARK: - AI 精细分层

    /// 用 v7/v8 实验留下的真实提取图当改图返回（同一张蓝发少女，原图 = v7 full.jpg 绿幕整人图）
    private static func testFineSplit(spikeDir: URL, wrong: String) async {
        let full = spikeDir.appendingPathComponent("v7-部件拆分对比/full.jpg").path
        let mock: [FineSplitService.Extract: String] = [
            .backHair: spikeDir.appendingPathComponent("v7-部件拆分对比/C2_backhair.jpg").path,
            .body: spikeDir.appendingPathComponent("v7-部件拆分对比/C_body.jpg").path,
            .face: spikeDir.appendingPathComponent("v7-部件拆分对比/C_face.jpg").path,
            .frontHair: spikeDir.appendingPathComponent("v8-标准档实测/S_fronthair.jpg").path,
        ]
        guard FileManager.default.fileExists(atPath: full) else { check("精细分层样本图存在", false, full); return }
        let lab = await started(full, nil)
        guard lab.project.person != nil else { check("样本图自动分层", false, lab.splitError ?? ""); return }
        lab.goTo("person")
        if lab.project.person?.behaviors.contains(.breathe) == true { lab.toggleBehavior(.breathe) }   // 排除整体摆动
        lab.requestFineSplit()
        check("点精细分层 → 先弹确认、不扣费", lab.pendingFineSplit && (lab.project.person?.spentYuan ?? -1) == 0,
              String(format: "价格 ¥%.2f", lab.fineSplitCost))

        // 失败：脸返回一张完全不相干的图 → 质检拦住、不扣费
        FineSplitService.editOverride = { e, _ in e == .face ? wrong : mock[e]! }
        lab.confirmFineSplit()
        for _ in 0..<600 where lab.fineSplitInProgress { try? await Task.sleep(for: .milliseconds(50)) }
        check("提取结果对不上 → 质检拦住、不扣费、保持单层", (lab.project.person?.spentYuan ?? -1) == 0
              && lab.project.person?.fineParts.isEmpty == true && (lab.toast?.contains("没有扣费") ?? false), lab.toast ?? "无")

        // 成功
        FineSplitService.editOverride = { e, _ in mock[e]! }
        let t0 = Date()
        lab.requestFineSplit(); lab.confirmFineSplit()
        for _ in 0..<1200 where lab.fineSplitInProgress { try? await Task.sleep(for: .milliseconds(50)) }
        FineSplitService.editOverride = nil
        let parts = lab.project.person?.fineParts ?? []
        let roles = parts.map(\.role.rawValue)
        check("精细分层成功：后发 / 身体 / 脸 / 发根 / 前发几束", Set(roles).isSuperset(of: ["backHair", "body", "face", "crown", "strand"]),
              "\(parts.count) 层：\(roles) · 合成 \(String(format: "%.1fs", Date().timeIntervalSince(t0))) · \(lab.toast ?? "")")
        check("计费 = 4 次改图", abs((lab.project.person?.spentYuan ?? 0) - lab.fineSplitCost) < 1e-9,
              String(format: "¥%.2f", lab.project.person?.spentYuan ?? 0))

        // 各层叠回去 ≈ 原人物（原图可见像素用原图色）
        if let person = lab.project.person, let cut = NSImage(contentsOfFile: person.cutoutPath)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let w = cut.width, h = cut.height
            func rgba(_ cg: CGImage) -> [UInt8] {
                var b = [UInt8](repeating: 0, count: w * h * 4)
                let c = CGContext(data: &b, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h)); return b
            }
            let ref = rgba(cut)
            var comp = [Double](repeating: 0, count: w * h * 3)
            let order: [FinePart.Role] = [.backHair, .body, .face, .crown, .strand]
            for role in order { for part in person.fineParts where part.role == role {
                guard let cg = NSImage(contentsOfFile: part.path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
                let px = rgba(cg)
                for p in 0..<(w * h) { let a = Double(px[p * 4 + 3]) / 255
                    for c in 0..<3 { comp[p * 3 + c] = Double(px[p * 4 + c]) + comp[p * 3 + c] * (1 - a) } }
            } }
            var sum = 0.0, n = 0
            for p in 0..<(w * h) where ref[p * 4 + 3] > 250 { for c in 0..<3 { sum += abs(comp[p * 3 + c] - Double(ref[p * 4 + c])) }; n += 1 }
            let d = n > 0 ? sum / Double(n * 3) : 999
            check("各层叠回去 ≈ 原人物（看得见的像素用原图）", d < 3, String(format: "平均色差 %.2f", d))
        }
        check("场景按分层渲染、头发各自摆动", (lab.scene?.debugPerson?.spriteCount ?? 0) >= parts.count && (lab.scene?.debugSwayCount ?? 0) >= 2,
              "精灵 \(lab.scene?.debugPerson?.spriteCount ?? 0) · 摆动 \(lab.scene?.debugSwayCount ?? 0)")

        // 动起来：侧垂发 / 后发区域在动，脸中心不动
        if let scene = lab.scene, let person = lab.project.person {
            let view = SKView(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
            view.presentScene(scene)
            if let a = renderFrame(view, scene, 0.3), let b = renderFrame(view, scene, 1.6) {
                let r = person.rect
                func box(_ fx: Double, _ fy: Double, _ fw: Double, _ fh: Double) -> CGRect {
                    CGRect(x: r.x + r.width * fx, y: r.y + r.height * fy, width: r.width * fw, height: r.height * fh)
                }
                // 下部：头发末端。只比一对时刻会碰上两个摆动相位相近（0.50–0.61 之间跳），取几个时刻里最大的
                var lower = regionDiff(lab, a, b.2, box(0.0, 0.7, 1.0, 0.3))
                for t in [2.4, 3.3] { if let c = renderFrame(view, scene, t) { lower = max(lower, regionDiff(lab, a, c.2, box(0.0, 0.7, 1.0, 0.3))) } }
                let faceC = regionDiff(lab, a, b.2, box(0.60, 0.37, 0.08, 0.04))   // 嘴附近（刘海盖不到；刘海本来就该摆）
                check("头发末端在摆", lower > 0.5, String(format: "平均像素差 %.2f", lower))
                check("脸不跟着头发动", faceC < 0.3, String(format: "平均像素差 %.2f", faceC))
                personGIF(lab, view, scene, "14-精细分层.gif")
            }
        }
        lab.revertFineSplit()
        check("恢复单层", lab.project.person?.fineParts.isEmpty == true)
        lab.undo()
        check("撤销 → 分层回来", lab.project.person?.fineParts.isEmpty == false)
        snapshotUI(lab, "15-person-精细分层")
    }

    /// 人物局部 GIF（20 帧 × 0.25s）
    private static func personGIF(_ lab: LabController, _ view: SKView, _ scene: SKScene, _ name: String) {
        guard let r = lab.project.person?.rect, let first = view.texture(from: scene)?.cgImage() else { return }
        let f = lab.imageFrame(in: CGRect(x: 0, y: 0, width: first.width, height: first.height))
        let crop = CGRect(x: f.minX + r.x * f.width, y: f.minY + r.y * f.height, width: r.width * f.width, height: r.height * f.height).integral
        let url = outDir.appendingPathComponent(name) as CFURL
        guard let dest = CGImageDestinationCreateWithURL(url, UTType.gif.identifier as CFString, 20, nil) else { return }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for k in 0..<20 {
            for _ in 0..<60 { scene.update(1000 + Double(k) / 4) }
            guard let full = view.texture(from: scene)?.cgImage(), let cg = full.cropping(to: crop) else { continue }
            CGImageDestinationAddImage(dest, cg, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.25]] as CFDictionary)
        }
        CGImageDestinationFinalize(dest)
    }

    /// 真实接口精细分层：同一张 v7 样本图，4 个提示词真实改图；原始提取图、质检数字、动图都留在输出目录
    /// AIWALLPAPER_FINESPLIT_REPLAY=<目录> 复用上次留下的 16-真实-*.png，不再花钱（调阈值用）
    private static func testFineSplitLive(spikeDir: URL) async {
        let full = spikeDir.appendingPathComponent("v7-部件拆分对比/full.jpg").path
        let lab = await started(full, nil)
        guard lab.project.person != nil else { check("样本图自动分层", false, lab.splitError ?? ""); return }
        lab.goTo("person")
        if lab.project.person?.behaviors.contains(.breathe) == true { lab.toggleBehavior(.breathe) }
        if let replay = ProcessInfo.processInfo.environment["AIWALLPAPER_FINESPLIT_REPLAY"] {
            FineSplitService.editOverride = { e, _ in URL(fileURLWithPath: replay).appendingPathComponent("16-真实-\(e.rawValue).png").path }
            print("      复用上次的真实提取图（不调用接口）：\(replay)")
        }
        lab.requestFineSplit()
        let t0 = Date()
        lab.confirmFineSplit()
        for _ in 0..<3600 where lab.fineSplitInProgress { try? await Task.sleep(for: .milliseconds(100)) }
        FineSplitService.editOverride = nil
        let secs = Date().timeIntervalSince(t0)
        let parts = lab.project.person?.fineParts ?? []
        let qc = FineSplitService.lastQC.sorted { $0.key < $1.key }.map { String(format: "%@ %.1f", $0.key, $0.value) }.joined(separator: " · ")
        check("真实改图 → 精细分层成功", !parts.isEmpty,
              String(format: "%.1fs · %d 层 %@ · %@", secs, parts.count, parts.map(\.role.rawValue).description, lab.toast ?? ""))
        print("      质检色差（门槛 30）：\(qc.isEmpty ? "无" : qc)")
        print(String(format: "      计入 ¥%.2f", lab.project.person?.spentYuan ?? 0))
        if ProcessInfo.processInfo.environment["AIWALLPAPER_FINESPLIT_REPLAY"] == nil {
            for (e, path) in FineSplitService.lastEdits {
                let dst = outDir.appendingPathComponent("16-真实-\(e.rawValue).png")
                try? FileManager.default.removeItem(at: dst)
                if let cg = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: dst)
                }
            }
            print("      原始提取图已存：\(outDir.path)/16-真实-*.png")
        }
        guard !parts.isEmpty, let scene = lab.scene else { return }
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        view.presentScene(scene)
        personGIF(lab, view, scene, "16-精细分层-真实.gif")
    }

    /// 同材质两处区域：写进着色器的时间不同（错开）
    private static func testTimeOffset(_ path: String, _ meta: WallpaperMetadata) async {
        let lab = await started(path, meta)
        toRegions(lab, whole: true)
        for strokes in [[CGPoint(x: 0.6, y: 0.76), CGPoint(x: 0.66, y: 0.8)], [CGPoint(x: 0.8, y: 0.9), CGPoint(x: 0.9, y: 0.95)]] {
            if lab.guide == nil { lab.beginMaterialGuide() }
            lab.regionTool = .brush
            for (i, p) in strokes.enumerated() { lab.regionInput(p, ended: i == strokes.count - 1) }
            lab.pickMaterial(.water)
            lab.finishMaterialGuide()
        }
        let waters = lab.project.materials.filter { $0.material == .water }
        check("两处水面各自有时间参数", waters.count == 2 && waters[0].timing != waters[1].timing,
              waters.map { String(format: "%.3f/%.3f", $0.timing.phase, $0.timing.speed) }.joined(separator: " · "))
        if waters.count == 2, let scene = lab.scene {
            scene.update(100); scene.update(103)
            let a = scene.debugMaterialTime(waters[0].id) ?? 0, b = scene.debugMaterialTime(waters[1].id) ?? 0
            check("两处水面着色器时间错开", abs(a - b) > 0.01, String(format: "%.2f vs %.2f", a, b))
        }
    }

    /// 关窗重开回到上次步骤
    private static func testResume(_ path: String, _ meta: WallpaperMetadata) async {
        let lab = await started(path, meta)
        lab.next()      // regions → feel
        lab.next()      // → atmosphere
        let step = lab.project.flow.currentStep
        LabStore.saveCurrent(lab.project)
        let reopened = LabController()
        await waitAnalysis(reopened)
        check("关窗重开回到上次步骤", reopened.project.flow.currentStep == step, "\(step) → \(reopened.project.flow.currentStep)")
    }
}
