import AppKit
import CoreImage
import Vision

// 「用说的拆层」：用户一句话（「把女孩和她的伞分出来」）→ 视觉模型标出每样东西的名字、框、中心点（0–1000 归一化）
// → 精确边缘：Vision 前景实例里和框重叠的实例并起来；没有合适实例（天空、水面、树）→ 用框内中心点做魔棒；都不行 → 框本身
// 结果是候选选区，交给用户确认 / 画笔微调 / 删掉改手动圈；没有 key 时只用 Vision 认「主体」
// 视觉模型：AnnotationService.model（qwen3-vl），一次调用几分钱

enum StudioSegmenter {

    struct Candidate: Identifiable {
        let id = UUID()
        var name: String
        var box: CGRect                     // 归一化，原点左上
        var mask: RegionMask
        var source: String                  // 「实例分割」/「魔棒」/「框选」
    }

    enum SegError: LocalizedError {
        case nothing, load
        var errorDescription: String? {
            switch self {
            case .nothing: return "没认出来，可以换个说法，或者手动圈出来"
            case .load: return "图片读取失败"
            }
        }
    }

    /// 自测注入：给定描述返回视觉模型的原文 JSON
    static var detectOverride: ((String) -> String)?

    static func detect(imagePath: String, description: String) async throws -> [Candidate] {
        guard let cg = NSImage(contentsOfFile: imagePath)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw SegError.load }
        let aspect = CGFloat(cg.width) / CGFloat(cg.height)
        // 1. 视觉模型标位置
        var items: [(String, CGRect, CGPoint)] = []
        if let raw = try await askModel(imagePath: imagePath, description: description) {
            items = parse(raw)
        }
        // 2. Vision 前景实例（640 宽网格）
        let instances = try await Task.detached(priority: .userInitiated) { try instanceMasks(cg, aspect: aspect) }.value
        if items.isEmpty {
            // 没有视觉模型（或它没认出来）：把每个前景实例当一个候选
            let named = instances.enumerated().map { ($0.offset == 0 ? "主体" : "主体 \($0.offset + 1)", $0.element) }
            guard !named.isEmpty else { throw SegError.nothing }
            return named.compactMap { name, m in m.boundingBox().map { Candidate(name: name, box: $0, mask: m, source: "实例分割") } }
        }
        var out: [Candidate] = []
        var duplicates: [String] = []
        for (name, box, point) in items {
            let union = RegionMask(aspect: aspect)
            var used = 0
            for inst in instances {
                guard let ib = inst.boundingBox() else { continue }
                let inter = ib.intersection(box)
                guard !inter.isNull else { continue }
                let fracInside = (inter.width * inter.height) / max(ib.width * ib.height, 1e-6)
                let fracOfBox = (inter.width * inter.height) / max(box.width * box.height, 1e-6)
                if fracInside > 0.5 || fracOfBox > 0.5 {
                    union.setPixels(zip(union.pixels, inst.pixels).map { max($0, $1) })
                    used += 1
                }
            }
            if used > 0 {
                clip(union, to: box.insetBy(dx: -0.03, dy: -0.03))
                // 和前面认出的某样几乎是同一块（Vision 把前景并成一个实例时常见，比如人前面的细藤蔓）→ 不重复给，留给用户手动圈
                if out.contains(where: { $0.source == "实例分割" && union.overlapRatio(with: $0.mask) > 0.8 }) {
                    duplicates.append(name)
                    continue
                }
                out.append(Candidate(name: name, box: box, mask: union, source: "实例分割"))
                continue
            }
            // 天空 / 水 / 树这类非实例：框内魔棒，几乎没选中就退回框
            let w = RegionMask(aspect: aspect)
            w.wand(at: point, source: cg, tolerance: 0.2)
            clip(w, to: box)
            let boxArea = box.width * box.height
            if w.coverage > boxArea * 0.15 {
                out.append(Candidate(name: name, box: box, mask: w, source: "魔棒"))
            } else {
                let b = RegionMask(aspect: aspect)
                b.fill(rect: box)
                out.append(Candidate(name: name, box: box, mask: b, source: "框选"))
            }
        }
        guard !out.isEmpty else { throw SegError.nothing }
        lastMerged = duplicates
        return out
    }

    /// 去掉前景遮挡后，在干净图上重算选区：和原选区重叠的前景实例并起来（手指补全后边缘更准）
    /// 新选区面积和原来差太多（0.6–1.6 倍之外）就保留原选区
    static func refine(_ masks: [RegionMask], on imagePath: String) -> [RegionMask] {
        guard let cg = NSImage(contentsOfFile: imagePath)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let first = masks.first else { return masks }
        let aspect = CGFloat(cg.width) / CGFloat(cg.height)
        guard let instances = try? instanceMasks(cg, aspect: aspect), !instances.isEmpty else { return masks }
        return masks.map { m in
            guard first.width == m.width, instances.first?.width == m.width else { return m }
            let u = RegionMask(aspect: aspect)
            for inst in instances where inst.overlapRatio(with: m) > 0.5 || m.overlapRatio(with: inst) > 0.5 {
                u.setPixels(zip(u.pixels, inst.pixels).map { max($0, $1) })
            }
            let ratio = u.coverage / max(m.coverage, 1e-6)
            NSLog("[Segmenter] 去遮挡后重算选区：%.1f%% → %.1f%%", m.coverage * 100, u.coverage * 100)
            return (0.6...1.6).contains(ratio) ? u : m
        }
    }

    /// 最近一次识别里「和别的东西粘成一块、没法单独分」的名字（界面提示用）
    static var lastMerged: [String] = []

    // MARK: - 视觉模型

    private static func askModel(imagePath: String, description: String) async throws -> String? {
        if let o = detectOverride { return o(description) }
        guard OpenRouterClient.isConfigured, let dataURL = OpenRouterClient.imageDataURL(path: imagePath, maxSide: 1024, quality: 0.85) else { return nil }
        let prompt = """
        用户想把图里的这些东西单独分成图层：「\(description)」。
        请在图中找到用户说的每一样东西（用户说的是一类时，把同类的都框在一起当一样），输出 JSON：
        {"items":[{"name":"简短中文名","box":[x0,y0,x1,y1],"point":[x,y]}]}
        坐标是 0–1000 的归一化整数，原点在左上；box 要紧贴物体边缘；point 是物体内部最有代表性的一点（不要落在边缘）。
        找不到的就不要输出。只输出 JSON。
        """
        let messages: [[String: Any]] = [["role": "user", "content": [
            ["type": "image_url", "image_url": ["url": dataURL]],
            ["type": "text", "text": prompt],
        ]]]
        return try await OpenRouterClient.chat(model: AnnotationService.model, messages: messages, temperature: 0.1, maxTokens: 600)
    }

    static func parse(_ raw: String) -> [(String, CGRect, CGPoint)] {
        guard let json = OpenRouterClient.extractJSON(raw),
              let obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let items = obj["items"] as? [[String: Any]] else { return [] }
        return items.compactMap { it in
            guard let name = it["name"] as? String, let b = it["box"] as? [Double], b.count == 4 else { return nil }
            let x0 = min(b[0], b[2]) / 1000, x1 = max(b[0], b[2]) / 1000, y0 = min(b[1], b[3]) / 1000, y1 = max(b[1], b[3]) / 1000
            let rect = CGRect(x: max(0, x0), y: max(0, y0), width: min(1, x1) - max(0, x0), height: min(1, y1) - max(0, y0))
            guard rect.width > 0.005, rect.height > 0.005 else { return nil }
            let p = (it["point"] as? [Double]).flatMap { $0.count == 2 ? CGPoint(x: $0[0] / 1000, y: $0[1] / 1000) : nil } ?? CGPoint(x: rect.midX, y: rect.midY)
            return (name, rect, p)
        }
    }

    // MARK: - Vision 前景实例 → RegionMask（每个实例一个）

    static func instanceMasks(_ cg: CGImage, aspect: CGFloat) throws -> [RegionMask] {
        let handler = VNImageRequestHandler(cgImage: cg)
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])
        guard let obs = request.results?.first else { return [] }
        let ciContext = CIContext()
        var out: [(RegionMask, Double)] = []
        for inst in obs.allInstances {
            guard let buf = try? obs.generateScaledMaskForImage(forInstances: IndexSet(integer: inst), from: handler) else { continue }
            let grid = RegionMask(aspect: aspect)
            let ci = CIImage(cvPixelBuffer: buf)
            let sx = CGFloat(grid.width) / ci.extent.width, sy = CGFloat(grid.height) / ci.extent.height
            var bytes = [UInt8](repeating: 0, count: grid.width * grid.height)
            ciContext.render(ci.transformed(by: CGAffineTransform(scaleX: sx, y: sy)), toBitmap: &bytes, rowBytes: grid.width,
                             bounds: CGRect(x: 0, y: 0, width: grid.width, height: grid.height), format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
            // CIContext 渲染到位图：行 0 = 顶（同 PersonSplitter.render）
            grid.setPixels(bytes.map { $0 > 127 ? 255 : 0 })
            out.append((grid, grid.coverage))
        }
        return out.sorted { $0.1 > $1.1 }.map(\.0)
    }

    private static func clip(_ m: RegionMask, to box: CGRect) {
        var px = m.pixels
        for y in 0..<m.height { for x in 0..<m.width {
            let u = (Double(x) + 0.5) / Double(m.width), v = (Double(y) + 0.5) / Double(m.height)
            if !box.contains(CGPoint(x: u, y: v)) { px[y * m.width + x] = 0 }
        } }
        m.setPixels(px)
    }
}
