import AppKit
import SpriteKit
import SwiftUI

// 工作室控制器：两层流程的四个页面（画面准备 → 拆分图层 → 动效与图层 → 应用）
// 业务在 Services / DynamicWallpaper/Studio 里，这里只做编排与界面状态

@MainActor
final class StudioController: ObservableObject {

    enum Step: Int, CaseIterable { case prepare, layers, effects, done
        var title: String { ["画面准备", "拆分图层", "动效与图层", "应用"][rawValue] }
    }
    enum FitMode: String { case aiExtend, crop }
    enum Tool: String, CaseIterable { case brush, erase, wand
        var label: String { ["画笔", "橡皮", "魔棒"][Self.allCases.firstIndex(of: self)!] }
        var icon: String { ["paintbrush.pointed", "eraser", "wand.and.rays"][Self.allCases.firstIndex(of: self)!] }
    }

    struct Diagnosis {
        let source: CGSize, screen: CGSize
        var scale: CGFloat { max(screen.width / source.width, screen.height / source.height) }
        var needsUpscale: Bool { scale > 1.05 }
        var sourceAspect: CGFloat { source.width / source.height }
        var screenAspect: CGFloat { screen.width / screen.height }
        var aspectMismatch: Bool { abs(sourceAspect / screenAspect - 1) > 0.02 }
        var resolutionText: String {
            needsUpscale ? String(format: "需要放大 %.1f 倍：本机超分（Real-ESRGAN），不花钱", scale)
                         : "够清晰：缩到屏幕原生分辨率（多余的像素只会多占显存）"
        }
        var aspectText: String {
            let shape = sourceAspect < 0.9 ? "竖图" : sourceAspect < 1.1 ? "方图" : "横图"
            return aspectMismatch ? String(format: "%@ %.2f:1，屏幕 %.2f:1，直接用两边会空着", shape, sourceAspect, screenAspect) : "比例和屏幕一致"
        }
    }

    struct Candidate: Identifiable {
        let id = UUID()
        var name: String
        var mask: RegionMask
        var color: NSColor
        var source: String
        var confirmed = false
    }

    // 工程
    @Published private(set) var project: StudioProject?
    @Published var step: Step = .prepare
    @Published private(set) var toast: String?

    // ① 画面准备
    @Published private(set) var diagnosis: Diagnosis?
    @Published var fitMode: FitMode = .aiExtend
    @Published private(set) var preparing = false
    @Published private(set) var prepStages: [(String, Bool)] = []          // 步骤名、是否完成
    @Published private(set) var prepError: String?
    @Published private(set) var overlays: [OverlayCleanService.Overlay] = []   // 乱入的文字 / 界面 / 水印
    @Published private(set) var scanningOverlays = false
    @Published var removeOverlays = true
    @Published private(set) var cleanedImage: NSImage?                     // 擦掉乱入后的原图（对比用）
    @Published private(set) var sourceImage: NSImage?
    @Published private(set) var preparedImage: NSImage?

    // ② 拆分图层
    @Published var describe = ""
    @Published private(set) var candidates: [Candidate] = []
    @Published private(set) var detecting = false
    @Published private(set) var detectError: String?
    @Published var editingID: UUID?
    @Published var tool: Tool = .brush
    @Published private(set) var overlay: CGImage?
    @Published private(set) var splitting = false
    @Published private(set) var occluderNames: [String] = []               // 挡在前面、和主体粘在一起的东西（藤蔓、树叶…）
    @Published var peelOccluders = true                                    // 单独做成最前面一层（AI 去遮挡 ¥0.13）
    @Published private(set) var blinkingLayer: UUID?                       // 正在生成眨眼的层
    @Published private(set) var splitStage: String?                       // 拆层遮罩上显示的进度文字
    @Published private(set) var inpainting = false                         // 背景检查器里「用 AI 重新补底」进行中
    @Published var aiInpaint = UserDefaults.standard.object(forKey: "studioAIInpaint") as? Bool ?? true {   // 缺省打开（demo 要效果）
        didSet { UserDefaults.standard.set(aiInpaint, forKey: "studioAIInpaint") }
    }
    @Published private(set) var justSplit = false                          // 刚拆完：播放「图层炸开」
    private var preparedCG: CGImage?

