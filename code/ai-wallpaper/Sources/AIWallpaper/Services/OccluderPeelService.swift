import AppKit
import CoreImage

// 前景遮挡单独成层：挡在人物前面的藤蔓 / 树叶 / 栏杆，和人物粘在一起分不开时用
// 1. 改图模型「去掉前景遮挡物，补全被挡住的手指 / 脸 / 背景，其余不动」（约 ¥0.13）
// 2. 原图 vs 去遮挡图做差 → 差得多的地方就是遮挡物（软遮罩，虚化的叶子边缘自然带半透明）
// 3. 产出：干净图（遮挡处用 AI、别处一律原图）+ 遮挡物层（原图像素 × 遮罩，整屏大小）
// 之后人物 / 背景都从干净图里拆，遮挡物放最前面——人物微动时前面的藤蔓是完整的一层，不会被切断露馅
// 质检：遮罩占比 0.3%–45% 之外判失败（没去掉 / 整张重画了）

enum OccluderPeelService {

    struct Result {
        let cleanPath: String               // 去掉遮挡物、补全被挡处的整图
        let occluderPath: String            // 遮挡物层（RGBA，整图大小）
        let coverage: Double                // 遮挡物占画面比例
        let costUSD: Double?
    }

    enum PeelError: LocalizedError {
        case load, service(String), notRemoved, redrew(Double)
        var errorDescription: String? {
            switch self {
            case .load: return "图片读取失败"
            case .service(let s): return "AI 去遮挡没成功（\(s)）"
            case .notRemoved: return "AI 没把前面的东西去掉"
            case .redrew(let c): return String(format: "AI 改动太大（%.0f%% 的画面都变了），没有采用", c * 100)
            }
        }
    }

    static func prompt(_ names: [String]) -> String {
        """
        把画面里挡在最前面的「\(names.joined(separator: "、"))」全部去掉（包括所有同类的前景藤蔓、叶子、枝条），\
        被它们挡住的地方（手指、手、脸、帽子、衣服、背景）按原样自然补全。\
        除此之外一切保持完全不变：人物的姿势、表情、位置、大小、构图、光影、颜色和画风都不要改，不要加任何新东西。
        """
    }

