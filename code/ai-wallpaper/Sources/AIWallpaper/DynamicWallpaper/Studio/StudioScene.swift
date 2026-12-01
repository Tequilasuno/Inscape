import AppKit
import SpriteKit

// 工作室工程 → 播放场景：转成内存里的 WEScene（图片层 + 效果栈），交给 WE 播放器；飘落特效层 / 整层漂浮旋转用每帧回调做
// 动效映射（参数区间参照精灵壁纸 2361311395 的实测值，强度 / 速度 0–1 在区间里插值）：
//   呼吸 = foliagesway 整层同相位（phase 0、scale 0）；微风摆动 = foliagesway 按位置 + 噪声错相
//   飘动 = shake + 自动生成的方向图（上端固定、越往下越大）与相位图；光影 = godrays；滚动 = scroll
//   漂浮 / 旋转 = 整层节点运动（不走着色器，边缘不会被拉伸）
// 工具贴图（噪声 / 云纹）本机生成，不用 WE 自带的

enum StudioScene {

    static func build(_ p: StudioProject, viewSize: CGSize) -> WEPlayerScene {
        let W = p.screenWidth, H = p.screenHeight
        var layers: [WEScene.Layer] = []
        var floats: [(Int, StudioEffect)] = []
        var spins: [(Int, StudioEffect)] = []
        var particleLayers: [(Int, StudioLayer)] = []
        var eyelids: [(Int, StudioEffect, UInt64)] = []
        for (z, l) in p.layers.enumerated() {
            let id = z + 1
            if l.kind == .particles { particleLayers.append((z, l)); continue }
            guard let img = l.imagePath else { continue }
            let r = l.rect.cgRect
            // 背景放大一点点：鼠标景深平移时边缘不露底
            let overscan = l.kind == .background ? 1.04 : 1.0
            let size = SIMD2(r.width * W * overscan, r.height * H * overscan)
            let origin = SIMD3(r.midX * W, (1 - r.midY) * H, 0.0)
            var effects: [WEScene.Effect] = []
            for e in l.effects {
                switch e.kind {
                case .float: floats.append((id, e))
                case .spin: spins.append((id, e))
                case .blink: break
                default: if let we = weEffect(e, layer: l, project: p) { effects.append(we) }
                }
            }
            layers.append(WEScene.Layer(id: id, name: l.name, kind: .image, visible: l.visible, origin: origin, size: size,
                                        scale: SIMD3(1, 1, 1), angles: .zero, alpha: 1, color: SIMD3(1, 1, 1), parent: nil,
                                        imagePath: img, effects: effects, parallaxDepth: SIMD2(l.depth, l.depth),
                                        scripts: [:], textInfo: nil, particlePath: nil, raw: [:]))
            // 眨眼：眼皮层紧贴在本层上面，位置 / 大小 / 动效（除光影）完全一样 → 呼吸、景深时眼皮跟着脸走
            if let blink = l.effects.first(where: { $0.kind == .blink }), let lid = l.blinkPath, FileManager.default.fileExists(atPath: lid) {
                let lidID = 10_000 + id
                layers.append(WEScene.Layer(id: lidID, name: l.name + "·眼皮", kind: .image, visible: l.visible, origin: origin, size: size,
                                            scale: SIMD3(1, 1, 1), angles: .zero, alpha: 1, color: SIMD3(1, 1, 1), parent: nil,
                                            imagePath: lid, effects: effects.filter { $0.name != "godrays" }, parallaxDepth: SIMD2(l.depth, l.depth),
                                            scripts: [:], textInfo: nil, particlePath: nil, raw: [:]))
                eyelids.append((lidID, blink, l.id.uuidString.utf8.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1)) &* 1099511628211 }))
                for (fid, fe) in floats where fid == id { floats.append((lidID, fe)) }
                for (sid, se) in spins where sid == id { spins.append((lidID, se)) }
            }
        }
        let we = WEScene(root: p.dir, assets: nil, width: W, height: H, cameraParallax: true, parallaxAmount: 0.5,
                         parallaxDelay: 0.15, parallaxMouse: -0.8, clearColor: SIMD3(0, 0, 0), layers: layers)
        let scene = WEPlayerScene.build(we, viewSize: viewSize)

        // 飘落特效层：插在对应的上下位置，跟着景深一起动
        var particleSets: [(SKNode, [LabScene.Particle], Double)] = []
        for (z, l) in particleLayers where l.visible {
            guard let kind = l.particle else { continue }
            let container = SKNode()
            container.position = CGPoint(x: W / 2, y: H / 2)
            container.zPosition = CGFloat(z)
            scene.rootNode.addChild(container)
            let effect = AtmosphereEffect(id: l.id, kind: kind, region: NormRect(x: 0, y: 0, width: 1, height: 1),
                                          inFront: true, density: l.particleDensity, speed: l.particleSpeed)
            let ps = AtmosphereFactory.make(effect, sceneSize: CGSize(width: W, height: H), windDegrees: 20, into: container)
            particleSets.append((container, ps, l.depth))
        }
        // 每帧（在视差之后）：粒子生命周期、整层漂浮 / 旋转；粒子层容器也跟着景深平移
        scene.onUpdate = { [weak scene] t, _ in
            guard let scene else { return }
            for (_, ps, _) in particleSets { for q in ps { stepParticle(q, t: t) } }
            for (id, e, seed) in eyelids {
                // 间隔 3–9 秒（速度越大越勤），闭眼 0.22 秒
                var r = LabScene.PersonRhythm()
                r.blinkInterval = 9 - e.speed * 6
                r.blinkJitter = r.blinkInterval * 0.2
                r.blinkClose = 0.22
                scene.containersByID[id]?.alpha = LabScene.blinkAlpha(t, rhythm: r, seed: seed)
            }
            for (id, e) in floats {
                guard let node = scene.containersByID[id] else { continue }
                let period = 7 - e.speed * 4                           // 3–7 秒
                let amp = (0.003 + e.strength * 0.009) * H              // 0.3%–1.2% 屏高
                node.position.y += CGFloat(sin(2 * .pi * t / period + Double(id)) * amp)
            }
            for (id, e) in spins {
                guard let node = scene.containersByID[id] else { continue }
                node.zRotation = -CGFloat(t * (0.03 + e.speed * 0.3) * (0.5 + e.strength))
            }
        }
        return scene
    }

    /// 粒子生命周期（同 LabScene：淡入 → 漂移 → 淡出，花瓣左右翻飞）
    private static func stepParticle(_ p: LabScene.Particle, t: Double) {
        let ph = (t / p.period + p.phase).truncatingRemainder(dividingBy: 1)
        let life = pow(sin(Double.pi * ph), 1.5)
        p.node.alpha = p.baseAlpha * CGFloat(life)
        var x = p.origin.x + p.travel.dx * ph
        let y = p.origin.y + p.travel.dy * ph
        if p.flutter > 0 {
            x += CGFloat(sin(ph * .pi * 2 * p.spin) * p.flutter)
            let ang = ph * .pi * 2 * p.spin
            p.node.zRotation = CGFloat(ang * 0.6)
            p.node.xScale = CGFloat(0.55 + 0.45 * abs(cos(ang)))
        }
        p.node.position = CGPoint(x: x, y: y)
    }

    // MARK: - 动效 → WE 效果

    private static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

    private static func weEffect(_ e: StudioEffect, layer: StudioLayer, project p: StudioProject) -> WEScene.Effect? {
        func pass(_ c: [String: Double], textures: [String?] = [], combos: [String: Int] = [:]) -> WEScene.Pass {
            var ps = WEScene.Pass()
            ps.constants = c.mapValues { [$0] }
            ps.textures = textures
            ps.combos = combos
            return ps
        }
        let noise = StudioTextures.noisePath()
        switch e.kind {
        case .breathe:
            return .init(name: "foliagesway", visible: true, passes: [pass([
                "speeduv": lerp(2.5, 7, e.speed), "power": 0.93, "phase": 0, "scale": 0, "ratio": 2.55,
                "strength": lerp(0.2, 0.55, e.strength)], textures: [nil, nil, noise])])
        case .sway:
            return .init(name: "foliagesway", visible: true, passes: [pass([
                "speeduv": lerp(1.5, 4.5, e.speed), "power": 0.89, "phase": 0.64, "scale": 0.1, "ratio": 0.3,
                "strength": lerp(0.2, 0.5, e.strength)], textures: [nil, nil, noise])])
        case .flutter:
            guard let img = layer.imagePath, let maps = StudioTextures.flutterMaps(for: img, in: p.dir) else { return nil }
            return .init(name: "shake", visible: true, passes: [pass([
                "speed": lerp(0.5, 1.6, e.speed), "strength": lerp(0.04, 0.11, e.strength)], textures: [nil, maps.flow, maps.phase])])
        case .glow:
            var p0 = pass(["raythreshold": lerp(0.82, 0.68, e.strength), "noiseamount": 1, "noisescale": 2.19,
                           "noisesmoothness": 0.4, "noisespeed": lerp(0.04, 0.14, e.speed)], textures: [nil, nil, StudioTextures.cloudsPath()])
            p0.combos = [:]
            var p1 = pass(["rayintensity": lerp(0.6, 1.3, e.strength), "raylength": 0.5])
            p1.constants["color"] = [1, 0.9, 0.75]
            return .init(name: "godrays", visible: true, passes: [p0, p1])
        case .scroll:
            return .init(name: "scroll", visible: true, passes: [pass(["speedx": lerp(0.005, 0.05, e.speed)])])
        case .float, .spin, .blink:
            return nil
        }
    }
}

