import AppKit
import CoreGraphics

// AI 精细分层（实验室引导流程规格「AI 精细分层」节；v3 §7.1 标准档；实测见 build-greenscreen-spike/v7、v8）
// 透明人物按原位置贴到原图尺寸的纯绿画布 → 4 次改图并发（后发 / 身体 / 脸 / 前发）→ 绿幕抠像
// → 原图看得见的像素归给「最前面」覆盖它的层并取原图颜色，模型补画的只用在被挡住的地方
// → 前发按天然发缝切成头顶发根 + 几束 → 质检（每层对齐误差、脸部单独比对）→ 写部件 PNG
// 计费由调用方负责：只有返回成功才计入

enum FineSplitService {

    enum FineError: LocalizedError {
        case loadFailed, emptyLayer(String), misaligned(String, Double)
        var errorDescription: String? {
            switch self {
            case .loadFailed: return "图片读取失败"
            case .emptyLayer(let n): return "\(n)没提取出来"
            case .misaligned(let n, let d): return String(format: "%@和原图对不上（色差 %.0f）", n, d)
            }
        }
    }

    enum Extract: String, CaseIterable { case backHair, body, face, frontHair }

    /// 自测注入：给定部件名与输入图路径，返回「改图结果」路径（不调接口、不花钱）
    static var editOverride: ((Extract, String) async throws -> String)?
    /// 最近一次的改图结果与质检数字（实测 / 日志用；失败时也会留下）
    static var lastEdits: [Extract: String] = [:]
    static var lastQC: [String: Double] = [:]

    struct Config {
        var prompts: [Extract: String] = [:]
        var qcMaxColorDiff = 30.0
        var qcMaxFaceDiff = 30.0
        var ownMatchDiff = 40.0            // 归属时「这层画的就是这个像素」的色差门槛
        var maxStrands = 5
        var sway: [String: [Double]] = ["backHair": [20, 0, 1.5], "side": [14, 0.4, 1.4], "bang": [5, 0.2, 1.2]]

        init(raw: [String: Any]?) {
            guard let raw else { return }
            for e in Extract.allCases { if let p = (raw["prompts"] as? [String: Any])?[e.rawValue] as? String { prompts[e] = p } }
            qcMaxColorDiff = raw["qcMaxColorDiff"] as? Double ?? qcMaxColorDiff
            qcMaxFaceDiff = raw["qcMaxFaceDiff"] as? Double ?? qcMaxFaceDiff
            ownMatchDiff = raw["ownMatchDiff"] as? Double ?? ownMatchDiff
            maxStrands = raw["maxStrands"] as? Int ?? maxStrands
            if let s = raw["sway"] as? [String: Any] {
                for (k, v) in s { if let arr = v as? [Double], arr.count == 3 { sway[k] = arr } }
            }
        }
    }

    /// 调接口的次数（计费用）
    static let callCount = Extract.allCases.count

    static func split(originalPath: String, person: PersonLayer, config: Config) async throws -> [FinePart] {
        let dir = URL(fileURLWithPath: person.cutoutPath).deletingLastPathComponent()
        let input = try makeGreenInput(originalPath: originalPath, person: person, to: dir.appendingPathComponent("fine-input.png"))
        // 4 次改图并发
        let results = try await withThrowingTaskGroup(of: (Extract, String).self) { group -> [Extract: String] in
            for e in Extract.allCases {
                group.addTask {
                    if let override = editOverride { return (e, try await override(e, input)) }
                    let prompt = config.prompts[e] ?? ""
                    return (e, try await ImageGenService.edit(imagePath: input, prompt: prompt).path)
                }
            }
            var out: [Extract: String] = [:]
            for try await (e, path) in group { out[e] = path }
            return out
        }
        lastEdits = results
        return try await Task.detached(priority: .userInitiated) {
            try compose(results: results, person: person, originalPath: originalPath, dir: dir, config: config)
        }.value
    }

    // MARK: - 输入：透明人物贴到原图尺寸的纯绿画布