    // ③ 动效与图层
    @Published var selectedLayerID: UUID?
    @Published private(set) var scene: WEPlayerScene?
    @Published private(set) var sceneToken = UUID()
    private var rebuildTask: Task<Void, Never>?

    static let palette: [NSColor] = [
        NSColor(srgbRed: 0.45, green: 0.75, blue: 1, alpha: 1), NSColor(srgbRed: 1, green: 0.55, blue: 0.75, alpha: 1),
        NSColor(srgbRed: 0.6, green: 0.95, blue: 0.6, alpha: 1), NSColor(srgbRed: 1, green: 0.8, blue: 0.35, alpha: 1),
        NSColor(srgbRed: 0.75, green: 0.6, blue: 1, alpha: 1),
    ]

    static var screenPixels: CGSize {
        let s = NSScreen.main ?? NSScreen.screens.first
        let f = s?.frame.size ?? CGSize(width: 1470, height: 956)
        let k = s?.backingScaleFactor ?? 2
        return CGSize(width: (f.width * k).rounded(), height: (f.height * k).rounded())
    }

    // MARK: - 开始

    func start(imagePath: String, title: String, templateID: String?, screen: CGSize? = nil) {
        let screen = screen ?? Self.screenPixels
        var p = StudioProject(name: title, sourcePath: imagePath, screenWidth: screen.width, screenHeight: screen.height)
        p.templateID = templateID
        project = p
        StudioStore.save(p)
        step = .prepare
        candidates = []; overlay = nil; scene = nil; prepError = nil; detectError = nil; occluderNames = []; peelOccluders = true
        preparedImage = nil; preparedCG = nil; justSplit = false
        sourceImage = NSImage(contentsOfFile: imagePath)
        if let cg = sourceImage?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            diagnosis = Diagnosis(source: CGSize(width: cg.width, height: cg.height), screen: screen)
            fitMode = (diagnosis?.aspectMismatch ?? false) ? .aiExtend : .crop
        }
        prepStages = []
        overlays = []; cleanedImage = nil; removeOverlays = true
        scanOverlays(imagePath)
    }

    /// 上传后马上找乱入的东西（视觉模型几秒钟）；找不到 / 没 key 就当没有
    private func scanOverlays(_ path: String) {
        scanningOverlays = true
        Task {
            let found = (try? await OverlayCleanService.scan(imagePath: path)) ?? []
            guard project?.sourcePath == path else { return }
            overlays = found
            scanningOverlays = false
            if var p = project { p.overlays = found; project = p; StudioStore.save(p) }
        }
    }

    /// 继续上次（重启后）
    func resumeIfPossible() {
        guard project == nil, let p = StudioStore.loadCurrent() else { return }
        open(p)
    }

    /// 自测：给工程打「自测」标记（不进实验室开始页的「最近做的」）
    func markTest(_ p: StudioProject) { project = p; StudioStore.save(p) }

    /// 打开一个做过的工程：每页都还原（乱入红框、前后对比、拆层选区、遮挡卡片、各层动效）
    func open(_ p: StudioProject) {
        project = p
        StudioStore.save(p)
        candidates = []; overlay = nil; scene = nil; prepError = nil; detectError = nil; justSplit = false
        sourceImage = NSImage(contentsOfFile: p.sourcePath)
        preparedImage = nil; preparedCG = nil
        if let path = p.preparedPath {
            preparedImage = NSImage(contentsOfFile: path)
            preparedCG = preparedImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        diagnosis = nil
        if let cg = sourceImage?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            diagnosis = Diagnosis(source: CGSize(width: cg.width, height: cg.height), screen: CGSize(width: p.screenWidth, height: p.screenHeight))
            fitMode = (diagnosis?.aspectMismatch ?? false) ? .aiExtend : .crop
        }
        overlays = p.overlays ?? []
        scanningOverlays = false
        removeOverlays = true
        cleanedImage = p.cleanedPath.flatMap { NSImage(contentsOfFile: $0) }
        occluderNames = p.occluderNames ?? []
        peelOccluders = true
        // 处理进度：做过的步骤全打勾
        prepStages = []
        if p.preparedPath != nil, let d = diagnosis {
            if p.cleanedPath != nil, !overlays.isEmpty { prepStages.append(("AI 去掉乱入的文字（约 ¥0.13）", true)) }
            prepStages.append((d.needsUpscale ? "本机超分 4×" : "缩到屏幕原生分辨率", true))
            if d.aspectMismatch { prepStages.append(("AI 补全两侧（约 ¥0.13）", true)) }
            prepStages.append(("合成到 \(Int(p.screenWidth))×\(Int(p.screenHeight))", true))
        }
        // 拆层页：拆出层的选区还原成「已确认」的候选
        if let cg = preparedCG {
            let aspect = CGFloat(cg.width) / CGFloat(cg.height)
            for l in p.layers where l.kind == .cutout {
                guard let png = l.maskPNG, let m = RegionMask(png: png, aspect: aspect) else { continue }
                var c = Candidate(name: l.name, mask: m, color: Self.palette[candidates.count % Self.palette.count], source: "已拆")
                c.confirmed = true
                candidates.append(c)
            }
            refreshOverlay()
        }
        selectedLayerID = p.layers.last(where: { $0.kind == .cutout && $0.maskPNG != nil })?.id ?? p.layers.first?.id
        step = p.layers.isEmpty ? (p.preparedPath == nil ? .prepare : .layers) : .effects
        if !p.layers.isEmpty { rebuildScene() }
    }

    // MARK: - ① 画面准备

    func prepare() {
        guard var p = project, !preparing else { return }
        preparing = true
        prepError = nil
        let needsUp = diagnosis?.needsUpscale ?? false
        let extend = fitMode == .aiExtend && (diagnosis?.aspectMismatch ?? false)
        prepStages = [(needsUp ? "本机超分 4×" : "缩到屏幕原生分辨率", false)]
        if extend { prepStages.append(("AI 补全两侧（约 ¥0.13）", false)) } else if diagnosis?.aspectMismatch ?? false { prepStages.append(("按屏幕比例裁切", false)) }
        prepStages.append(("合成到 \(Int(p.screenWidth))×\(Int(p.screenHeight))", false))
        let clean = removeOverlays && !overlays.isEmpty
        if clean { prepStages.insert(("AI 去掉乱入的文字（约 ¥0.13）", false), at: 0) }
        let screen = CGSize(width: p.screenWidth, height: p.screenHeight)
        let found = overlays
        Task {
            do {
                var input = p.sourcePath
                cleanedImage = nil
                if clean {
                    do {
                        input = try await OverlayCleanService.clean(imagePath: input, overlays: found, outDir: p.dir.appendingPathComponent("prepare"))
                        cleanedImage = NSImage(contentsOfFile: input)
                        p.cleanedPath = input
                    } catch {
                        showToast(((error as? LocalizedError)?.errorDescription ?? "去文字没成功") + "，先保留原样")
                    }
                    prepStages[0].1 = true
                }
                let upIndex = clean ? 1 : 0
                if !extend, diagnosis?.aspectMismatch ?? false, let cropped = Self.cropToAspect(input, aspect: screen.width / screen.height, dir: p.dir) {
                    input = cropped
                }
                // 进度：超分完成 → 打勾（fit 内部是串行的，这里按耗时估计刷新）
                let progress = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(needsUp ? 6 : 1))
                    if self.preparing, self.prepStages.indices.contains(upIndex) { self.prepStages[upIndex].1 = true }
                }
                let r = try await WallpaperFitService.fit(imagePath: input, screen: screen, outDir: p.dir.appendingPathComponent("prepare"), useAI: extend)
                progress.cancel()
                for i in prepStages.indices { prepStages[i].1 = true }
                p.preparedPath = r.finalPath
                p.prepNote = r.note
                p.layers = []
                project = p
                StudioStore.save(p)
                preparedImage = NSImage(contentsOfFile: r.finalPath)
                preparedCG = preparedImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                preparing = false
            } catch {
                preparing = false
                prepError = (error as? LocalizedError)?.errorDescription ?? "处理失败，可以再试一次"
            }
        }
    }

    private static func cropToAspect(_ path: String, aspect: CGFloat, dir: URL) -> String? {
        guard let cg = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let rect: CGRect = w / h > aspect
            ? CGRect(x: (w - h * aspect) / 2, y: 0, width: h * aspect, height: h)
            : CGRect(x: 0, y: (h - w / aspect) / 2, width: w, height: w / aspect)
        guard let c = cg.cropping(to: rect.integral), let png = NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:]) else { return nil }
        let url = dir.appendingPathComponent("crop.png")
        try? png.write(to: url)
        return url.path
    }

    func goToLayers() {
        guard project?.preparedPath != nil else { return }
        step = .layers
        if describe.isEmpty { describe = "人物" }
    }

    // MARK: - ② 拆分图层

    func detect() {
        guard let path = project?.preparedPath, !detecting else { return }
        let text = describe.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        detecting = true
        detectError = nil
        Task {
            do {
                let found = try await StudioSegmenter.detect(imagePath: path, description: text)
                for c in found {
                    let color = Self.palette[candidates.count % Self.palette.count]
                    candidates.append(Candidate(name: c.name, mask: c.mask, color: color, source: c.source))
                }
                editingID = nil
                refreshOverlay()
                // 和主体粘成一块的（多半是挡在前面的藤蔓、树叶）→ 进「挡在前面的东西」卡片，拆层时 AI 去遮挡、单独成最前面一层
                for n in StudioSegmenter.lastMerged where !occluderNames.contains(n) { occluderNames.append(n) }
            } catch {
                detectError = (error as? LocalizedError)?.errorDescription ?? "没认出来，可以换个说法，或者手动圈出来"
            }
            detecting = false
        }
    }

    func confirm(_ id: UUID) {
        guard let i = candidates.firstIndex(where: { $0.id == id }) else { return }
        candidates[i].confirmed.toggle()
        if editingID == id { editingID = nil }
    }
    func remove(_ id: UUID) {
        candidates.removeAll { $0.id == id }
        if editingID == id { editingID = nil }
        refreshOverlay()
    }
    func rename(_ id: UUID, _ name: String) {
        guard let i = candidates.firstIndex(where: { $0.id == id }) else { return }
        candidates[i].name = name
    }
    /// 微调：开始在画布上用画笔 / 橡皮 / 魔棒改这一个
    func beginEdit(_ id: UUID) { editingID = (editingID == id) ? nil : id; tool = .brush }
    /// 手动圈：新建一个空选区，直接进入编辑
    func addManual() {
        guard let cg = preparedCG else { return }
        let m = RegionMask(aspect: CGFloat(cg.width) / CGFloat(cg.height))
        let c = Candidate(name: "新图层", mask: m, color: Self.palette[candidates.count % Self.palette.count], source: "手动")
        candidates.append(c)
        editingID = c.id
        tool = .wand
    }

    /// 画布输入（归一化，原点左上）
    func canvasInput(_ p: CGPoint, ended: Bool) {
        guard let id = editingID, let i = candidates.firstIndex(where: { $0.id == id }), let cg = preparedCG else { return }
        let m = candidates[i].mask
        switch tool {
        case .brush: m.brush(at: p, radius: 0.025, add: true)
        case .erase: m.brush(at: p, radius: 0.025, add: false)
        case .wand:
            guard ended else { return }
            // 暗图 / 渐变大的图上魔棒容易一口气漫到大半张：超过 45% 撤回并提示
            let before = m.pixels
            m.wand(at: p, source: cg, tolerance: 0.08)
            if m.coverage > 0.45 {
                m.setPixels(before)
                showToast("魔棒选得太多了，换画笔刷一下")
                tool = .brush
                return
            }
        }
        candidates[i].confirmed = false
        refreshOverlay()
    }

    private func refreshOverlay() {
        guard let first = candidates.first?.mask else { overlay = nil; return }
        let w = first.width, h = first.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        for c in candidates {
            guard c.mask.width == w else { continue }
            let col = c.color.usingColorSpace(.sRGB) ?? c.color
            let r = UInt8(col.redComponent * 255), g = UInt8(col.greenComponent * 255), b = UInt8(col.blueComponent * 255)
            let a: Double = c.id == editingID ? 0.62 : 0.45
            for p in 0..<(w * h) where c.mask.pixels[p] > 0 {
                rgba[p * 4] = UInt8(Double(r) * a); rgba[p * 4 + 1] = UInt8(Double(g) * a); rgba[p * 4 + 2] = UInt8(Double(b) * a)
                rgba[p * 4 + 3] = UInt8(255 * a)
            }
        }
        overlay = RegionMask.rgbaImage(&rgba, width: w, height: h)
    }

    var canSplit: Bool { candidates.contains { !$0.mask.isEmpty } && !splitting }

    func split() {
        guard var p = project, let path = p.preparedPath, canSplit else { return }
        splitting = true
        var selections = candidates.filter { !$0.mask.isEmpty }.map { StudioSplitter.Selection(name: $0.name, mask: $0.mask) }
        splitStage = "正在拆分图层、补全被挡住的背景…"
        let wantAI = aiInpaint
        let peelNames = peelOccluders ? occluderNames : []
        Task {
            do {
                // 前景遮挡：先让 AI 拿掉挡在前面的东西、补全被挡处 → 人物 / 背景从干净图里拆，遮挡物单独放最前面
                var source = path
                var occluder: OccluderPeelService.Result?
                if !peelNames.isEmpty {
                    splitStage = "AI 正在拿掉前面的「\(peelNames.joined(separator: "、"))」，补全被挡住的地方…"
                    do {
                        let r = try await OccluderPeelService.peel(imagePath: path, names: peelNames, outDir: p.dir)
                        occluder = r
                        source = r.cleanPath
                        let refined = await Task.detached(priority: .userInitiated) { [selections] in
                            StudioSegmenter.refine(selections.map(\.mask), on: r.cleanPath)
                        }.value
                        for i in selections.indices where i < refined.count { selections[i].mask = refined[i] }
                    } catch {
                        showToast(((error as? LocalizedError)?.errorDescription ?? "AI 去遮挡没成功") + "，前面的东西先跟着人一起动")
                    }
                    splitStage = "正在拆分图层、补全被挡住的背景…"
                }
                p.splitSourcePath = source
                p.occluderNames = occluder != nil ? peelNames : nil
                var layers = try await StudioSplitter.split(imagePath: source, selections: selections, into: p.dir)
                if let i = layers.firstIndex(where: { $0.kind == .background }) {
                    layers[i].localFillPath = layers[i].imagePath
                    if wantAI, let u = InpaintService.union(of: selections.map(\.mask)) {
                        splitStage = "AI 正在补画被挡住的背景…（约 20 秒）"
                        do {
                            let r = try await InpaintService.fill(imagePath: source, holePixels: u.pixels, gridWidth: u.width, gridHeight: u.height, outDir: p.dir)
                            layers[i].aiFillPath = r.path
                            layers[i].imagePath = r.path
                        } catch {
                            showToast(((error as? LocalizedError)?.errorDescription ?? "AI 补底没成功") + "，先用本机补的")
                        }
                    }
                }
                if let occ = occluder {
                    // 遮挡物：整屏一层、放在所有拆出层上面（粒子特效之下），默认轻微摆动
                    let name = peelNames.count == 1 ? peelNames[0] : "前景遮挡"
                    layers.append(StudioLayer(name: name, kind: .cutout, imagePath: occ.occluderPath,
                                              effects: [StudioEffect(kind: .sway, strength: 0.35, speed: 0.4)], depth: 0.95))
                }
                splitStage = nil
                // 开始页选的风格：加对应的飘落特效层
                if let t = p.templateID, let kinds = Self.templateParticles[t] {
                    for k in kinds { layers.append(StudioLayer(name: LabController.atmosphereName(k), kind: .particles, depth: 0.95, particle: k)) }
                }
                p.layers = layers
                project = p
                StudioStore.save(p)
                splitting = false
                selectedLayerID = layers.last(where: { $0.kind == .cutout })?.id ?? layers.first?.id
                justSplit = true
                step = .effects
                rebuildScene()
            } catch {
                splitting = false
                splitStage = nil
                detectError = (error as? LocalizedError)?.errorDescription ?? "拆层时出错了"
            }
        }
    }

    /// 眨眼：找眼睛（视觉模型）→ AI 画闭眼 → 只取眼睛那块做眼皮层（BlinkService，同实验室）
    func makeBlink(for id: UUID) {
        guard let p = project, blinkingLayer == nil, let l = p.layers.first(where: { $0.id == id }),
              let cut = l.imagePath, let mask = l.maskPNG, let source = p.splitSourcePath ?? p.preparedPath else {
            showToast("这一层没法眨眼（要是拆出来的人物）"); return
        }
        blinkingLayer = id
        Task {
            defer { blinkingLayer = nil }
            let eyes = await BlinkService.locateEyes(imagePath: source)
            guard let eyes else { showToast("没找到眼睛，眨眼没加上"); return }
            let person = PersonLayer(cutoutPath: cut, rect: l.rect, maskPNG: mask, filledBackgroundPath: "", maskConfidence: 1)
            do {
                let tmp = try await BlinkService.makeEyelidLayer(originalPath: source, person: person, prompt: BlinkService.defaultPrompt, headRect: eyes)
                let dst = p.dir.appendingPathComponent("blink-\(id.uuidString.prefix(8))-\(Int(Date().timeIntervalSince1970)).png")
                try? FileManager.default.moveItem(atPath: tmp, toPath: dst.path)
                update(id) { l in
                    l.blinkPath = dst.path
                    if !l.effects.contains(where: { $0.kind == .blink }) { l.effects.append(StudioEffect(kind: .blink, strength: 0.5, speed: 0.5)) }
                }
                showToast("眨眼加好了")
            } catch {
                showToast(((error as? LocalizedError)?.errorDescription ?? "眨眼没做成") + "，没有扣费")
            }
        }
    }

    /// 背景层：用 AI 重新补底（拆层后在检查器里点；选区取当前还在的拆出层）
    func fillBackgroundWithAI() {
        guard let p = project, let path = p.splitSourcePath ?? p.preparedPath, !inpainting,
              let bg = p.layers.first(where: { $0.kind == .background }),
              let size = preparedImage?.size, size.height > 0 else { return }
        let masks = p.layers.filter { $0.kind == .cutout }.compactMap { $0.maskPNG.flatMap { RegionMask(png: $0, aspect: size.width / size.height) } }
        guard let u = InpaintService.union(of: masks) else { showToast("没有拆出来的层，背景不用补"); return }
        inpainting = true
        Task {
            defer { inpainting = false }
            do {
                let r = try await InpaintService.fill(imagePath: path, holePixels: u.pixels, gridWidth: u.width, gridHeight: u.height, outDir: p.dir)
                update(bg.id) { l in
                    if l.localFillPath == nil { l.localFillPath = l.imagePath }
                    l.aiFillPath = r.path
                    l.imagePath = r.path
                }
                showToast("背景已用 AI 补好")
            } catch {
                showToast((error as? LocalizedError)?.errorDescription ?? "AI 补底没成功")
            }
        }
    }

    /// 背景层在本机补 / AI 补两个版本间切换（对比用）
    func useBackgroundFill(ai: Bool) {
        guard let bg = project?.layers.first(where: { $0.kind == .background }) else { return }
        update(bg.id) { l in
            if let target = ai ? l.aiFillPath : l.localFillPath { l.imagePath = target }
        }
    }

    static let templateParticles: [String: [AtmosphereKind]] = [
        "sakura": [.petals], "autumn": [.leaves], "morningMist": [.fog], "cloudDrift": [.clouds], "lakeFlow": [.fog], "forestBreeze": [.leaves],
    ]

    // MARK: - ③ 动效与图层

    var selectedLayer: StudioLayer? { project?.layers.first { $0.id == selectedLayerID } }

    func update(_ id: UUID, _ change: (inout StudioLayer) -> Void) {
        guard var p = project, let i = p.layers.firstIndex(where: { $0.id == id }) else { return }
        change(&p.layers[i])
        project = p
        StudioStore.save(p)
        scheduleRebuild()
    }

    func toggleEffect(_ kind: StudioEffect.Kind, on id: UUID) {
        // 眨眼第一次打开：先让 AI 画闭眼、做出眼皮层，成功了再打开
        if kind == .blink, let l = project?.layers.first(where: { $0.id == id }), l.blinkPath == nil, !l.effects.contains(where: { $0.kind == .blink }) {
            makeBlink(for: id)
            return
        }
        update(id) { l in
            if let i = l.effects.firstIndex(where: { $0.kind == kind }) { l.effects.remove(at: i) }
            else { l.effects.append(StudioEffect(kind: kind)) }
        }
    }

    func setEffect(_ kind: StudioEffect.Kind, on id: UUID, strength: Double? = nil, speed: Double? = nil) {
        update(id) { l in
            guard let i = l.effects.firstIndex(where: { $0.kind == kind }) else { return }
            if let strength { l.effects[i].strength = strength }
            if let speed { l.effects[i].speed = speed }
        }
    }

    /// 上下顺序：up = 往上挪一层（更靠前，会挡住下面的）
    func move(_ id: UUID, up: Bool) {
        guard var p = project, let i = p.layers.firstIndex(where: { $0.id == id }) else { return }
        let j = up ? i + 1 : i - 1
        guard j >= 0, j < p.layers.count, p.layers[j].kind != .background || !up, p.layers[i].kind != .background else { return }
        if p.layers[j].kind == .background { return }                     // 背景永远在最底
        p.layers.swapAt(i, j)
        project = p
        StudioStore.save(p)
        scheduleRebuild()
    }

    func addParticles(_ kind: AtmosphereKind) {
        guard var p = project else { return }
        let l = StudioLayer(name: LabController.atmosphereName(kind), kind: .particles, depth: 0.95, particle: kind)
        p.layers.append(l)
        project = p
        selectedLayerID = l.id
        StudioStore.save(p)
        scheduleRebuild()
    }

    func addBorder(path: String, scroll: Bool) {
        guard var p = project else { return }
        var l = StudioLayer(name: scroll ? "滚动花边" : "边框", kind: .border, imagePath: path, depth: 0)
        l.borderScroll = scroll
        if scroll { l.effects = [StudioEffect(kind: .scroll, strength: 0.5, speed: 0.4)] }
        p.layers.append(l)
        project = p
        selectedLayerID = l.id
        StudioStore.save(p)
        scheduleRebuild()
    }

    func importBorder(scroll: Bool) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png]
        panel.prompt = "用作边框"
        panel.message = scroll ? "选一张可以横向循环的花边条（透明 PNG）" : "选一张边框（透明 PNG，中间透明）"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url, let p = project else { return }
        let dst = p.dir.appendingPathComponent("border-\(UUID().uuidString.prefix(6)).png")
        try? FileManager.default.copyItem(at: url, to: dst)
        addBorder(path: dst.path, scroll: scroll)
    }

    func removeLayer(_ id: UUID) {
        guard var p = project, let l = p.layers.first(where: { $0.id == id }), l.kind != .background else { return }
        p.layers.removeAll { $0.id == id }
        project = p
        if selectedLayerID == id { selectedLayerID = p.layers.last?.id }
        StudioStore.save(p)
        scheduleRebuild()
    }

    private func scheduleRebuild() {
        rebuildTask?.cancel()
        rebuildTask = Task {
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            rebuildScene()
        }
    }

    func rebuildScene() {
        guard let p = project, !p.layers.isEmpty else { scene = nil; return }
        let s = StudioScene.build(p, viewSize: CGSize(width: 1600, height: 1600 * p.screenHeight / p.screenWidth))
        s.scaleMode = .aspectFit                                     // 预览：场景按 1600 宽排好，视图里等比缩放
        scene = s
        sceneToken = UUID()
    }

    func dismissExplode() { justSplit = false }

    // MARK: - ④ 应用

    func apply(appState: AppState) {
        guard let p = project, !p.layers.isEmpty else { return }
        appState.setStudioWallpaper(p)
        step = .done
        showToast("已设为桌面壁纸")
    }

    /// 显存估算（展示用）：各层贴图像素 × 4 字节
    var memoryEstimateMB: Double {
        guard let p = project else { return 0 }
        var bytes = 0.0
        for l in p.layers {
            if l.kind == .particles { bytes += 64 * 64 * 4 * 40; continue }
            bytes += l.rect.width * p.screenWidth * l.rect.height * p.screenHeight * 4
        }
        return bytes / 1_048_576
    }

    func showToast(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            if self.toast == text { self.toast = nil }
        }
    }
}