/// 工具贴图：本机生成并缓存（不用 WE 自带的 util/noise、util/clouds_256）
enum StudioTextures {

    static func noisePath() -> String {
        let url = StudioStore.root.appendingPathComponent("util-noise.png")
        if !FileManager.default.fileExists(atPath: url.path) { writeNoise(to: url, cells: 8, octaves: 3) }
        return url.path
    }

    static func cloudsPath() -> String {
        let url = StudioStore.root.appendingPathComponent("util-clouds.png")
        if !FileManager.default.fileExists(atPath: url.path) { writeNoise(to: url, cells: 4, octaves: 5) }
        return url.path
    }

    /// 256×256 可平铺值噪声（RGB 三个通道各一份）
    private static func writeNoise(to url: URL, cells: Int, octaves: Int) {
        let n = 256
        var rng = SeededRandom(seed: UInt64(cells * 131 + octaves))
        var bytes = [UInt8](repeating: 255, count: n * n * 4)
        for ch in 0..<3 {
            var field = [Double](repeating: 0, count: n * n)
            var amp = 1.0, total = 0.0
            for o in 0..<octaves {
                let c = cells << o
                let grid = (0..<(c * c)).map { _ in rng.range(0, 1) }
                for y in 0..<n { for x in 0..<n {
                    let fx = Double(x) / Double(n) * Double(c), fy = Double(y) / Double(n) * Double(c)
                    let x0 = Int(fx) % c, y0 = Int(fy) % c, x1 = (x0 + 1) % c, y1 = (y0 + 1) % c
                    var tx = fx - floor(fx), ty = fy - floor(fy)
                    tx = tx * tx * (3 - 2 * tx); ty = ty * ty * (3 - 2 * ty)
                    let a = grid[y0 * c + x0], b = grid[y0 * c + x1], cc = grid[y1 * c + x0], d = grid[y1 * c + x1]
                    field[y * n + x] += ((a * (1 - tx) + b * tx) * (1 - ty) + (cc * (1 - tx) + d * tx) * ty) * amp
                } }
                total += amp; amp *= 0.5
            }
            for i in 0..<(n * n) { bytes[i * 4 + ch] = UInt8(max(0, min(255, field[i] / total * 255))) }
        }
        if let img = RegionMask.rgbaImage(&bytes, width: n, height: n),
           let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) { try? png.write(to: url) }
    }

    /// 「飘动」方向图 + 相位图：方向 = 顺风（向右偏下），大小 = 层的不透明度 × 离顶端的距离（上端固定）；相位 = 低频噪声
    static func flutterMaps(for imagePath: String, in dir: URL) -> (flow: String, phase: String)? {
        let base = URL(fileURLWithPath: imagePath).deletingPathExtension().lastPathComponent
        let flowURL = dir.appendingPathComponent("\(base)-flow.png"), phaseURL = dir.appendingPathComponent("\(base)-phase.png")
        if FileManager.default.fileExists(atPath: flowURL.path) && FileManager.default.fileExists(atPath: phaseURL.path) {
            return (flowURL.path, phaseURL.path)
        }
        guard let cg = NSImage(contentsOfFile: imagePath)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = min(512, cg.width), h = max(1, w * cg.height / max(cg.width, 1))
        var src = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &src, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        // 有内容的最上一行（固定端）
        var top = h
        for y in 0..<h where top == h { for x in stride(from: 0, to: w, by: 2) where src[(y * w + x) * 4 + 3] > 40 { top = y; break } }
        var flow = [UInt8](repeating: 0, count: w * h * 4), phase = flow
        var rng = SeededRandom(seed: UInt64(w * 7 + h))
        let ncell = 6
        let grid = (0..<((ncell + 1) * (ncell + 1))).map { _ in rng.range(0, 1) }
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            let a = Double(src[i + 3]) / 255
            let d = max(0, Double(y - top) / Double(max(1, h - top)))
            let m = a * pow(d, 1.3)
            let dx = 0.9, dy = 0.25                                   // 顺风向右、略向下（WE 坐标 y 向下）
            flow[i] = UInt8(max(0, min(255, (0.498 + 0.5 * dx * m) * 255)))
            flow[i + 1] = UInt8(max(0, min(255, (0.498 + 0.5 * dy * m) * 255)))
            flow[i + 2] = 0; flow[i + 3] = 255
            let fx = Double(x) / Double(w) * Double(ncell), fy = Double(y) / Double(h) * Double(ncell)
            let x0 = min(ncell - 1, Int(fx)), y0 = min(ncell - 1, Int(fy))
            let tx = fx - Double(x0), ty = fy - Double(y0)
            let v = (grid[y0 * (ncell + 1) + x0] * (1 - tx) + grid[y0 * (ncell + 1) + x0 + 1] * tx) * (1 - ty)
                + (grid[(y0 + 1) * (ncell + 1) + x0] * (1 - tx) + grid[(y0 + 1) * (ncell + 1) + x0 + 1] * tx) * ty
            let pv = UInt8(max(0, min(255, v * 255)))
            phase[i] = pv; phase[i + 1] = pv; phase[i + 2] = pv; phase[i + 3] = 255
        } }
        for (buf, url) in [(flow, flowURL), (phase, phaseURL)] {
            var b = buf
            guard let img = RegionMask.rgbaImage(&b, width: w, height: h),
                  let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else { return nil }
            try? png.write(to: url)
        }
        return (flowURL.path, phaseURL.path)
    }
}
