import AppKit
import SpriteKit

// WE 复刻验收 · 元素模式（没有效果遮罩的多图层壁纸，如芙莉莲）
// 区域 = 场景里对应图层的绘制节点四角换到屏幕坐标后填成多边形（480×270，行 0 = 顶部）
// 鼠标轨迹：从录屏里认——「这一帧很暗、但中位帧里不暗」的像素团就是鼠标指针（黑边箭头），取团的左上角当指针尖
// 每个元素一项：构图色彩 / 音频条 / 武器与音频环（含旋转周期）/ Frieren 文字 / 人物 / 时钟 / 背景（雪）/ 鼠标附近（拖尾 + 苍月草）

extension WEReplicaTest {

    static let elementGroups: [(String, [String])] = [
        ("音频条", ["音条（上）", "音条（下）"]),
        ("武器与音频环", ["huan01", "huan02", "huan03", "huan04", "mu1", "mu2", "mu3", "mu4", "芙莉莲法杖cs2", "xinmeier", "feilun", "xiutaerke"]),
        ("Frieren 文字", ["上1", "上2", "下1", "下2"]),
        ("人物", ["左马尾", "右马尾", "右耳", "左耳", "脖子", "脸", "芙莉莲身体", "芙莉莲头"]),
        ("时钟", ["Clock上", "Clock下"]),
    ]

    /// 图层名 → 屏幕多边形掩码（480×270）
    @MainActor
    static func elementMasks(scene: WEPlayerScene) -> [String: [Bool]] {
        let W = Frames.sw, H = Frames.sh
        var out: [String: [Bool]] = [:]
        func nodes(named name: String) -> [SKNode] {
            var found: [SKNode] = []
            scene.enumerateChildNodes(withName: "//\(name)") { n, _ in found.append(n) }
            return found
        }
        for (group, names) in elementGroups {
            var mask = [Bool](repeating: false, count: W * H)
            for name in names {
                for container in nodes(named: name) {
                    for child in container.children {
                        let rect: CGRect
                        if let s = child as? SKSpriteNode {
                            rect = CGRect(x: -s.size.width * s.anchorPoint.x, y: -s.size.height * s.anchorPoint.y, width: s.size.width, height: s.size.height)
                        } else if child is SKLabelNode {
                            rect = child.calculateAccumulatedFrame().offsetBy(dx: -child.position.x, dy: -child.position.y)
                        } else { continue }
                        let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                                       CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
                            .map { child.convert($0, to: scene) }
                            .map { CGPoint(x: $0.x / scene.size.width * CGFloat(W), y: (1 - $0.y / scene.size.height) * CGFloat(H)) }
                        fillPolygon(corners, into: &mask, W, H)
                    }
                }
            }
            out[group] = mask
        }
        return out
    }

    private static func fillPolygon(_ pts: [CGPoint], into mask: inout [Bool], _ W: Int, _ H: Int) {
        let minY = max(0, Int(floor(pts.map(\.y).min() ?? 0))), maxY = min(H - 1, Int(ceil(pts.map(\.y).max() ?? 0)))
        guard minY <= maxY else { return }
        for y in minY...maxY {
            let fy = CGFloat(y) + 0.5
            var xs: [CGFloat] = []
            for i in pts.indices {
                let a = pts[i], b = pts[(i + 1) % pts.count]
                if (a.y <= fy && b.y > fy) || (b.y <= fy && a.y > fy) { xs.append(a.x + (fy - a.y) / (b.y - a.y) * (b.x - a.x)) }
            }
            xs.sort()
            var k = 0
            while k + 1 < xs.count {
                let x0 = max(0, Int(xs[k])), x1 = min(W - 1, Int(xs[k + 1]))
                if x0 <= x1 { for x in x0...x1 { mask[y * W + x] = true } }
                k += 2
            }
        }
    }

    /// 录屏里的鼠标轨迹（归一化，原点左下）；认不出的帧沿用上一帧
    static func cursorTrack(_ f: Frames) -> [CGPoint] {
        let W = Frames.sw, H = Frames.sh, n = f.count
        guard n > 0 else { return [] }
        // 中位帧（抽 40 帧）
        let pick = stride(from: 0, to: n, by: max(1, n / 40)).map { $0 }
        var median = [UInt8](repeating: 0, count: W * H)
        var col = [UInt8](repeating: 0, count: pick.count)
        for p in 0..<(W * H) {
            for (k, i) in pick.enumerated() { col[k] = f.small[i][p] }
            col.sort()
            median[p] = col[col.count / 2]
        }
        var track: [CGPoint] = []
        var last = CGPoint(x: 0.5, y: 0.5)
        for i in 0..<n {
            var best: (Int, Int)? = nil
            var count = 0
            for y in 0..<Int(Double(H) * 0.96) {
                for x in 0..<W {
                    let p = y * W + x
                    if f.small[i][p] < 70 && median[p] > 120 {
                        count += 1
                        if best == nil || x + y < best!.0 + best!.1 { best = (x, y) }
                    }
                }
            }
            if let b = best, count >= 3, count < 400 {
                last = CGPoint(x: (Double(b.0) + 0.5) / Double(W), y: 1 - (Double(b.1) + 0.5) / Double(H))
            }
            track.append(last)
        }
        return track
    }

