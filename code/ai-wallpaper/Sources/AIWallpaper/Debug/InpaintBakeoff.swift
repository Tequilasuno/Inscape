import AppKit
import CoreImage

// 调试开关：AIWALLPAPER_INPAINT_TEST=<适配后的整图> 补底模型对比
// 洞 = Vision 前景实例（全部并起来）；本机 pull-push 补 + AIWALLPAPER_INPAINT_MODELS（逗号分隔）各补一次
// 输出 AIWALLPAPER_INPAINT_OUT：每个版本整图 + 「对比-补底.png」（左整图、右洞附近放大）

@MainActor
enum InpaintBakeoff {
    static var imagePath: String? { ProcessInfo.processInfo.environment["AIWALLPAPER_INPAINT_TEST"] }

    static func run() async {
        let env = ProcessInfo.processInfo.environment
        guard let path = imagePath, let cg = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { print("FAIL 读图"); exit(1) }
        let out = URL(fileURLWithPath: env["AIWALLPAPER_INPAINT_OUT"] ?? NSTemporaryDirectory())
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let models = (env["AIWALLPAPER_INPAINT_MODELS"] ?? ImageGenService.model).split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
        let aspect = CGFloat(cg.width) / CGFloat(cg.height)
        guard let masks = try? StudioSegmenter.instanceMasks(cg, aspect: aspect), let u = InpaintService.union(of: masks) else { print("FAIL 没找到前景"); exit(1) }
        print(String(format: "洞：%d 个前景实例，占 %.1f%%", masks.count, 100 * Double(u.pixels.filter { $0 > 0 }.count) / Double(u.pixels.count)))
        var versions: [(String, String)] = []
        // 挖洞示意
        let holeCI = LayerSplitter.grayImage(from: u.pixels, width: u.width, height: u.height)
            .transformed(by: CGAffineTransform(scaleX: CGFloat(cg.width) / CGFloat(u.width), y: CGFloat(cg.height) / CGFloat(u.height)))
        let ctx = CIContext(), srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let original = CIImage(cgImage: cg)
        if let shown = CIFilter(name: "CIBlendWithMask", parameters: [kCIInputImageKey: CIImage(color: CIColor(red: 1, green: 0.2, blue: 0.5, alpha: 1)).cropped(to: original.extent),
                                                                   kCIInputBackgroundImageKey: original, kCIInputMaskImageKey: holeCI])?.outputImage {
            let url = out.appendingPathComponent("0-要补的洞.png")
            try? ctx.writePNGRepresentation(of: shown, to: url, format: .RGBA8, colorSpace: srgb)
            versions.append(("要补的洞（粉色 = 人物被拿走）", url.path))
        }
        // 本机
        let localURL = out.appendingPathComponent("1-本机补底.png")
        do {
            try LayerSplitter.renderInpaintedBackground(original: original, subjectWork: LayerSplitter.grayImage(from: u.pixels, width: u.width, height: u.height),
                                                        workWidth: u.width, workHeight: u.height, ciContext: ctx, to: localURL, holeDilation: 0.008)
            versions.append(("本机补底（免费，现在默认）", localURL.path))
        } catch { print("本机补底失败 \(error)") }
        var total = 0.0
        for (k, m) in models.enumerated() {
            let t0 = Date()
            do {
                let r = try await InpaintService.fill(imagePath: path, holePixels: u.pixels, gridWidth: u.width, gridHeight: u.height, outDir: out, model: m)
                let dst = out.appendingPathComponent("\(k + 2)-AI补底-\(m.split(separator: "/").last ?? "").png")
                try? FileManager.default.removeItem(at: dst)
                try? FileManager.default.moveItem(atPath: r.path, toPath: dst.path)
                total += r.costUSD ?? 0
                let yuan = (r.costUSD ?? 0) * 7.2
                print(String(format: "OK %@ %.1fs 洞外色差 %.1f 成本 $%.4f（¥%.2f）", m, Date().timeIntervalSince(t0), r.outsideDiff, r.costUSD ?? -1, yuan))
                versions.append((String(format: "%@ · ¥%.2f · %.0fs", m, yuan, Date().timeIntervalSince(t0)), dst.path))
            } catch {
                print("FAIL \(m) \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
            }
        }
        print(String(format: "合计 $%.4f（¥%.2f）", total, total * 7.2))
        // 洞附近放大框（洞的包围盒外扩 25%）
        var minX = u.width, minY = u.height, maxX = 0, maxY = 0
        for y in 0..<u.height { for x in 0..<u.width where u.pixels[y * u.width + x] > 0 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) } }
        let bw = Double(maxX - minX), bh = Double(maxY - minY)
        let zoom = CGRect(x: max(0, Double(minX) - bw * 0.25) / Double(u.width), y: max(0, Double(minY) - bh * 0.15) / Double(u.height),
                          width: min(1, (Double(maxX) + bw * 0.25) / Double(u.width)) - max(0, Double(minX) - bw * 0.25) / Double(u.width),
                          height: min(1, (Double(maxY) + bh * 0.15) / Double(u.height)) - max(0, Double(minY) - bh * 0.15) / Double(u.height))
        writeSheet(versions, zoom: zoom, to: out.appendingPathComponent("对比-补底.png"))
        exit(0)
    }

    /// 每行一个版本：左整图（宽 900），右洞附近放大（同高）
    static func writeSheet(_ versions: [(String, String)], zoom: CGRect, to url: URL) {
        guard let first = NSImage(contentsOfFile: versions.first?.1 ?? "") else { return }
        let fullW = 900.0, fullH = fullW * first.size.height / first.size.width
        let zoomW = fullH * (zoom.width * first.size.width) / (zoom.height * first.size.height)
        let label = 34.0, gap = 16.0
        let W = fullW + gap + zoomW + gap * 2, rowH = label + fullH + gap
        let H = rowH * Double(versions.count) + gap
        let img = NSImage(size: NSSize(width: W, height: H))
        img.lockFocus()
        NSColor(white: 0.08, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
        for (i, v) in versions.enumerated() {
            guard let im = NSImage(contentsOfFile: v.1) else { continue }
            let top = H - gap - Double(i) * rowH
            (v.0 as NSString).draw(at: NSPoint(x: gap, y: top - 26), withAttributes: [.font: NSFont.systemFont(ofSize: 20, weight: .semibold), .foregroundColor: NSColor.white])
            let y = top - label - fullH
            im.draw(in: NSRect(x: gap, y: y, width: fullW, height: fullH))
            let src = NSRect(x: zoom.minX * im.size.width, y: (1 - zoom.maxY) * im.size.height, width: zoom.width * im.size.width, height: zoom.height * im.size.height)
            im.draw(in: NSRect(x: gap * 2 + fullW, y: y, width: zoomW, height: fullH), from: src, operation: .copy, fraction: 1)
        }
        img.unlockFocus()
        if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
    }
}