    private static func makeGreenInput(originalPath: String, person: PersonLayer, to url: URL) throws -> String {
        guard let orig = NSImage(contentsOfFile: originalPath)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let cut = NSImage(contentsOfFile: person.cutoutPath)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let ctx = CGContext(data: nil, width: orig.width, height: orig.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw FineError.loadFailed
        }
        let W = CGFloat(orig.width), H = CGFloat(orig.height), r = person.rect
        ctx.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.draw(cut, in: CGRect(x: r.x * W, y: (1 - r.y - r.height) * H, width: r.width * W, height: r.height * H))   // CG 原点左下
        guard let image = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw FineError.loadFailed
        }
        try png.write(to: url)
        return url.path
    }

    // MARK: - 合成

    /// RGBA 浮点缓冲（行 0 = 顶）
    private struct Plane {
        let w: Int, h: Int
        var rgba: [Float]
        func alpha(_ p: Int) -> Float { rgba[p * 4 + 3] }
    }

    /// 读取一张图，缩放到原图尺寸后裁出人物范围（与人物裁切图同尺寸）
    private static func cropPlane(_ path: String, origSize: CGSize, rect: NormRect, w: Int, h: Int) -> Plane? {
        guard let cg = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        // 整图缩到「原图尺寸」后取 rect 部分 ⇔ 直接把整图画到偏移后的位置
        let scaleX = CGFloat(w) / CGFloat(rect.width), scaleY = CGFloat(h) / CGFloat(rect.height)
        let full = CGRect(x: -CGFloat(rect.x) * scaleX, y: -(1 - CGFloat(rect.y) - CGFloat(rect.height)) * scaleY, width: scaleX, height: scaleY)
        ctx.draw(cg, in: full)
        _ = origSize
        return Plane(w: w, h: h, rgba: buf.map { Float($0) / 255 })
    }

    /// 绿幕抠像（v8 key()）：alpha = 1 − clamp((g − max(r,b) − 10/255) / (50/255))；去溢色：绿压到 r、b 均值
    private static func key(_ plane: inout Plane) {
        for p in 0..<(plane.w * plane.h) {
            let i = p * 4
            let r = plane.rgba[i], g = plane.rgba[i + 1], b = plane.rgba[i + 2]
            let greenness = g - max(r, b)
            plane.rgba[i + 3] = 1 - min(1, max(0, (greenness - 10.0 / 255) / (50.0 / 255)))
            if g > (r + b) / 2 { plane.rgba[i + 1] = (r + b) / 2 }
        }
    }

    private static func compose(results: [Extract: String], person: PersonLayer, originalPath: String,
                                dir: URL, config: Config) throws -> [FinePart] {
        guard let cut = NSImage(contentsOfFile: person.cutoutPath)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let origSize = NSImage(contentsOfFile: originalPath)?.size else { throw FineError.loadFailed }
        let w = cut.width, h = cut.height, n = w * h
        // 原图人物（裁切图）：颜色 = 原图，alpha = 人物遮罩
        var orig = [UInt8](repeating: 0, count: n * 4)
        guard let octx = CGContext(data: &orig, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw FineError.loadFailed
        }
        octx.draw(cut, in: CGRect(x: 0, y: 0, width: w, height: h))
        // 预乘 → 直通
        var O = [Float](repeating: 0, count: n * 4)
        for p in 0..<n {
            let a = Float(orig[p * 4 + 3]) / 255
            O[p * 4 + 3] = a
            if a > 0 { for c in 0..<3 { O[p * 4 + c] = min(1, Float(orig[p * 4 + c]) / 255 / a) } }
        }

        // 4 层：前发 > 脸 > 身体 > 后发（前后顺序）
        let order: [Extract] = [.frontHair, .face, .body, .backHair]
        var planes: [Extract: Plane] = [:]
        for e in order {
            guard let path = results[e], var plane = cropPlane(path, origSize: origSize, rect: person.rect, w: w, h: h) else {
                throw FineError.loadFailed
            }
            key(&plane)
            planes[e] = plane
        }

        // 归属：可见像素归给最前面覆盖它的层；都不覆盖的归身体（手、手臂等）
        // 例外——光头：脸层的头顶是按提示词「编」出来的，会盖住整个头顶；原图头顶两侧露出的其实是后发，
        // 只看覆盖会被错算成脸（2026-11-19 真实接口：脸色差 48）→ 脸层在这里颜色对不上、而后面某层对得上时，让给后面那层
        // 只对脸放宽：前发 / 身体是照原样保留的，边缘有点色差也该归它（放宽后发梢边缘会被后发抢走，一束头发分到两层各摆各的）
        // 与渲染一致：每层只画自己拥有的像素和被前面层拥有的像素（finalLayer），后面层拥有的地方前面层透明
        var owner = [Int8](repeating: -1, count: n)
        let tol = Float(config.ownMatchDiff / 255 * 3)
        let faceIndex = order.firstIndex(of: .face)!
        func matches(_ k: Int, _ p: Int) -> Bool {
            let pl = planes[order[k]]!
            return (0..<3).reduce(Float(0)) { $0 + abs(pl.rgba[p * 4 + $1] - O[p * 4 + $1]) } < tol
        }
        for p in 0..<n where O[p * 4 + 3] > 0.5 {
            guard let first = order.indices.first(where: { planes[order[$0]]!.alpha(p) > 0.5 }) else {
                owner[p] = Int8(order.firstIndex(of: .body)!); continue
            }
            if first == faceIndex, !matches(first, p),
               let behind = order.indices.first(where: { $0 > first && planes[order[$0]]!.alpha(p) > 0.5 && matches($0, p) }) {
                owner[p] = Int8(behind)
            } else {
                owner[p] = Int8(first)
            }
        }

        // 质检：每层在自己拥有的像素上，提取色与原图色的平均差（模型挪了位置 / 重画了 → 差大）
        let names: [Extract: String] = [.frontHair: "前发", .face: "脸", .body: "身体", .backHair: "后发"]
        var totalDiff = 0.0, totalCount = 0
        lastQC = [:]
        for (k, e) in order.enumerated() {
            var sum = 0.0, cnt = 0
            let pl = planes[e]!
            for p in 0..<n where owner[p] == Int8(k) && pl.alpha(p) > 0.5 {
                for c in 0..<3 { sum += Double(abs(pl.rgba[p * 4 + c] - O[p * 4 + c])) * 255 / 3 }
                cnt += 1
            }
            if (e == .face || e == .body) && cnt < n / 200 { throw FineError.emptyLayer(names[e]!) }
            guard cnt > 0 else { continue }
            let d = sum / Double(cnt)
            lastQC[names[e]!] = d
            NSLog("[FineSplit] 质检 %@ 色差 %.1f（%d 像素）", names[e]!, d, cnt)
            let limit = e == .face ? config.qcMaxFaceDiff : config.qcMaxColorDiff
            if d > limit { throw FineError.misaligned(names[e]!, d) }
            totalDiff += sum; totalCount += cnt
        }
        if totalCount > 0 { lastQC["整体"] = totalDiff / Double(totalCount) }
        if totalCount > 0, totalDiff / Double(totalCount) > config.qcMaxColorDiff {
            throw FineError.misaligned("整体", totalDiff / Double(totalCount))
        }

        // 每层最终像素：自己拥有的 → 原图色；被前面的层挡住的 → 模型补画色；原轮廓外 → 透明（不改人物外形）
        func finalLayer(_ k: Int) -> [Float] {
            let e = order[k], pl = planes[e]!
            var out = [Float](repeating: 0, count: n * 4)
            for p in 0..<n {
                let o = owner[p]
                if o == Int8(k) {
                    for c in 0..<4 { out[p * 4 + c] = O[p * 4 + c] }
                } else if o >= 0, o < Int8(k), pl.alpha(p) > 0.5 {
                    for c in 0..<3 { out[p * 4 + c] = pl.rgba[p * 4 + c] }
                    out[p * 4 + 3] = pl.alpha(p)
                }
            }
            return out
        }

        var parts: [FinePart] = []
        func bounds(_ layer: [Float]) -> (Double, Double)? {
            var top = h, bot = -1
            for y in 0..<h { for x in stride(from: 0, to: w, by: 2) where layer[(y * w + x) * 4 + 3] > 0.5 { top = min(top, y); bot = max(bot, y); break } }
            return bot >= top ? (Double(top) / Double(h), Double(bot) / Double(h)) : nil
        }
        func write(_ layer: [Float], _ name: String) throws -> String {
            var bytes = [UInt8](repeating: 0, count: n * 4)
            for p in 0..<n {
                let a = max(0, min(1, layer[p * 4 + 3]))
                for c in 0..<3 { bytes[p * 4 + c] = UInt8(max(0, min(1, layer[p * 4 + c])) * a * 255) }   // 预乘
                bytes[p * 4 + 3] = UInt8(a * 255)
            }
            let url = dir.appendingPathComponent("fine-\(name).png")
            guard let image = RegionMask.rgbaImage(&bytes, width: w, height: h),
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw FineError.loadFailed }
            try png.write(to: url)
            return url.path
        }

        let back = finalLayer(3), body = finalLayer(2), face = finalLayer(1), front = finalLayer(0)
        if let b = bounds(back) { parts.append(FinePart(role: .backHair, path: try write(back, "backHair"), top: b.0, bottom: b.1, sway: config.sway["backHair"])) }
        if let b = bounds(body) { parts.append(FinePart(role: .body, path: try write(body, "body"), top: b.0, bottom: b.1)) }
        let faceBox = bounds(face)
        if let b = faceBox { parts.append(FinePart(role: .face, path: try write(face, "face"), top: b.0, bottom: b.1)) }
        parts += try splitFrontHair(front, w: w, h: h, faceXRange: xRange(face, w: w, h: h), config: config, write: write)
        return parts
    }

    private static func xRange(_ layer: [Float], w: Int, h: Int) -> ClosedRange<Double>? {
        var x0 = w, x1 = -1
        for y in stride(from: 0, to: h, by: 2) { for x in 0..<w where layer[(y * w + x) * 4 + 3] > 0.5 { x0 = min(x0, x); x1 = max(x1, x) } }
        return x1 >= x0 ? Double(x0) / Double(w)...Double(x1) / Double(w) : nil
    }

    /// 前发 → 头顶发根 + 最多 maxStrands 束：发根 = 前发上部 22%；下部按列 alpha 和的低谷（天然发缝）切开
    /// 一律硬切：分层后按「上层盖下层」合成，交界处两层各占一部分透明度会凑不满（a + b(1−a) < 1），后面的额头会透出一条浅色带
    /// （2026-11-19 自测截图）。硬切本身不会撕开：每束顶端摆幅为 0（越往下越大），切口又在发缝的低谷上；切口两侧各重叠 ov 像素防采样亮线
    private static func splitFrontHair(_ front: [Float], w: Int, h: Int, faceXRange: ClosedRange<Double>?, config: Config,
                                       write: ([Float], String) throws -> String) throws -> [FinePart] {
        var top = h, bot = -1
        for y in 0..<h { for x in 0..<w where front[(y * w + x) * 4 + 3] > 0.5 { top = min(top, y); bot = max(bot, y); break } }
        guard bot > top + 4 else { return [] }
        let crownY = top + Int(Double(bot - top) * 0.22)
        // 下部列和
        var col = [Double](repeating: 0, count: w)
        for y in crownY..<bot { for x in 0..<w { col[x] += Double(front[(y * w + x) * 4 + 3]) } }
        let rad = max(1, w / 100)
        var smooth = col
        for x in 0..<w { var s = 0.0, c = 0.0; for k in max(0, x - rad)...min(w - 1, x + rad) { s += col[k]; c += 1 }; smooth[x] = s / c }
        let peak = smooth.max() ?? 0
        guard peak > 0 else { return [] }
        // 低谷：局部最小且 < 30% 峰值；两侧都有头发才算发缝
        var cuts: [Int] = []
        var x = 1
        while x < w - 1 {
            if smooth[x] < peak * 0.3, smooth[x] <= smooth[x - 1], smooth[x] <= smooth[x + 1] {
                let left = smooth[..<x].max() ?? 0, right = smooth[(x + 1)...].max() ?? 0
                if left > peak * 0.35, right > peak * 0.35 { cuts.append(x); x += rad * 3; continue }
            }
            x += 1
        }
        // 段 → 去掉几乎没头发的段，超过上限时合并最小的相邻段
        var edges = [0] + cuts + [w]
        func mass(_ a: Int, _ b: Int) -> Double { col[a..<b].reduce(0, +) }
        while edges.count - 1 > config.maxStrands {
            var bestI = 1, bestM = Double.infinity
            for i in 1..<(edges.count - 1) { let m = mass(edges[i - 1], edges[i + 1]); if m < bestM { bestM = m; bestI = i } }
            edges.remove(at: bestI)
        }
        let segments = zip(edges, edges.dropFirst()).map { ($0, $1) }.filter { mass($0.0, $0.1) > peak * 2 }

        var parts: [FinePart] = []
        // 硬切的切口两侧各多带 ov 像素（颜色就是原前发，重叠处看不出）：
        // 贴图线性采样会把切口那一像素跟透明混一半，两块都半透明 → 合起来盖不满，出现 1px 亮线（2026-11-19 放大截图）
        let ov = max(2, w / 400)
        func crownWeight(_ y: Int) -> Float { y < crownY + ov ? 1 : 0 }
        // 发根
        var crown = [Float](repeating: 0, count: w * h * 4)
        for y in 0..<h { let cw = crownWeight(y); guard cw > 0 else { continue }
            for x in 0..<w { let i = (y * w + x) * 4; for c in 0..<3 { crown[i + c] = front[i + c] }; crown[i + 3] = front[i + 3] * cw } }
        parts.append(FinePart(role: .crown, path: try write(crown, "crown"), top: Double(top) / Double(h), bottom: Double(crownY) / Double(h)))
        // 各束：被丢弃的稀疏段（几乎没头发）并给最近的段，保证每一列都有归属
        var owners = [Int](repeating: 0, count: w)
        for x in 0..<w {
            owners[x] = segments.indices.min { a, b in
                let da = x < segments[a].0 ? segments[a].0 - x : (x >= segments[a].1 ? x - segments[a].1 + 1 : 0)
                let db = x < segments[b].0 ? segments[b].0 - x : (x >= segments[b].1 ? x - segments[b].1 + 1 : 0)
                return da < db
            } ?? 0
        }
        let segWeights = segments.indices.map { k in
            (0..<w).map { x in (max(0, x - ov)...min(w - 1, x + ov)).contains { owners[$0] == k } ? Float(1) : Float(0) }
        }
        for (k, s) in segments.enumerated() {
            var strand = [Float](repeating: 0, count: w * h * 4)
            for y in 0..<h {
                guard y >= crownY - ov else { continue }
                for x in 0..<w {
                    let wgt = segWeights[k][x]
                    guard wgt > 0 else { continue }
                    let i = (y * w + x) * 4
                    for c in 0..<3 { strand[i + c] = front[i + c] }
                    strand[i + 3] = front[i + 3] * wgt
                }
            }
            // 在脸的横向范围内 = 刘海（小摆），否则 = 侧垂发（大摆）
            let cx = Double(s.0 + s.1) / 2 / Double(w)
            let isBang = faceXRange.map { $0.contains(cx) } ?? false
            var sway = config.sway[isBang ? "bang" : "side"] ?? [6, 0, 1.3]
            sway[1] += Double(k) * 0.45                       // 相邻几束相位错开
            parts.append(FinePart(role: .strand, path: try write(strand, "strand\(k)"),
                                  top: Double(crownY) / Double(h), bottom: Double(bot) / Double(h), sway: sway))
        }
        return parts
    }
}
