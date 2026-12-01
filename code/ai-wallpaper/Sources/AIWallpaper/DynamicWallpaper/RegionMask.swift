import AppKit
import Accelerate
import SpriteKit
import simd

// 区域选择 + 权重图（规格 §三）
// 坐标约定：全部为图片归一化坐标，原点左上；位图内存行 0 = 图片顶行。
// 权重图与背景图都经 SKTexture(cgImage:) 生成，方向天然一致——不做任何手工翻转
// （旧 MaskPainter 的「写入翻 + 显示 downMirrored」组合是 bad case #4 的来源，新系统从根上避免）

final class RegionMask {
    let width: Int
    let height: Int
    private(set) var pixels: [UInt8]           // 0 / 255，行 0 = 顶

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        pixels = [UInt8](repeating: 0, count: width * height)
    }

    /// 按图片宽高比建区域画布（长边 640，足够做区域，计算快）
    convenience init(aspect: CGFloat) {
        let w = 640
        self.init(width: w, height: max(1, Int((CGFloat(w) / max(aspect, 0.1)).rounded())))
    }

    convenience init?(png: Data, aspect: CGFloat) {
        guard let image = NSImage(data: png),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        self.init(aspect: aspect)
        guard let gray = RegionMask.grayPixels(cg, width: width, height: height) else { return nil }
        pixels = gray.map { $0 > 127 ? 255 : 0 }
    }

    var coverage: Double {
        Double(pixels.reduce(0) { $0 + ($1 > 0 ? 1 : 0) }) / Double(pixels.count)
    }

    var isEmpty: Bool { !pixels.contains(where: { $0 > 0 }) }

    // MARK: - 编辑

    /// 点选（魔棒）：从点击处按颜色容差泛洪，选中同一片连通区域
    func wand(at point: CGPoint, source: CGImage, tolerance: Double = 0.16, add: Bool = true) {
        guard let rgb = RegionMask.rgbPixels(source, width: width, height: height) else { return }
        let sx = min(max(Int(point.x * CGFloat(width)), 0), width - 1)
        let sy = min(max(Int(point.y * CGFloat(height)), 0), height - 1)
        let seed = (sy * width + sx) * 4
        let sr = Int(rgb[seed]), sg = Int(rgb[seed + 1]), sb = Int(rgb[seed + 2])
        let limit = Int(tolerance * 255) * Int(tolerance * 255) * 3
        var visited = [Bool](repeating: false, count: width * height)
        var stack = [sy * width + sx]
        visited[stack[0]] = true
        while let p = stack.popLast() {
            pixels[p] = add ? 255 : 0
            let x = p % width, y = p / width
            for (nx, ny) in [(x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)] {
                guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                let q = ny * width + nx
                guard !visited[q] else { continue }
                let i = q * 4
                let dr = Int(rgb[i]) - sr, dg = Int(rgb[i + 1]) - sg, db = Int(rgb[i + 2]) - sb
                if dr * dr + dg * dg + db * db <= limit {
                    visited[q] = true
                    stack.append(q)
                }
            }
        }
    }

    /// 框选：归一化矩形（原点左上）
    func fill(rect: CGRect, add: Bool = true) {
        let x0 = max(0, Int(rect.minX * CGFloat(width))), x1 = min(width, Int(rect.maxX * CGFloat(width)))
        let y0 = max(0, Int(rect.minY * CGFloat(height))), y1 = min(height, Int(rect.maxY * CGFloat(height)))
        guard x1 > x0, y1 > y0 else { return }
        for y in y0..<y1 { for x in x0..<x1 { pixels[y * width + x] = add ? 255 : 0 } }
    }

    /// 补画 / 擦除：圆形笔刷（半径为宽度的比例）
    func brush(at point: CGPoint, radius: CGFloat, add: Bool = true) {
        let cx = point.x * CGFloat(width), cy = point.y * CGFloat(height)
        let r = radius * CGFloat(width)
        let x0 = max(0, Int(cx - r)), x1 = min(width - 1, Int(cx + r))
        let y0 = max(0, Int(cy - r)), y1 = min(height - 1, Int(cy + r))
        guard x1 >= x0, y1 >= y0 else { return }
        for y in y0...y1 { for x in x0...x1 where hypot(CGFloat(x) - cx, CGFloat(y) - cy) <= r {
            pixels[y * width + x] = add ? 255 : 0
        } }
    }

    /// 整体替换像素（同尺寸）
    func setPixels(_ new: [UInt8]) {
        guard new.count == pixels.count else { return }
        pixels = new
    }

    /// 减去另一张遮罩（同宽高比，按归一化坐标对齐）：用于「选区碰到人物 → 去掉人物部分」
    func subtract(_ other: RegionMask) {
        for y in 0..<height {
            let oy = min(other.height - 1, y * other.height / height)
            for x in 0..<width where pixels[y * width + x] > 0 {
                let ox = min(other.width - 1, x * other.width / width)
                if other.pixels[oy * other.width + ox] > 0 { pixels[y * width + x] = 0 }
            }
        }
    }

    /// 重采样到另一张遮罩的网格尺寸（按归一化坐标对齐）
    func resampled(to other: RegionMask) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: other.width * other.height)
        for y in 0..<other.height {
            let sy = min(height - 1, y * height / other.height)
            for x in 0..<other.width {
                out[y * other.width + x] = pixels[sy * width + min(width - 1, x * width / other.width)]
            }
        }
        return out
    }

    /// 与另一张遮罩的重叠占本选区的比例
    func overlapRatio(with other: RegionMask) -> Double {
        var mine = 0, both = 0
        for y in 0..<height {
            let oy = min(other.height - 1, y * other.height / height)
            for x in 0..<width where pixels[y * width + x] > 0 {
                mine += 1
                let ox = min(other.width - 1, x * other.width / width)
                if other.pixels[oy * other.width + ox] > 0 { both += 1 }
            }
        }
        return mine == 0 ? 0 : Double(both) / Double(mine)
    }

    // MARK: - 输出

    func cgImage() -> CGImage? { RegionMask.grayImage(pixels, width: width, height: height) }

    func pngData() -> Data? {
        guard let cg = cgImage() else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }

    /// 画布叠加显示用：选中区为半透明鸢尾紫
    func overlayImage() -> CGImage? {
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for p in 0..<(width * height) where pixels[p] > 0 {
            rgba[p * 4] = 146; rgba[p * 4 + 1] = 129; rgba[p * 4 + 2] = 247; rgba[p * 4 + 3] = 150
        }
        return RegionMask.rgbaImage(&rgba, width: width, height: height)
    }

    // MARK: - 权重图：R = 区域羽化 × 线稿保护；G = 布料锚点（0 固定端 → 1 自由端）

    func weightTexture(source: CGImage, material: Material, anchor anchorPoint: NormPoint? = nil,
                       flowStrokes: [[NormPoint]] = []) -> SKTexture {
        let n = width * height
        // 1) 羽化：三遍盒式模糊 ≈ 高斯；再只保留区域内部（边缘向内渐变到 0）
        var region = pixels
        RegionMask.boxBlur(&region, width: width, height: height, radius: 6)
        RegionMask.boxBlur(&region, width: width, height: height, radius: 6)
        var feather = [Float](repeating: 0, count: n)
        for p in 0..<n where pixels[p] > 0 {
            feather[p] = max(0, (Float(region[p]) / 255 - 0.5) * 2)   // 边缘 0.5 → 0，内部 1 → 1
        }
        // 2) 线稿保护：亮度梯度大 / 深色描线处衰减（灯光材质不位移，不需要）
        var protect = [Float](repeating: 1, count: n)
        if material != .light, let rgb = RegionMask.rgbPixels(source, width: width, height: height) {
            var lum = [Float](repeating: 0, count: n)
            for p in 0..<n { lum[p] = 0.299 * Float(rgb[p * 4]) + 0.587 * Float(rgb[p * 4 + 1]) + 0.114 * Float(rgb[p * 4 + 2]) }
            var edge = [UInt8](repeating: 0, count: n)
            for y in 1..<(height - 1) { for x in 1..<(width - 1) {
                let p = y * width + x
                let gx = lum[p + 1] - lum[p - 1], gy = lum[p + width] - lum[p - width]
                let g = min(1, sqrt(gx * gx + gy * gy) / 56)
                let dark = min(1, max(0, (110 - lum[p]) / 60))
                edge[p] = UInt8(min(1, g * 0.7 + dark * 0.5) * 255)
            } }
            RegionMask.boxBlur(&edge, width: width, height: height, radius: 2)
            for p in 0..<n { protect[p] = 1 - 0.9 * Float(edge[p]) / 255 }
        }
        // 3) 布料锚点：0 = 固定端 → 1 = 自由端
        //    v6：用户点了固定端（引导任务 markClothAnchor）→ 按到锚点的距离归一化；否则沿用包围盒顶 → 底
        var anchor = [Float](repeating: 1, count: n)
        if material == .cloth, let pin = anchorPoint {
            let ax = Float(pin.x) * Float(width), ay = Float(pin.y) * Float(height)
            var maxD: Float = 1
            for p in 0..<n where pixels[p] > 0 {
                maxD = max(maxD, hypot(Float(p % width) - ax, Float(p / width) - ay))
            }
            for p in 0..<n { anchor[p] = min(1, hypot(Float(p % width) - ax, Float(p / width) - ay) / maxD) }
        } else if material == .cloth {
            var top = height, bottom = 0
            for y in 0..<height where pixels[(y * width)..<(y * width + width)].contains(where: { $0 > 0 }) {
                top = min(top, y); bottom = max(bottom, y)
            }
            if bottom > top {
                for y in 0..<height {
                    let s = max(0, min(1, Float(y - top) / Float(bottom - top)))
                    for x in 0..<width { anchor[y * width + x] = s }
                }
            }
        }
        // 4) 流水方向图（M5）：GB = 方向（纹理坐标、y 向上，0.5 = 无方向 → 着色器用全局风向）
        //    方向 = 各笔画线段切线按距离反比加权平均（拐弯处平滑过渡）
        var flowG = [UInt8](repeating: 128, count: n), flowB = [UInt8](repeating: 128, count: n)
        if material == .flow {
            let aspect = Double(width) / Double(max(height, 1))
            var segments: [(SIMD2<Double>, SIMD2<Double>, SIMD2<Double>)] = []      // a, b, 单位切线（等比空间）
            for stroke in flowStrokes {
                var last: SIMD2<Double>?
                for pt in stroke {
                    let q = SIMD2<Double>(pt.x * aspect, pt.y)
                    if let a = last, simd_distance(a, q) > 0.01 {
                        segments.append((a, q, simd_normalize(q - a)))
                        last = q
                    } else if last == nil { last = q }
                }
            }
            if !segments.isEmpty {
                for p in 0..<n where pixels[p] > 0 || feather[p] > 0 {
                    let v = SIMD2<Double>((Double(p % width) + 0.5) / Double(width) * aspect, (Double(p / width) + 0.5) / Double(height))
                    var acc = SIMD2<Double>(0, 0)
                    for (a, b, tangent) in segments {
                        let ab = b - a
                        let t = max(0, min(1, simd_dot(v - a, ab) / max(simd_length_squared(ab), 1e-9)))
                        let d = simd_distance(v, a + ab * t)
                        acc += tangent / (d * d + 1e-4)
                    }
                    let len = simd_length(acc)
                    guard len > 0 else { continue }
                    let dir = acc / len
                    flowG[p] = UInt8(max(0, min(255, (dir.x * 0.5 + 0.5) * 255)))
                    flowB[p] = UInt8(max(0, min(255, (-dir.y * 0.5 + 0.5) * 255)))   // 图片 y 向下 → 纹理 y 向上
                }
            }
        }
        var rgba = [UInt8](repeating: 255, count: n * 4)
        for p in 0..<n {
            rgba[p * 4] = UInt8(max(0, min(1, feather[p] * protect[p])) * 255)
            rgba[p * 4 + 1] = material == .flow ? flowG[p] : UInt8(anchor[p] * 255)
            rgba[p * 4 + 2] = material == .flow ? flowB[p] : 0
        }
        guard let image = RegionMask.rgbaImage(&rgba, width: width, height: height) else { return SKTexture() }
        let texture = SKTexture(cgImage: image)
        texture.filteringMode = .linear
        return texture
    }

    // MARK: - 位图工具（行 0 = 顶；CGContext 绘制后内存即为此序）

    static func rgbPixels(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var buf = [UInt8](repeating: 0, count: width * height * 4)
        guard let ctx = CGContext(data: &buf, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buf
    }

    static func grayPixels(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var buf = [UInt8](repeating: 0, count: width * height)
        guard let ctx = CGContext(data: &buf, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buf
    }

    static func grayImage(_ pixels: [UInt8], width: Int, height: Int) -> CGImage? {
        var copy = pixels
        return copy.withUnsafeMutableBytes { ptr in
            CGContext(data: ptr.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage()
        }
    }

    static func rgbaImage(_ rgba: inout [UInt8], width: Int, height: Int) -> CGImage? {
        rgba.withUnsafeMutableBytes { ptr in
            CGContext(data: ptr.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
    }

    static func boxBlur(_ buf: inout [UInt8], width: Int, height: Int, radius: Int) {
        let size = UInt32(radius * 2 + 1)
        var out = buf
        buf.withUnsafeMutableBytes { src in
            out.withUnsafeMutableBytes { dst in
                var s = vImage_Buffer(data: src.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
                var d = vImage_Buffer(data: dst.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
                for _ in 0..<3 {
                    vImageBoxConvolve_Planar8(&s, &d, nil, 0, 0, size, size, 0, vImage_Flags(kvImageEdgeExtend))
                    swap(&s, &d)
                }
            }
        }
        // 三遍后结果在 s 指向的缓冲：奇数次交换 → 位于 out
        buf = out
    }
}
