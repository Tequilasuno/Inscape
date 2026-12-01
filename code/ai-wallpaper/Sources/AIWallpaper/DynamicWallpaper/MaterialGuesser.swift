import CoreGraphics
import Foundation

// 材质猜测（规格 §5.2）：用户选完区域后本地猜它是什么，只用来预选「这是什么？」按钮，始终由用户确认。

enum MaterialGuesser {

    struct Stats: Equatable {
        var hue: Double          // 0–360
        var saturation: Double   // 0–1
        var luma: Double         // 0–1
        var surroundLuma: Double // 包围盒外扩 10% 范围内、选区外的平均亮度
        var coverage: Double
        var centerY: Double      // 选区重心 y（0 顶 1 底）
    }

    static func stats(region: RegionMask, source: CGImage) -> Stats? {
        let w = region.width, h = region.height
        guard let rgb = RegionMask.rgbPixels(source, width: w, height: h), let box = region.boundingBox() else { return nil }
        var r = 0.0, g = 0.0, b = 0.0, n = 0.0, cy = 0.0
        var sl = 0.0, sn = 0.0
        let ex = box.insetBy(dx: -box.width * 0.1 - 0.01, dy: -box.height * 0.1 - 0.01)
        let bx0 = max(0, Int(ex.minX * Double(w))), bx1 = min(w - 1, Int(ex.maxX * Double(w)))
        let by0 = max(0, Int(ex.minY * Double(h))), by1 = min(h - 1, Int(ex.maxY * Double(h)))
        for y in 0..<h {
            for x in 0..<w {
                let p = y * w + x, i = p * 4
                let pr = Double(rgb[i]) / 255, pg = Double(rgb[i + 1]) / 255, pb = Double(rgb[i + 2]) / 255
                if region.pixels[p] > 0 {
                    r += pr; g += pg; b += pb; n += 1; cy += Double(y)
                } else if x >= bx0, x <= bx1, y >= by0, y <= by1 {
                    sl += 0.299 * pr + 0.587 * pg + 0.114 * pb; sn += 1
                }
            }
        }
        guard n > 0 else { return nil }
        r /= n; g /= n; b /= n
        let mx = max(r, g, b), mn = min(r, g, b)
        var hue = 0.0
        if mx > mn {
            if mx == r { hue = 60 * ((g - b) / (mx - mn)).truncatingRemainder(dividingBy: 6) }
            else if mx == g { hue = 60 * ((b - r) / (mx - mn) + 2) }
            else { hue = 60 * ((r - g) / (mx - mn) + 4) }
            if hue < 0 { hue += 360 }
        }
        return Stats(hue: hue, saturation: mx > 0 ? (mx - mn) / mx : 0, luma: 0.299 * r + 0.587 * g + 0.114 * b,
                     surroundLuma: sn > 0 ? sl / sn : 0, coverage: region.coverage, centerY: cy / n / Double(h))
    }

    /// 按 lab-presets.materialGuess.rules 顺序匹配，第一条命中即返回；都不中返回 nil（不预选）
    static func guess(_ s: Stats, presets: LabPresets, nearPerson: Bool = false) -> Material? {
        for rule in presets.materialGuess.rules {
            let c = rule.if
            var ok = true
            if let v = c.lumaAbove { ok = ok && s.luma > v }
            if let v = c.coverageBelow { ok = ok && s.coverage < v }
            if let v = c.surroundLumaBelow { ok = ok && s.surroundLuma < v }
            if let range = c.hueRange, range.count == 2 { ok = ok && s.hue >= range[0] && s.hue <= range[1] }
            if let v = c.saturationAbove { ok = ok && s.saturation > v }
            if let v = c.saturationBelow { ok = ok && s.saturation < v }
            if let v = c.centerYAbove { ok = ok && s.centerY > v }
            if let v = c.centerYBelow { ok = ok && s.centerY < v }
            if let v = c.insideOrNearPerson { ok = ok && nearPerson == v }
            if ok, let m = Material(rawValue: rule.material) { return m }
        }
        return nil
    }
}
