import AppKit
import CoreGraphics
import CoreImage

// 让任意图片「完全可用」：低分辨率 + 比例不对 → 屏幕原生分辨率 + 屏幕比例（投资人 demo 的第 ① ② 步）
// ① 变清晰：端上 Real-ESRGAN 4×（UpscaleService），只作用于原图本身
// ② 适配屏幕：AI 扩图——按屏幕比例做画布，原图居中、四周留中灰；改图模型把四周补全成同一幅画
// ③ 合成：四周用 AI 补的（缩放到屏幕分辨率），中间贴回「超分后的原图」并羽化接缝 → 原画部分一个像素都不让 AI 改
// 每一步的中间产物都留在输出目录里（展示页做前后对比用）；扩图花一次改图钱（约 ¥0.13），失败不扣（由调用方计）

enum WallpaperFitService {

    struct Result {
        let finalPath: String
        let upscaledOriginalPath: String
        let canvasPath: String?
        let outpaintedPath: String?
        let costUSD: Double?
        let note: String
    }

    enum FitError: LocalizedError {
        case load, upscale, outpaint(String)
        var errorDescription: String? {
            switch self {
            case .load: return "图片读取失败"
            case .upscale: return "超分没成功"
            case .outpaint(let s): return "扩图没成功（\(s)）"
            }
        }
    }

    static let outpaintPrompt = """
    这是一张需要向四周扩展的画：中间是原画，四周的纯灰色区域是空白。请把灰色区域补画完整，\
    延续原画的场景、画风、笔触、光线和色调，让整张图自然连贯成一幅完整的画面，边界处看不出拼接；\
    中间原画部分保持完全不变；不要添加文字、边框、水印，也不要新增人物。
    """

    /// screen = 目标屏幕物理像素（如 2940×1912）；outDir 存中间产物
    static func fit(imagePath: String, screen: CGSize, outDir: URL, useAI: Bool = true, model: String? = nil) async throws -> Result {
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        guard let src = NSImage(contentsOfFile: imagePath)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw FitError.load }
        let targetAspect = screen.width / screen.height
        let srcAspect = CGFloat(src.width) / CGFloat(src.height)

        // ① 超分原图（后台）：放到屏幕上需要放大 > 1.05 倍才超分；够大的图直接用（合成时高质量缩到屏幕原生，省显存）
        let needScale = max(screen.width / CGFloat(src.width), screen.height / CGFloat(src.height))
        let up: CGImage
        if needScale > 1.05 {
            up = try await Task.detached(priority: .userInitiated) {
                guard let u = UpscaleService.upscale4x(src) else { throw FitError.upscale }
                return u
            }.value
        } else {
            up = src
        }
        let upPath = outDir.appendingPathComponent("1-超分原图.png").path
        try write(up, upPath)

        // 原图在屏幕上的位置：按「整幅放进屏幕」放（高或宽贴边，另一边留出给扩图）
        let fitScale = min(screen.width / CGFloat(src.width), screen.height / CGFloat(src.height))
        let placed = CGSize(width: CGFloat(src.width) * fitScale, height: CGFloat(src.height) * fitScale)
        let origin = CGPoint(x: (screen.width - placed.width) / 2, y: (screen.height - placed.height) / 2)
        let needsExtend = abs(srcAspect / targetAspect - 1) > 0.02

