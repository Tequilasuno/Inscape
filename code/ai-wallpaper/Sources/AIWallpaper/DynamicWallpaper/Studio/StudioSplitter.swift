import AppKit
import CoreImage

// 拆层：确认过的选区 → 每个选区一层（全分辨率，边缘轻羽化，裁到包围盒）+ 补好的底图（被拿走的地方用 pull-push 补，同 PersonSplitter）
// 每层按名字推荐默认动效（用户在第二层页面里再改）；背景亮处够多时推荐「光影」

enum StudioSplitter {

    struct Selection {
        var name: String
        var mask: RegionMask
    }

    enum SplitError: LocalizedError {
        case load, empty, render
        var errorDescription: String? {
            switch self {
            case .load: return "图片读取失败"
            case .empty: return "还没有选中要分出来的东西"
            case .render: return "拆层时出错了"
            }
        }
    }

    static func split(imagePath: String, selections: [Selection], into dir: URL) async throws -> [StudioLayer] {
        try await Task.detached(priority: .userInitiated) { try splitSync(imagePath: imagePath, selections: selections, into: dir) }.value
    }

    private static func splitSync(imagePath: String, selections: [Selection], into dir: URL) throws -> [StudioLayer] {
        guard let cg = NSImage(contentsOfFile: imagePath)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw SplitError.load }
        let valid = selections.filter { !$0.mask.isEmpty }
        guard !valid.isEmpty else { throw SplitError.empty }
        let ciContext = CIContext()
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let original = CIImage(cgImage: cg)
        let W = original.extent.width, H = original.extent.height
        let gw = valid[0].mask.width, gh = valid[0].mask.height
        let stamp = Int(Date().timeIntervalSince1970)

        // 底图：所有选区并起来当洞
        var union = [UInt8](repeating: 0, count: gw * gh)
        for s in valid { for i in 0..<union.count { union[i] = max(union[i], s.mask.pixels[i]) } }
        let unionCI = LayerSplitter.grayImage(from: union, width: gw, height: gh)
        let bgURL = dir.appendingPathComponent("layer-background-\(stamp).png")
        try LayerSplitter.renderInpaintedBackground(original: original, subjectWork: unionCI, workWidth: gw, workHeight: gh,
                                                    ciContext: ciContext, to: bgURL, holeDilation: 0.008)
        var layers: [StudioLayer] = [StudioLayer(name: "背景", kind: .background, imagePath: bgURL.path,
                                                 effects: defaultBackgroundEffects(cg), depth: 0.25)]
        // 各选区
        for (k, s) in valid.enumerated() {
            guard let box = s.mask.boundingBox() else { continue }
            let pad = 0.01
            let rect = CGRect(x: max(0, box.minX - pad), y: max(0, box.minY - pad),
                              width: min(1, box.maxX + pad) - max(0, box.minX - pad), height: min(1, box.maxY + pad) - max(0, box.minY - pad))
            let maskCI = LayerSplitter.grayImage(from: s.mask.pixels, width: gw, height: gh)
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 0.7])
                .cropped(to: CGRect(x: 0, y: 0, width: gw, height: gh))
                .transformed(by: CGAffineTransform(scaleX: W / CGFloat(gw), y: H / CGFloat(gh)))
            guard let blended = CIFilter(name: "CIBlendWithMask", parameters: [
                kCIInputImageKey: original,
                kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: original.extent),
                kCIInputMaskImageKey: maskCI,
            ])?.outputImage else { throw SplitError.render }
            let ciCrop = CGRect(x: rect.minX * W, y: (1 - rect.maxY) * H, width: rect.width * W, height: rect.height * H).integral
            let cropped = blended.cropped(to: ciCrop).transformed(by: CGAffineTransform(translationX: -ciCrop.minX, y: -ciCrop.minY))
            let url = dir.appendingPathComponent("layer-\(k)-\(stamp).png")
            try ciContext.writePNGRepresentation(of: cropped, to: url, format: .RGBA8, colorSpace: srgb)
            // 实际裁出的矩形（integral 后）换回归一化
            let real = CGRect(x: ciCrop.minX / W, y: 1 - ciCrop.maxY / H, width: ciCrop.width / W, height: ciCrop.height / H)
            layers.append(StudioLayer(name: s.name, kind: .cutout, imagePath: url.path, rect: NormRect(real),
                                      effects: defaultEffects(for: s.name), depth: 0.6 + 0.3 * Double(k) / Double(max(1, valid.count - 1)),
                                      maskPNG: s.mask.pngData()))
        }
        return layers
    }

    /// 按名字推荐动效
    static func defaultEffects(for name: String) -> [StudioEffect] {
        func has(_ words: [String]) -> Bool { words.contains { name.contains($0) } }
        if has(["头发", "发丝", "长发", "刘海", "旗", "裙", "衣摆", "丝带", "围巾", "披风", "窗帘", "帘"]) { return [StudioEffect(kind: .flutter, strength: 0.5, speed: 0.45)] }
        if has(["人", "女孩", "男孩", "少女", "少年", "角色", "她", "他", "猫", "狗", "主体"]) { return [StudioEffect(kind: .breathe, strength: 0.45, speed: 0.4)] }
        if has(["树", "叶", "草", "花", "枝", "藤", "竹", "麦"]) { return [StudioEffect(kind: .sway, strength: 0.5, speed: 0.5)] }
        if has(["云", "雾", "烟"]) { return [StudioEffect(kind: .float, strength: 0.35, speed: 0.25)] }
        if has(["灯", "月", "星", "太阳", "光", "霓虹", "招牌"]) { return [StudioEffect(kind: .float, strength: 0.25, speed: 0.3)] }
        if has(["法阵", "风车", "齿轮", "漩涡", "光环"]) { return [StudioEffect(kind: .spin, strength: 0.5, speed: 0.3)] }
        return [StudioEffect(kind: .float, strength: 0.3, speed: 0.35)]
    }

    /// 背景：整体呼吸；亮处占比够（体积光有光源可投）再加「光影」
    static func defaultBackgroundEffects(_ cg: CGImage) -> [StudioEffect] {
        var effects = [StudioEffect(kind: .breathe, strength: 0.4, speed: 0.4)]
        if brightFraction(cg) > 0.004 { effects.append(StudioEffect(kind: .glow, strength: 0.5, speed: 0.4)) }
        return effects
    }

    static func brightFraction(_ cg: CGImage, threshold: Double = 0.76) -> Double {
        guard let rgb = RegionMask.rgbPixels(cg, width: 256, height: max(1, 256 * cg.height / max(cg.width, 1))) else { return 0 }
        var n = 0, b = 0
        var i = 0
        while i + 3 < rgb.count {                                // RGBX，每像素 4 字节
            let l = (0.11 * Double(rgb[i]) + 0.59 * Double(rgb[i + 1]) + 0.3 * Double(rgb[i + 2])) / 255
            if l >= threshold { b += 1 }
            n += 1; i += 4
        }
        return n > 0 ? Double(b) / Double(n) : 0
    }
}
