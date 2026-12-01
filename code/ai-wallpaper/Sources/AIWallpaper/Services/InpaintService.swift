import AppKit
import CoreImage

// AI 补底：拆层后被拿走的地方（洞）用改图模型补成自然背景（约 ¥0.13 / 次，失败不计费）
// 洞 = 各层选区并起来再外扩 ~1.2% 屏宽（盖住边缘残色）→ 画成纯绿发给改图模型 → 只取洞里的结果、洞外一律原图 → 羽化接缝
// 质检：洞外区域和原图的平均色差 > 28 ⇒ 模型重画了整张（挪位置 / 改画风），判失败不用
// 模型可换：defaults write local.aiwallpaper.uishell inpaintModel -string "<模型>"（缺省同 imageModel）

enum InpaintService {

    struct Result {
        let path: String
        let outsideDiff: Double             // 洞外色差（质检用）
        let costUSD: Double?
        let model: String
    }

    enum InpaintError: LocalizedError {
        case load, redrew(Double), service(String)
        var errorDescription: String? {
            switch self {
            case .load: return "图片读取失败"
            case .redrew(let d): return String(format: "AI 把整张图都改了（色差 %.0f），没有采用", d)
            case .service(let s): return "AI 补底没成功（\(s)）"
            }
        }
    }

    static var model: String {
        UserDefaults.standard.string(forKey: "inpaintModel") ?? ImageGenService.model
    }

    static let prompt = """
    图中纯绿色的区域，是把画面里的东西拿走后留下的空洞。请只把绿色区域补画成自然的背景：\
    延续周围的场景、透视、光线、颜色和画风，看不出这里曾经有东西；\
    不要在绿色区域里画任何人物、动物或新的物体；绿色以外的部分保持完全不变，构图和位置不要移动。
    """

    /// 所有可见拆出层的选区并起来（行 0 = 顶）
    static func union(of masks: [RegionMask]) -> (pixels: [UInt8], width: Int, height: Int)? {
        guard let first = masks.first else { return nil }
        var u = [UInt8](repeating: 0, count: first.width * first.height)
        for m in masks {
            let px = (m.width == first.width && m.height == first.height) ? m.pixels : m.resampled(to: first)
            for i in 0..<u.count { u[i] = max(u[i], px[i]) }
        }
        return (u, first.width, first.height)
    }

    /// imagePath = 适配后的整图；holePixels = 并起来的选区网格（行 0 = 顶）
    static func fill(imagePath: String, holePixels: [UInt8], gridWidth gw: Int, gridHeight gh: Int,
                     outDir: URL, model overrideModel: String? = nil) async throws -> Result {
        let useModel = overrideModel ?? model
        guard let cg = NSImage(contentsOfFile: imagePath)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw InpaintError.load }
        let W = cg.width, H = cg.height
        let ciContext = CIContext()
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        // 洞：外扩（盖住抠图边缘的残色），全分辨率灰度
        let holeCI = LayerSplitter.grayImage(from: holePixels, width: gw, height: gh)
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: Double(gw) * 0.012])
            .cropped(to: CGRect(x: 0, y: 0, width: gw, height: gh))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(W) / CGFloat(gw), y: CGFloat(H) / CGFloat(gh)))
        let original = CIImage(cgImage: cg)
        // 发给模型的图：洞涂纯绿
        let green = CIImage(color: CIColor(red: 0, green: 1, blue: 0)).cropped(to: original.extent)
        guard let painted = CIFilter(name: "CIBlendWithMask", parameters: [
            kCIInputImageKey: green, kCIInputBackgroundImageKey: original, kCIInputMaskImageKey: holeCI,
        ])?.outputImage else { throw InpaintError.load }
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let inputURL = outDir.appendingPathComponent("inpaint-input.png")
        try ciContext.writePNGRepresentation(of: painted, to: inputURL, format: .RGBA8, colorSpace: srgb)
        // 比例：选接口支持的、最接近原图的
        let aspect = Double(W) / Double(H)
        let ratios: [(String, Double)] = [("16:9", 16.0 / 9), ("3:2", 1.5), ("4:3", 4.0 / 3), ("21:9", 21.0 / 9), ("1:1", 1), ("2:3", 2.0 / 3), ("9:16", 9.0 / 16)]
        let pick = ratios.min { abs(log($0.1 / aspect)) < abs(log($1.1 / aspect)) }!
        let r: ImageGenService.Result
        do {
            r = try await ImageGenService.edit(imagePath: inputURL.path, prompt: prompt, aspectRatio: pick.0, model: useModel)
        } catch {
            NSLog("[Inpaint] %@ 失败：%@", useModel, "\(error)")
            throw InpaintError.service((error as? LocalizedError)?.errorDescription ?? "网络或服务暂时不可用")
        }
        guard let aiCG = NSImage(contentsOfFile: r.path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw InpaintError.load }
        // 拉回原尺寸（比例差几个百分点，只用在洞里，看不出）
        let ai = CIImage(cgImage: aiCG).transformed(by: CGAffineTransform(scaleX: CGFloat(W) / CGFloat(aiCG.width), y: CGFloat(H) / CGFloat(aiCG.height)))
        // 质检：洞外色差（低分辨率比）
        let diff = outsideDiff(original: original, ai: ai, hole: holeCI, ctx: ciContext)
        NSLog("[Inpaint] %@ 洞外色差 %.1f", useModel, diff)
        guard diff <= 28 else { throw InpaintError.redrew(diff) }
        // 合成：洞里用 AI，洞外原图，接缝羽化
        // clampedToExtent：不然模糊把图外当黑，贴边的洞只补到一半（截图边上的字擦不干净）
        let soft = holeCI.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: Double(W) * 0.004]).cropped(to: original.extent)
        guard let out = CIFilter(name: "CIBlendWithMask", parameters: [
            kCIInputImageKey: ai.cropped(to: original.extent), kCIInputBackgroundImageKey: original, kCIInputMaskImageKey: soft,
        ])?.outputImage else { throw InpaintError.load }
        let tag = useModel.split(separator: "/").last.map(String.init) ?? "ai"
        let url = outDir.appendingPathComponent("background-ai-\(tag)-\(Int(Date().timeIntervalSince1970)).png")
        try ciContext.writePNGRepresentation(of: out, to: url, format: .RGBA8, colorSpace: srgb)
        return Result(path: url.path, outsideDiff: diff, costUSD: r.cost, model: useModel)
    }

    private static func outsideDiff(original: CIImage, ai: CIImage, hole: CIImage, ctx: CIContext) -> Double {
        let w = 256, h = max(1, Int(256 * original.extent.height / original.extent.width))
        let k = CGAffineTransform(scaleX: CGFloat(w) / original.extent.width, y: CGFloat(h) / original.extent.height)
        func px(_ img: CIImage, _ format: CIFormat, _ bpp: Int) -> [UInt8] {
            var b = [UInt8](repeating: 0, count: w * h * bpp)
            ctx.render(img.transformed(by: k), toBitmap: &b, rowBytes: w * bpp, bounds: CGRect(x: 0, y: 0, width: w, height: h),
                       format: format, colorSpace: bpp == 1 ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.sRGB)!)
            return b
        }
        let a = px(original, .RGBA8, 4), b = px(ai, .RGBA8, 4), m = px(hole, .L8, 1)
        var s = 0.0, n = 0
        for p in 0..<(w * h) where m[p] < 20 {
            for c in 0..<3 { s += Double(abs(Int(a[p * 4 + c]) - Int(b[p * 4 + c]))) }
            n += 3
        }
        return n > 0 ? s / Double(n) : 0
    }
}