        var canvasPath: String?, outPath: String?, cost: Double?
        var background: CGImage?
        if needsExtend && useAI {
            // ② 画布：长边 ≤ 2048（改图接口上限），原图居中、四周中灰
            // 画布比例用接口支持的、最接近屏幕的那个（不指定比例模型会出方图并重新构图——2026-11-20 实测）
            let ratios: [(String, CGFloat)] = [("16:9", 16.0 / 9), ("3:2", 1.5), ("4:3", 4.0 / 3), ("21:9", 21.0 / 9), ("1:1", 1), ("2:3", 2.0 / 3), ("9:16", 9.0 / 16)]
            let pick = ratios.min { abs(log($0.1 / targetAspect)) < abs(log($1.1 / targetAspect)) }!
            let canvasAspect = pick.1
            let cw = canvasAspect >= 1 ? 2048.0 : 2048.0 * canvasAspect, ch = cw / canvasAspect
            let k = min(cw / CGFloat(src.width), ch / CGFloat(src.height))
            let cs = CGSize(width: CGFloat(src.width) * k, height: CGFloat(src.height) * k)
            guard let ctx = context(Int(cw), Int(ch)) else { throw FitError.load }
            ctx.setFillColor(CGColor(gray: 0.5, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: cw, height: ch))
            ctx.interpolationQuality = .high
            ctx.draw(src, in: CGRect(x: (cw - cs.width) / 2, y: (ch - cs.height) / 2, width: cs.width, height: cs.height))
            guard let canvas = ctx.makeImage() else { throw FitError.load }
            let cp = outDir.appendingPathComponent("2-扩图画布.png").path
            try write(canvas, cp)
            canvasPath = cp
            do {
                let r = try await ImageGenService.edit(imagePath: cp, prompt: outpaintPrompt, aspectRatio: pick.0,
                                                       model: model ?? UserDefaults.standard.string(forKey: "outpaintModel"))
                outPath = r.path
                cost = r.cost
                background = NSImage(contentsOfFile: r.path)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                if let background { try write(background, outDir.appendingPathComponent("3-AI扩图结果.png").path) }
            } catch {
                throw FitError.outpaint((error as? LocalizedError)?.errorDescription ?? "网络或服务暂时不可用")
            }
        }

