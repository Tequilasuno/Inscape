import AppKit
import CoreImage

// 眨眼眼皮层（规格 §4.8；方案见 v3 规格 §7「眨眼定为云端」与 build-greenscreen-spike/v6-眨眼测试/结论.md）
// 原图 → 云端改图得到闭眼帧 → 与原图逐像素比对 → 只保留人物头部区域里变化的像素（外扩 + 羽化）→ 裁成与人物图层同范围的眼皮层
// 计费：只有成功产出眼皮层才计入 spentYuan（调用方负责）；失败抛错、不计费

enum BlinkService {

    enum BlinkError: LocalizedError {
        case loadFailed, noChange, tooMuchChange
        var errorDescription: String? {
            switch self {
            case .loadFailed: return "图片读取失败"
            case .noChange: return "生成的图里眼睛没有变化"
            case .tooMuchChange: return "生成的图改动太大，没法只取眼睛"
            }
        }
    }

    /// 自测注入：给定原图路径返回「闭眼图」路径，跳过真实接口（不花钱）
    static var editOverride: ((String) async throws -> String)?
    /// 最近一次真实调用的结果（闭眼图路径、接口返回的美元成本），自测核对用
    static private(set) var lastEdit: (path: String, costUSD: Double?)?

    static let defaultPrompt = "让画面中的人物轻轻闭上眼睛，其他所有内容（发型、刘海、表情以外的部分、背景、构图、画风）保持完全不变。"

    /// 找眼睛：视觉模型框出两只眼睛（约 ¥0.01；Vision 人脸检测认不出插画脸）→ 并起来、四周放大，当 headRect 用
    static func locateEyes(imagePath: String) async -> CGRect? {
        guard OpenRouterClient.isConfigured, let dataURL = OpenRouterClient.imageDataURL(path: imagePath, maxSide: 1280, quality: 0.85) else { return nil }
        let prompt = """
        请框出图中主要人物的两只眼睛（各一个框，包括睫毛和眼皮）。输出 JSON：{"items":[{"name":"左眼","box":[x0,y0,x1,y1]},{"name":"右眼","box":[x0,y0,x1,y1]}]}
        坐标是 0–1000 的归一化整数，原点在左上。看不到眼睛就输出 {"items":[]}。只输出 JSON。
        """
        let messages: [[String: Any]] = [["role": "user", "content": [
            ["type": "image_url", "image_url": ["url": dataURL]], ["type": "text", "text": prompt],
        ]]]
        guard let raw = try? await OpenRouterClient.chat(model: AnnotationService.model, messages: messages, temperature: 0.1, maxTokens: 300) else { return nil }
        NSLog("[Blink] 眼睛：%@", raw)
        let boxes = StudioSegmenter.parse(raw).map(\.1)
        guard var u = boxes.first else { return nil }
        for b in boxes.dropFirst() { u = u.union(b) }
        // 眼睛框常偏紧：横向各放 30%、纵向各放 80%（睫毛、眼皮褶）
        let r = u.insetBy(dx: -u.width * 0.3, dy: -u.height * 0.8).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        return r.isNull ? nil : r
    }

    /// - Returns: 眼皮层 PNG 路径（与 person.cutoutPath 同一裁切范围，可直接叠在人物上）
    /// headRect：眼睛所在范围（归一化、原点左上）；不给就按人物框上部 45% 估（工作室的人物常带帽子、举着手，上部 45% 太宽）
    static func makeEyelidLayer(originalPath: String, person: PersonLayer, prompt: String, headRect: CGRect? = nil) async throws -> String {
        let closedPath: String
        if let override = editOverride {
            closedPath = try await override(originalPath)
        } else {
            // 指定画幅（最接近原图的档位）：不指定时非 16:9 的图会被出成方图，和原图对不齐（工作室的图是屏幕比例，如 1.54:1）
            var ratio: String?
            if headRect != nil, let size = NSImage(contentsOfFile: originalPath)?.size, size.height > 0 {
                let a = Double(size.width / size.height)
                let ratios: [(String, Double)] = [("16:9", 16.0 / 9), ("3:2", 1.5), ("4:3", 4.0 / 3), ("21:9", 21.0 / 9), ("1:1", 1), ("2:3", 2.0 / 3), ("9:16", 9.0 / 16)]
                ratio = ratios.min { abs(log($0.1 / a)) < abs(log($1.1 / a)) }?.0
            }
            let result = try await ImageGenService.edit(imagePath: originalPath, prompt: prompt, aspectRatio: ratio)
            lastEdit = (result.path, result.cost)
            closedPath = result.path
        }
        return try await Task.detached(priority: .userInitiated) {
            try compose(originalPath: originalPath, closedPath: closedPath, person: person, headRect: headRect)
        }.value
    }