    /// 元素模式指标
    static func evaluateElements(ref: Frames, ours: Frames, masks: [String: [Bool]], valid: [Bool], out: URL) -> [Item] {
        let n = min(ref.count, ours.count)
        let P = Frames.sw * Frames.sh
        func motion(_ f: Frames) -> [Float] {
            var m = [Float](repeating: 0, count: P)
            for i in 1..<n { for p in 0..<P { m[p] += abs(Float(f.small[i][p]) - Float(f.small[i - 1][p])) } }
            return m.map { $0 / Float(n - 1) }
        }
        let mr = motion(ref), mo = motion(ours)
        Metrics.saveHeat(mr, mo, to: out.appendingPathComponent("运动热力图（左录屏 右我们）.png"))
        func mean(_ v: [Float], _ mask: [Bool]) -> Double {
            var s = 0.0, c = 0
            for p in 0..<v.count where mask[p] { s += Double(v[p]); c += 1 }
            return c > 0 ? s / Double(c) : 0
        }
        func corr(_ a: [Float], _ b: [Float], _ mask: [Bool]) -> Double {
            let ma = mean(a, mask), mb = mean(b, mask)
            var sab = 0.0, saa = 0.0, sbb = 0.0
            for p in 0..<a.count where mask[p] {
                let da = Double(a[p]) - ma, db = Double(b[p]) - mb
                sab += da * db; saa += da * da; sbb += db * db
            }
            return sab / max((saa * sbb).squareRoot(), 1e-9)
        }
        let grayMean: (Frames) -> [Float] = { f in (0..<P).map { 0.299 * f.meanRGB[$0 * 3] + 0.587 * f.meanRGB[$0 * 3 + 1] + 0.114 * f.meanRGB[$0 * 3 + 2] } }
        let gr = grayMean(ref), go = grayMean(ours)
        var items: [Item] = []
        // 1 构图与色彩
        let c1 = corr(go, gr, valid)
        var mad = 0.0, cnt = 0
        for p in 0..<P where valid[p] { for c in 0..<3 { mad += Double(abs(ours.meanRGB[p * 3 + c] - ref.meanRGB[p * 3 + c])) }; cnt += 3 }
        mad /= Double(max(cnt, 1))
        items.append(Item(name: "构图与色彩（平均帧相关 ≥0.95 且平均色差 ≤6）", pass: c1 >= 0.95 && mad <= 6, ours: mad, ref: c1,
                          rule: String(format: "相关 %.3f · 色差 %.2f", c1, mad)))
        // 2–6 各元素：运动强度比值 + 外观（平均帧相关）
        var union = [Bool](repeating: false, count: P)
        for (group, _) in elementGroups {
            guard let m0 = masks[group] else { continue }
            let m = zip(m0, valid).map { $0 && $1 }
            for p in 0..<P where m[p] { union[p] = true }
            let o = mean(mo, m), r = mean(mr, m)
            let ratio = o / max(r, 1e-9)
            let look = corr(go, gr, m)
            let moving = r > 0.6                                       // 录屏里这个元素在动
            let pass = (moving ? (ratio >= 0.75 && ratio <= 1.33) : o < max(0.6, r * 1.5)) && look >= 0.85
            items.append(Item(name: "\(group)（运动比值 0.75–1.33，外观相关 ≥0.85）", pass: pass, ours: o, ref: r,
                              rule: String(format: "运动 我们 %.2f / 录屏 %.2f = %.2f · 外观相关 %.3f", o, r, ratio, look)))
        }
        // 7 背景（雪）：其余区域
        let bg = zip(union, valid).map { !$0 && $1 }
        let ob = mean(mo, bg), rb = mean(mr, bg)
        items.append(Item(name: "背景飘雪（运动比值 0.75–1.33）", pass: ob / max(rb, 1e-9) >= 0.75 && ob / max(rb, 1e-9) <= 1.33, ours: ob, ref: rb,
                          rule: String(format: "比值 %.2f", ob / max(rb, 1e-9))))
        // 8 武器环旋转周期（帧自相似：区域内 |帧 i − 帧 i+lag| 的最小处）
        if let wm = masks["武器与音频环"] {
            let m = zip(wm, valid).map { $0 && $1 }
            let pr = selfSimilarPeriod(ref, m, n), po = selfSimilarPeriod(ours, m, n)
            items.append(Item(name: "武器旋转周期（±10%）", pass: pr > 0 && abs(po - pr) <= 0.1 * pr, ours: po, ref: pr, rule: "秒"))
        }
        return items
    }

    /// 区域内画面「多久回到原样」：lag ∈ [2s, 12s] 里平均帧差最小的 lag
    static func selfSimilarPeriod(_ f: Frames, _ mask: [Bool], _ n: Int) -> Double {
        let idx = (0..<mask.count).filter { mask[$0] }
        guard !idx.isEmpty else { return 0 }
        var best = 0, bestV = Double.infinity
        for lag in 30...min(180, n - 30) {
            var s = 0.0, c = 0
            for i in stride(from: 0, to: n - lag, by: 3) {
                for p in stride(from: 0, to: idx.count, by: 4) { s += Double(abs(Int(f.small[i][idx[p]]) - Int(f.small[i + lag][idx[p]]))); c += 1 }
            }
            let v = s / Double(max(c, 1))
            if v < bestV { bestV = v; best = lag }
        }
        return Double(best) / 15
    }
}