    static func peel(imagePath: String, names: [String], outDir: URL, model: String? = nil) async throws -> Result {
        guard let cg = NSImage(contentsOfFile: imagePath)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw PeelError.load }
        let W = cg.width, H = cg.height
        let aspect = Double(W) / Double(H)
        let ratios: [(String, Double)] = [("16:9", 16.0 / 9), ("3:2", 1.5), ("4:3", 4.0 / 3), ("21:9", 21.0 / 9), ("1:1", 1), ("2:3", 2.0 / 3), ("9:16", 9.0 / 16)]
        let pick = ratios.min { abs(log($0.1 / aspect)) < abs(log($1.1 / aspect)) }!
        let r: ImageGenService.Result
        do {
            r = try await ImageGenService.edit(imagePath: imagePath, prompt: prompt(names), aspectRatio: pick.0,
                                               model: model ?? UserDefaults.standard.string(forKey: "peelModel"))
        } catch {
            throw PeelError.service((error as? LocalizedError)?.errorDescription ?? "网络或服务暂时不可用")
        }
        guard let aiCG = NSImage(contentsOfFile: r.path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw PeelError.load }
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        return try await Task.detached(priority: .userInitiated) {
            try compose(original: cg, ai: aiCG, W: W, H: H, outDir: outDir, cost: r.cost)
        }.value
    }

    /// 做差出遮罩 → 合成干净图 + 遮挡物层
    private static func compose(original cg: CGImage, ai aiCG: CGImage, W: Int, H: Int, outDir: URL, cost: Double?) throws -> Result {
        let ctx = CIContext()
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let original = CIImage(cgImage: cg)
        let ai = CIImage(cgImage: aiCG).transformed(by: CGAffineTransform(scaleX: CGFloat(W) / CGFloat(aiCG.width), y: CGFloat(H) / CGFloat(aiCG.height)))
        // 低分辨率（512 宽）算色差：两张都先轻模糊，压掉模型重绘带来的细碎纹理差
        let w = 512, h = max(1, Int(512 * Double(H) / Double(W)))
        let k = CGAffineTransform(scaleX: CGFloat(w) / CGFloat(W), y: CGFloat(h) / CGFloat(H))
        func px(_ img: CIImage) -> [UInt8] {
            var b = [UInt8](repeating: 0, count: w * h * 4)
            let small = img.transformed(by: k).clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.2])
            ctx.render(small, toBitmap: &b, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8, colorSpace: srgb)
            return b
        }
        let a = px(original), b = px(ai)
        var d = [Double](repeating: 0, count: w * h)
        for p in 0..<(w * h) {
            let dr = Double(Int(a[p * 4]) - Int(b[p * 4])), dg = Double(Int(a[p * 4 + 1]) - Int(b[p * 4 + 1])), db = Double(Int(a[p * 4 + 2]) - Int(b[p * 4 + 2]))
            d[p] = (dr * dr + dg * dg + db * db).squareRoot()
        }
        // 阈值跟着「整体底噪」走：中位数 × 2.5，至少 22
        let median = d.sorted()[d.count / 2]
        let lo = max(22, median * 2.5), hi = lo + 28
        var m = [UInt8](repeating: 0, count: w * h)
        var covered = 0
        for p in 0..<(w * h) {
            let t = min(1, max(0, (d[p] - lo) / (hi - lo)))
            let s = t * t * (3 - 2 * t)
            m[p] = UInt8(s * 255)
            if s > 0.5 { covered += 1 }
        }
        let coverage = Double(covered) / Double(w * h)
        NSLog("[Peel] 底噪中位 %.1f 阈值 %.0f–%.0f 遮挡物占 %.1f%%", median, lo, hi, coverage * 100)
        guard coverage > 0.003 else { throw PeelError.notRemoved }
        guard coverage < 0.45 else { throw PeelError.redrew(coverage) }
        // 遮罩：去碎点（先腐蚀后膨胀）、放回全分辨率、轻羽化（位图行 0 = 顶，grayImage 同约定，不用翻）
        let maskSmall = LayerSplitter.grayImage(from: m, width: w, height: h)
            .applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: 1.0])
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 1.0])
            .cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
        let mask = maskSmall.transformed(by: CGAffineTransform(scaleX: CGFloat(W) / CGFloat(w), y: CGFloat(H) / CGFloat(h)))
            .clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: Double(W) * 0.0012])
            .cropped(to: original.extent)
        // 干净图：遮罩（外扩一点）里用 AI，别处原图
        let wide = mask.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: Double(W) * 0.004])
            .clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: Double(W) * 0.003]).cropped(to: original.extent)
        guard let clean = CIFilter(name: "CIBlendWithMask", parameters: [
            kCIInputImageKey: ai.cropped(to: original.extent), kCIInputBackgroundImageKey: original, kCIInputMaskImageKey: wide,
        ])?.outputImage,
              let occ = CIFilter(name: "CIBlendWithMask", parameters: [
            kCIInputImageKey: original, kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: original.extent), kCIInputMaskImageKey: mask,
        ])?.outputImage else { throw PeelError.load }
        let stamp = Int(Date().timeIntervalSince1970)
        let cleanURL = outDir.appendingPathComponent("去遮挡-\(stamp).png")
        let occURL = outDir.appendingPathComponent("layer-occluder-\(stamp).png")
        try ctx.writePNGRepresentation(of: clean, to: cleanURL, format: .RGBA8, colorSpace: srgb)
        try ctx.writePNGRepresentation(of: occ, to: occURL, format: .RGBA8, colorSpace: srgb)
        return Result(cleanPath: cleanURL.path, occluderPath: occURL.path, coverage: coverage, costUSD: cost)
    }
}