        // ③ 合成到屏幕分辨率
        guard let out = context(Int(screen.width), Int(screen.height)) else { throw FitError.load }
        out.interpolationQuality = .high
        var pasteRect = CGRect(x: origin.x, y: screen.height - origin.y - placed.height, width: placed.width, height: placed.height)  // CG 原点左下
        if let background {
            // AI 图铺满屏幕（按比例裁），再在 AI 图里找原画落在哪——模型可能挪了位置 / 改了大小，按找到的位置贴回原图
            let k = max(screen.width / CGFloat(background.width), screen.height / CGFloat(background.height))
            let dw = CGFloat(background.width) * k, dh = CGFloat(background.height) * k
            let dx = (screen.width - dw) / 2, dy = (screen.height - dh) / 2
            out.draw(background, in: CGRect(x: dx, y: dy, width: dw, height: dh))
            guard let found = locate(src, in: background), found.score >= 0.6 else {
                throw FitError.outpaint("AI 改动了原画位置，对不上（相关 \(String(format: "%.2f", locate(src, in: background)?.score ?? 0))）")
            }
            lastAlignment = found.score
            // found.rect：AI 图归一化坐标（原点左上）→ 屏幕（CG 原点左下）
            let r = found.rect
            pasteRect = CGRect(x: dx + r.minX * dw, y: dy + (1 - r.maxY) * dh, width: r.width * dw, height: r.height * dh)
        } else {
            // 不用 AI：原图放大铺满 + 高斯模糊当底（常见的廉价做法，作对照）
            let cover = max(screen.width / CGFloat(src.width), screen.height / CGFloat(src.height))
            let cs = CGSize(width: CGFloat(src.width) * cover, height: CGFloat(src.height) * cover)
            out.draw(src, in: CGRect(x: (screen.width - cs.width) / 2, y: (screen.height - cs.height) / 2, width: cs.width, height: cs.height))
            if let blurred = out.makeImage().flatMap({ blur($0, radius: 40) }) { out.draw(blurred, in: CGRect(origin: .zero, size: screen)) }
        }
        // 中间贴回超分原图，四边各羽化 2% 屏宽（扩图时只做纯贴回，避免 AI 改过的中间区域被采用）
        let feather = needsExtend ? max(8, screen.width * 0.02) : 0
        let rect = pasteRect
        if feather > 0, let masked = featherMask(up, size: rect.size, feather: feather) {
            out.draw(masked, in: rect)
        } else {
            out.draw(up, in: rect)
        }
        guard let final = out.makeImage() else { throw FitError.load }
        let finalPath = outDir.appendingPathComponent("4-适配后.png").path
        try write(final, finalPath)
        let note = (needScale > 1.05 ? "超分 · " : "缩到屏幕原生 · ") + "\(src.width)×\(src.height)（\(String(format: "%.2f", srcAspect)):1）→ \(Int(screen.width))×\(Int(screen.height))（\(String(format: "%.2f", targetAspect)):1）"
        return Result(finalPath: finalPath, upscaledOriginalPath: upPath, canvasPath: canvasPath, outpaintedPath: outPath, costUSD: cost, note: note)
    }

    /// 最近一次扩图里「原画在 AI 图中的匹配相关度」（展示页用）
    static var lastAlignment: Double?

    /// 在 AI 图里找原画：灰度、AI 图缩到 200 宽，模板按 0.7–1.3 倍逐档、逐像素平移，取归一化互相关最大处
    static func locate(_ original: CGImage, in ai: CGImage) -> (rect: CGRect, score: Double)? {
        let AW = 200, AH = max(1, Int(200 * Double(ai.height) / Double(ai.width)))
        guard let a = gray(ai, AW, AH) else { return nil }
        let oAspect = Double(original.width) / Double(original.height)
        var best: (CGRect, Double)? = nil
        // 原画占 AI 图的高度比例：先按「整幅放进画布」估，再上下浮动
        let baseH = min(Double(AH), Double(AW) / oAspect)
        for sk in stride(from: 0.55, through: 1.05, by: 0.025) {
            let th = Int(baseH * sk), tw = Int(Double(th) * oAspect)
            guard th > 8, tw > 8, th <= AH, tw <= AW, let t = gray(original, tw, th) else { continue }
            let tm = t.reduce(0, +) / Double(t.count)
            let tv = t.map { ($0 - tm) * ($0 - tm) }.reduce(0, +)
            for y in stride(from: 0, through: AH - th, by: 2) {
                for x in stride(from: 0, through: AW - tw, by: 2) {
                    var sa = 0.0, saa = 0.0, sat = 0.0
                    for j in stride(from: 0, to: th, by: 2) {
                        let row = (y + j) * AW + x, trow = j * tw
                        for i in stride(from: 0, to: tw, by: 2) {
                            let av = a[row + i], tvv = t[trow + i] - tm
                            sa += av; saa += av * av; sat += av * tvv
                        }
                    }
                    let n = Double(((th + 1) / 2) * ((tw + 1) / 2))
                    let am = sa / n
                    let avar = saa - n * am * am
                    let ncc = sat / max((avar * tv / 4).squareRoot(), 1e-9)
                    if best == nil || ncc > best!.1 {
                        best = (CGRect(x: Double(x) / Double(AW), y: Double(y) / Double(AH), width: Double(tw) / Double(AW), height: Double(th) / Double(AH)), ncc)
                    }
                }
            }
        }
        return best.map { (rect: $0.0, score: $0.1) }
    }

    private static func gray(_ img: CGImage, _ w: Int, _ h: Int) -> [Double]? {
        var b = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &b, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        var g = [Double](repeating: 0, count: w * h)
        for p in 0..<(w * h) {
            let r = Double(b[p * 4]), gg = Double(b[p * 4 + 1]), bb = Double(b[p * 4 + 2])
            g[p] = 0.299 * r + 0.587 * gg + 0.114 * bb
        }
        return g
    }

    // MARK: - 小工具

    private static func context(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func write(_ image: CGImage, _ path: String) throws {
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw FitError.load }
        try png.write(to: URL(fileURLWithPath: path))
    }

    /// 图缩放到 size，四边 alpha 线性羽化
    private static func featherMask(_ img: CGImage, size: CGSize, feather: CGFloat) -> CGImage? {
        let w = Int(size.width), h = Int(size.height)
        guard let ctx = context(w, h) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let f = Double(feather)
        for y in 0..<h {
            let dy = Double(min(y, h - 1 - y))
            for x in 0..<w {
                let dx = Double(min(x, w - 1 - x))
                let a = min(1, min(dx, dy) / f)
                if a >= 1 { continue }
                let i = (y * w + x) * 4
                for c in 0..<4 { data[i + c] = UInt8(Double(data[i + c]) * a) }      // 预乘：四通道一起乘
            }
        }
        return ctx.makeImage()
    }

    private static func blur(_ img: CGImage, radius: Double) -> CGImage? {
        let ci = CIImage(cgImage: img).clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: CIImage(cgImage: img).extent)
        return CIContext().createCGImage(ci, from: ci.extent)
    }
}