    private static func compose(originalPath: String, closedPath: String, person: PersonLayer, headRect: CGRect? = nil) throws -> String {
        guard let orig = NSImage(contentsOfFile: originalPath)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let closed = NSImage(contentsOfFile: closedPath)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw BlinkError.loadFailed
        }
        // 1) 工作分辨率逐像素比对（行 0 = 顶）
        let w = 1024, h = max(8, Int(Double(w) * Double(orig.height) / Double(orig.width)))
        guard let a = RegionMask.rgbPixels(orig, width: w, height: h), let b = RegionMask.rgbPixels(closed, width: w, height: h) else {
            throw BlinkError.loadFailed
        }
        let aspect = CGFloat(orig.width) / CGFloat(orig.height)
        // 人物遮罩向内收约 1%：改图会把轮廓重画得略有偏移，边缘一圈（含背景）不能进眼皮层（2026-11-19 真实改图：兜帽边带进一块绿）
        let personMask = RegionMask(png: person.maskPNG, aspect: aspect).map { m -> RegionMask in
            var px = m.pixels
            // boxBlur 内部跑 3 遍，有效半径约 3 倍：width/320 × 3 ≈ 1% 宽（小人物脸只有约 30 格宽，收多了脸就没了）
            RegionMask.boxBlur(&px, width: m.width, height: m.height, radius: max(1, m.width / 320))
            m.setPixels(px.map { $0 >= 250 ? 255 : 0 })
            return m
        }
        // 头部范围：人物裁切框上部 45%
        let r = person.rect
        let hx0 = headRect.map { Int($0.minX * Double(w)) } ?? Int(r.x * Double(w))
        let hx1 = headRect.map { Int($0.maxX * Double(w)) } ?? Int((r.x + r.width) * Double(w))
        let hy0 = headRect.map { Int($0.minY * Double(h)) } ?? Int(r.y * Double(h))
        let hy1 = headRect.map { Int($0.maxY * Double(h)) } ?? Int((r.y + r.height * 0.45) * Double(h))
        // 双阈值：闭眼是「深色虹膜 → 肤色」的强变化（> 48）；改图顺带的脸部轻微重绘多在 20–40 之间。
        // 只从强变化点出发，向相邻的弱变化（> 20）生长；孤立的弱变化（整张脸色调微变）不要，否则眨眼时整张脸会闪
        var strength = [UInt8](repeating: 0, count: w * h)
        for y in max(0, hy0)..<min(h, hy1) {
            for x in max(0, hx0)..<min(w, hx1) {
                if let pm = personMask {
                    let px = min(pm.width - 1, x * pm.width / w), py = min(pm.height - 1, y * pm.height / h)
                    if pm.pixels[py * pm.width + px] == 0 { continue }
                }
                let i = (y * w + x) * 4
                let la = 0.299 * Double(a[i]) + 0.587 * Double(a[i + 1]) + 0.114 * Double(a[i + 2])
                let lb = 0.299 * Double(b[i]) + 0.587 * Double(b[i + 1]) + 0.114 * Double(b[i + 2])
                let d = abs(la - lb)
                strength[y * w + x] = d > 48 ? 2 : (d > 20 ? 1 : 0)
            }
        }
        var diff = [UInt8](repeating: 0, count: w * h)
        var stack = strength.indices.filter { strength[$0] == 2 }
        for p in stack { diff[p] = 255 }
        while let p = stack.popLast() {
            let x = p % w, y = p / w
            for (nx, ny) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] where nx >= 0 && nx < w && ny >= 0 && ny < h {
                let q = ny * w + nx
                if diff[q] == 0 && strength[q] >= 1 { diff[q] = 255; stack.append(q) }
            }
        }
        let changed = diff.reduce(0) { $0 + ($1 > 0 ? 1 : 0) }
        let headPixels = strength.indices.filter { i in
            let x = i % w, y = i / w
            return x >= hx0 && x < hx1 && y >= hy0 && y < hy1
        }.count
        NSLog("[Blink] 头部框 %d px · 强变化 %d · 弱变化 %d · 生长后 %d（%.3f%%）", headPixels,
              strength.filter { $0 == 2 }.count, strength.filter { $0 == 1 }.count, changed, Double(changed) / Double(w * h) * 100)
        let ratio = Double(changed) / Double(w * h)
        guard ratio > 0.00005 else { throw BlinkError.noChange }
        guard ratio < 0.015 else { throw BlinkError.tooMuchChange }     // 实测眼部差异约 0.41%

        // 2) 外扩 + 羽化（盖住睫毛边缘的亚像素残影）
        var mask = diff
        RegionMask.boxBlur(&mask, width: w, height: h, radius: max(2, w / 170))
        for i in mask.indices { mask[i] = mask[i] > 8 ? 255 : 0 }
        RegionMask.boxBlur(&mask, width: w, height: h, radius: max(1, w / 300))

        // 3) 闭眼图 × 遮罩 → 原分辨率 → 按人物裁切框裁切
        let ci = CIContext()
        let original = CIImage(cgImage: orig)
        let W = original.extent.width, H = original.extent.height
        let closedCI = CIImage(cgImage: closed).transformed(by: CGAffineTransform(scaleX: W / CGFloat(closed.width), y: H / CGFloat(closed.height)))
        guard let maskCG = RegionMask.grayImage(mask, width: w, height: h) else { throw BlinkError.loadFailed }
        let maskCI = CIImage(cgImage: maskCG).transformed(by: CGAffineTransform(scaleX: W / CGFloat(w), y: H / CGFloat(h)))
        guard let blended = CIFilter(name: "CIBlendWithMask", parameters: [
            kCIInputImageKey: closedCI,
            kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: original.extent),
            kCIInputMaskImageKey: maskCI,
        ])?.outputImage else { throw BlinkError.loadFailed }
        let crop = CGRect(x: r.x * W, y: (1 - r.y - r.height) * H, width: r.width * W, height: r.height * H).integral
        let out = blended.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
        let url = URL(fileURLWithPath: person.cutoutPath).deletingLastPathComponent().appendingPathComponent("blink.png")
        try ci.writePNGRepresentation(of: out, to: url, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return url.path
    }
}
