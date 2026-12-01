import AppKit

// 去掉乱入的东西：截图带进来的界面（搜索框、用户名、日期、#话题）、水印、签名、字幕
// 1. 找：视觉模型（AnnotationService.model，约 ¥0.01）——分得清「叠在画上的」和「画里本来就有的字」（招牌、海报不动）
//    （Apple Vision 文字识别在 macOS 26 上不可用：accurate 档返回空、fast 档乱认、文字框检测会把霓虹招牌也算进去）
// 2. 擦：框外扩后当洞，走 InpaintService（绿洞法，约 ¥0.13，洞外色差质检）
// 放在「画面准备」最前面：先擦再超分 / 扩图，免得乱入的字被放大、被扩图模型照着延续

enum OverlayCleanService {

    struct Overlay: Identifiable, Equatable, Codable {
        var id = UUID()
        var name: String
        var box: CGRect                     // 归一化，原点左上
    }

    /// 自测注入：返回视觉模型的原文 JSON
    static var scanOverride: (() -> String)?

    static func scan(imagePath: String) async throws -> [Overlay] {
        let raw: String?
        if let o = scanOverride { raw = o() } else {
            guard OpenRouterClient.isConfigured,
                  let dataURL = OpenRouterClient.imageDataURL(path: imagePath, maxSide: 1280, quality: 0.85) else { return [] }
            let prompt = """
            这张图可能是从网页或 App 里截下来的。请找出所有「叠加在画面上、不属于画作本身」的东西：\
            界面元素（搜索框、按钮、图标、头像、播放条、左右两侧边缘的翻页箭头 / 圆形按钮）、用户名、日期、标签或话题（#xxx）、\
            水印、Logo、签名、字幕、页码、贴着图片边缘被裁掉一半的字或图标。
            画面里本来就有的文字（招牌、海报、书上的字、衣服上的图案）不算，不要输出。
            输出 JSON：{"items":[{"name":"简短中文名","box":[x0,y0,x1,y1]}]}
            坐标是 0–1000 的归一化整数，原点在左上；box 要把整个元素连同它的边框、底色条都框进去，宁大勿小。
            没有就输出 {"items":[]}。只输出 JSON。
            """
            let messages: [[String: Any]] = [["role": "user", "content": [
                ["type": "image_url", "image_url": ["url": dataURL]],
                ["type": "text", "text": prompt],
            ]]]
            raw = try await OpenRouterClient.chat(model: AnnotationService.model, messages: messages, temperature: 0.1, maxTokens: 600)
        }
        guard let raw else { return [] }
        NSLog("[OverlayClean] 视觉模型：%@", raw)
        return StudioSegmenter.parse(raw)
            .filter { $0.1.width * $0.1.height < 0.25 }           // 框住大半张图的不是「乱入」，多半是认错
            .map { Overlay(name: $0.0, box: $0.1) }
    }

    /// 截图四边常带 1–3 像素的分割线 / 边框、半截按钮：确认是截图（有乱入）后四边各切掉这么多
    static let screenshotTrim: CGFloat = 0.006

    /// 擦掉 + 切掉截图边：返回干净图路径
    static func clean(imagePath: String, overlays: [Overlay], outDir: URL) async throws -> String {
        let r = try await erase(imagePath: imagePath, overlays: overlays, outDir: outDir)
        guard let cg = NSImage(contentsOfFile: r.path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return r.path }
        let dx = CGFloat(cg.width) * screenshotTrim, dy = CGFloat(cg.height) * screenshotTrim
        guard let c = cg.cropping(to: CGRect(x: dx, y: dy, width: CGFloat(cg.width) - 2 * dx, height: CGFloat(cg.height) - 2 * dy).integral),
              let png = NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:]) else { return r.path }
        let url = outDir.appendingPathComponent("0-去掉乱入.png")
        try png.write(to: url)
        return url.path
    }

    private static func erase(imagePath: String, overlays: [Overlay], outDir: URL) async throws -> InpaintService.Result {
        guard let size = NSImage(contentsOfFile: imagePath)?.size, size.height > 0 else { throw InpaintService.InpaintError.load }
        let grid = RegionMask(aspect: size.width / size.height)
        for o in overlays {
            // 模型的框常常贴边偏紧：四周各放 1% + 字高的 30%
            let pad = 0.01 + o.box.height * 0.3
            grid.fill(rect: o.box.insetBy(dx: -pad, dy: -pad).intersection(CGRect(x: 0, y: 0, width: 1, height: 1)))
        }
        return try await InpaintService.fill(imagePath: imagePath, holePixels: grid.pixels, gridWidth: grid.width, gridHeight: grid.height, outDir: outDir)
    }
}
