import SpriteKit

// 动效实验室 v3 场景：固定层级 + 材质效果链 + 氛围叠加（生命周期循环）+ 鼠标视差
// 预览与桌面共用同一个构建器（所见即所得）

final class LabScene: SKScene {

    /// 一个氛围元素：生命周期 = 淡入 → 漂移 → 淡出，相位错开，周期各带随机微差（规格 7.4 随机微差）
    struct Particle {
        let node: SKSpriteNode
        var phase: Double
        let period: Double
        let origin: CGPoint
        let travel: CGVector
        let baseAlpha: CGFloat
        let flutter: Double          // 花瓣左右翻飞幅度（px）；云雾为 0
        let spin: Double             // 花瓣翻转速度
    }

    // MARK: - 由配置注入的参数（LabController 启动时从 lab-presets.json 写入；桌面渲染共用）

    /// 各固定层的视差深度（lab-presets parallax.slotDepth ÷ 最大值）
    static var slotDepths: [LabLayerSlot: CGFloat] = [.background: 0.42, .atmosphereBack: 0.5, .person: 0.67,
                                                      .atmosphereFront: 0.83, .foreground: 1.0]
    /// 人物动作节奏（lab-presets person.behaviors.*.rhythm，v3 §7.2 对标 Elisa）
    struct PersonRhythm {
        var breathePeriod = 12.0
        var maxDegreesPerBone = 2.0
        var blinkInterval = 10.0
        var blinkJitter = 1.5
        var blinkClose = 0.33
        var shadowGray = 0.21
        var shadowAlpha = 0.8
        var shadowOffset = CGVector(dx: 0.006, dy: -0.004)
        var shadowScale = 1.02
    }
    static var personRhythm = PersonRhythm()
    /// 感觉档位 → 人物幅度倍率（lab-presets feel.*.personAmplitude）
    static var personAmplitude: [Feel: Double] = [.calm: 0.7, .natural: 1.0, .lively: 1.25]

    private(set) var materialShaders: [UUID: SKShader] = [:]
    private var materialTimings: [UUID: PartTiming] = [:]
    /// 一个相位单位对应的秒数：同材质多处区域按 timing.phase 错开（M3 时间偏移）
    static let phaseSeconds = 8.0
    private var person: PersonRig?

    /// 人物图层运行时：容器（整体轻摆用）+ 人物 / 投影 / 眼皮三张同尺寸贴图 + 可选骨骼变形
    private struct PersonRig {
        let container: SKNode
        let sprites: [SKSpriteNode]        // 人物、投影、眼皮（共用一套变形网格）
        let eyelid: SKSpriteNode?
        let puppet: PuppetSystem?
        let boneIDs: [UUID]                // 段骨骼：胸口、下巴、头顶
        let amplitude: Double
        let breathe: Bool
        let seed: UInt64
        let parts: [PersonPartsShader.Runtime]  // 头发 / 饰品 / 眼神（WE-DERIVED）
        let swayShaders: [SKShader]             // AI 精细分层：各束头发自己的摆动
    }

    /// AI 精细分层的头发摆动（沿用 v8 实测做法：越往下摆越大，s = 部件内从上到下 0→1）
    static let fineSwaySource = """
    void main() {
        vec2 uv = v_tex_coord;
        float s = clamp((u_top - uv.y) / max(u_top - u_bot, 0.001), 0.0, 1.0);
        float dx = sin(u_t * u_speed - s * 2.2 - u_lag) * u_amp * pow(s, u_cur);
        gl_FragColor = texture2D(u_texture, uv - vec2(dx, 0.0));
    }
    """
    private(set) var textureSize: CGSize = .zero
    private var layerNodes: [LabLayerSlot: SKNode] = [:]
    private var particles: [UUID: [Particle]] = [:]
    private var parallaxDepths: [LabLayerSlot: CGFloat] = [:]
    private var startTime: TimeInterval?
    var parallaxStrength: CGFloat = 0.4

    // MARK: - 每帧

    override func update(_ currentTime: TimeInterval) {
        if startTime == nil { startTime = currentTime }
        let t = currentTime - (startTime ?? currentTime)
        lastTime = t
        for (id, shader) in materialShaders {
            let timing = materialTimings[id] ?? PartTiming()
            shader.uniformNamed("u_t")?.floatValue = Float(t * timing.speed + timing.phase * Self.phaseSeconds)
        }
        for (_, list) in particles {
            for p in list { step(p, t: t) }
        }
        animatePerson(t)
        updateParallax()
    }

    private func step(_ p: Particle, t: Double) {
        let ph = (t / p.period + p.phase).truncatingRemainder(dividingBy: 1)
        let life = pow(sin(Double.pi * ph), 1.5)
        p.node.alpha = p.baseAlpha * CGFloat(life)
        var x = p.origin.x + p.travel.dx * ph
        let y = p.origin.y + p.travel.dy * ph
        if p.flutter > 0 {
            x += CGFloat(sin(ph * .pi * 2 * p.spin) * p.flutter)
            let ang = ph * .pi * 2 * p.spin
            p.node.zRotation = CGFloat(ang * 0.6)
            p.node.xScale = CGFloat(0.55 + 0.45 * abs(cos(ang)))     // 翻面时变窄
        }
        p.node.position = CGPoint(x: x, y: y)
    }

    /// 景深步骤的演示：模拟鼠标绕圈 3 秒（规格 §4.9）
    private var demoStart: TimeInterval?
    private var lastTime: TimeInterval = 0
    func playParallaxDemo() { demoStart = lastTime }

    private func updateParallax() {
        guard parallaxStrength > 0, let screen = NSScreen.main else { return }
        var rel: CGPoint
        if let start = demoStart, lastTime - start < 3 {
            let a = (lastTime - start) / 3 * .pi * 2
            rel = CGPoint(x: cos(a) * 0.5, y: sin(a) * 0.5)
        } else {
            demoStart = nil
            let mouse = NSEvent.mouseLocation
            rel = CGPoint(x: mouse.x / screen.frame.width - 0.5, y: mouse.y / screen.frame.height - 0.5)
        }
        let maxOffset = size.width * 0.04 * parallaxStrength
        for (slot, node) in layerNodes {
            let depth = parallaxDepths[slot] ?? 0
            let target = CGPoint(x: rel.x * maxOffset * depth, y: rel.y * maxOffset * depth)
            node.position = CGPoint(x: node.position.x + (target.x - node.position.x) * 0.08,
                                    y: node.position.y + (target.y - node.position.y) * 0.08)
        }
    }

    /// 呼吸：12s 余弦、只转不移（每节 1–2°）；无骨骼时整体以脚底为轴轻摆。眨眼：约 10s 一次、闭 0.33s（v3 §7.2）
    private func animatePerson(_ t: Double) {
        guard let rig = person else { return }
        for p in rig.parts { p.update(t) }
        for s in rig.swayShaders { s.uniformNamed("u_t")?.floatValue = Float(t) }
        let r = Self.personRhythm
        let w = 2 * Double.pi / r.breathePeriod
        if rig.breathe {
            if let puppet = rig.puppet {
                let amps = [0.5, 0.75, 1.0].map { $0 * r.maxDegreesPerBone * rig.amplitude }
                for (i, id) in rig.boneIDs.enumerated() {
                    puppet.setTrackAngle(boneID: id, degrees: amps[min(i, 2)] * sin(w * t - Double(i) * 0.5))
                }
                let grid = puppet.warpGrid(at: t)
                for sprite in rig.sprites { sprite.warpGeometry = grid }
            } else {
                rig.container.zRotation = CGFloat(0.8 * rig.amplitude * .pi / 180 * sin(w * t))
                rig.container.yScale = CGFloat(1 + 0.004 * rig.amplitude * sin(w * t + 0.4))
            }
        }
        if let eyelid = rig.eyelid {
            eyelid.alpha = Self.blinkAlpha(t, rhythm: r, seed: rig.seed)
        }
    }

    /// 第 k 个周期在 [k·间隔 + 抖动] 处闭眼 closeSec 秒，首尾 60ms 渐变
    static func blinkAlpha(_ t: Double, rhythm r: PersonRhythm, seed: UInt64) -> CGFloat {
        let k = Int(floor(t / r.blinkInterval))
        var rng = SeededRandom(seed: seed &+ UInt64(max(k, 0)) &* 2654435761)
        let start = Double(k) * r.blinkInterval + 2 + rng.range(-r.blinkJitter, r.blinkJitter)
        let local = t - start
        guard local >= 0, local <= r.blinkClose else { return 0 }
        let fade = 0.06
        return CGFloat(min(1, min(local / fade, (r.blinkClose - local) / fade)))
    }

    // MARK: - 实时修改（不重建场景）

    func updateMaterial(_ effect: MaterialEffect, windDegrees: Double) {
        guard let shader = materialShaders[effect.id] else { return }
        MaterialCatalog.update(shader, effect: effect, textureWidth: textureSize.width, windDegrees: windDegrees)
    }

    func setHidden(_ hidden: Set<LabLayerSlot>) {
        for (slot, node) in layerNodes { node.isHidden = hidden.contains(slot) }
    }

    func rebuildAtmosphere(_ effects: [AtmosphereEffect], windDegrees: Double) {
        for list in particles.values { list.forEach { $0.node.removeFromParent() } }
        particles = [:]
        for effect in effects {
            guard let container = layerNodes[effect.inFront ? .atmosphereFront : .atmosphereBack] else { continue }
            particles[effect.id] = AtmosphereFactory.make(effect, sceneSize: size, windDegrees: windDegrees, into: container)
        }
    }

    // MARK: - 构建

    static func build(project: LabProject, size: CGSize) -> LabScene {
        let scene = LabScene(size: size)
        scene.backgroundColor = .black
        scene.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        scene.scaleMode = .aspectFill
        scene.parallaxStrength = CGFloat(project.parallax)

        for (slot, z) in [(LabLayerSlot.background, 0.0), (.atmosphereBack, 10), (.person, 20), (.atmosphereFront, 30), (.foreground, 40)] {
            let depth = Double(slotDepths[slot] ?? 0.5)
            let node = SKNode()
            node.zPosition = CGFloat(z)
            // 视差过扫描：按深度轻微放大，偏移时不露边
            node.setScale(1 + CGFloat(depth) * 0.04 * CGFloat(project.parallax))
            scene.addChild(node)
            scene.layerNodes[slot] = node
            scene.parallaxDepths[slot] = CGFloat(depth)
        }

        // 背景 + 材质效果链（每个材质一层 SKEffectNode）
        let (texture, sourceImage) = backgroundTexture(project.background)
        scene.textureSize = texture.size()
        let sprite = SKSpriteNode(texture: texture)
        // 取景（v6 framing）：让取景矩形铺满场景；无取景 = 整图居中 aspect-fill
        let r = (project.background.imagePath != nil ? project.framing : nil)?.cgRect ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let fill = max(size.width / (scene.textureSize.width * r.width), size.height / (scene.textureSize.height * r.height))
        sprite.size = CGSize(width: scene.textureSize.width * fill, height: scene.textureSize.height * fill)
        sprite.position = CGPoint(x: (0.5 - r.midX) * sprite.size.width, y: (r.midY - 0.5) * sprite.size.height)
        var current: SKNode = sprite
        if let sourceImage {
            let aspect = scene.textureSize.width / max(scene.textureSize.height, 1)
            for effect in project.materials {
                guard let png = effect.regionPNG, let region = RegionMask(png: png, aspect: aspect), !region.isEmpty else { continue }
                let weight = region.weightTexture(source: sourceImage, material: effect.material, anchor: effect.anchor,
                                                  flowStrokes: effect.flowStrokes)
                let shader = MaterialCatalog.makeShader(effect, weight: weight, textureSize: scene.textureSize,
                                                        windDegrees: project.windDegrees)
                let effectNode = SKEffectNode()
                effectNode.shouldEnableEffects = true
                effectNode.shouldRasterize = false
                effectNode.shader = shader
                effectNode.addChild(current)
                current = effectNode
                scene.materialShaders[effect.id] = shader
                scene.materialTimings[effect.id] = effect.timing
            }
        }
        scene.layerNodes[.background]?.addChild(current)

        // 人物图层（M2）：裁切贴图按原图坐标放回去，与背景同一取景
        if let person = project.person, sourceImage != nil, let container = scene.layerNodes[.person],
           let image = NSImage(contentsOfFile: person.cutoutPath),
           let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            scene.person = buildPerson(person, texture: SKTexture(cgImage: cg), background: sprite,
                                       textureSize: scene.textureSize, feel: project.feel, into: container)
        }

        scene.rebuildAtmosphere(project.atmosphere, windDegrees: project.windDegrees)
        scene.setHidden(project.hiddenLayers)
        return scene
    }

    private static func buildPerson(_ person: PersonLayer, texture: SKTexture, background: SKSpriteNode,
                                    textureSize: CGSize, feel: Feel, into parent: SKNode) -> PersonRig {
        let r = person.rect
        let S = background.size, P = background.position
        let size = CGSize(width: r.width * S.width, height: r.height * S.height)
        // 原图归一化（左上原点）→ 场景坐标
        func scenePoint(_ u: Double, _ v: Double) -> CGPoint { CGPoint(x: P.x + (u - 0.5) * S.width, y: P.y + (0.5 - v) * S.height) }
        // 容器原点放在人物脚底中点：整体轻摆以此为轴
        let container = SKNode()
        container.position = scenePoint(r.x + r.width / 2, r.y + r.height)
        parent.addChild(container)
        let center = CGPoint(x: 0, y: size.height / 2)
        let rhythm = personRhythm
        var sprites: [SKSpriteNode] = []

        if person.behaviors.contains(.shadow) {
            let shadow = SKSpriteNode(texture: texture, size: size)
            shadow.color = NSColor(white: rhythm.shadowGray, alpha: 1)
            shadow.colorBlendFactor = 1
            shadow.alpha = rhythm.shadowAlpha
            shadow.setScale(rhythm.shadowScale)
            shadow.position = CGPoint(x: center.x + rhythm.shadowOffset.dx * S.width, y: center.y + rhythm.shadowOffset.dy * S.height)
            shadow.zPosition = -1
            container.addChild(shadow)
            sprites.append(shadow)
        }
        let seed = person.cutoutPath.utf8.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        let amp = personAmplitude[feel] ?? 1
        var parts: [PersonPartsShader.Runtime] = []
        var swayShaders: [SKShader] = []
        var eyelid: SKSpriteNode?
        func addEyelid(z: CGFloat) {
            guard person.behaviors.contains(.blink), let path = person.blinkLayerPath,
                  let cg = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            let lid = SKSpriteNode(texture: SKTexture(cgImage: cg), size: size)
            lid.position = center
            lid.zPosition = z
            lid.alpha = 0
            container.addChild(lid)
            sprites.append(lid)
            eyelid = lid
        }

        if person.fineParts.isEmpty {
            // 单层人物
            let body = SKSpriteNode(texture: texture, size: size)
            body.position = center
            container.addChild(body)
            sprites.append(body)
            if let p = PersonPartsShader.make(person: person, imageSize: textureSize, amplitude: amp, seed: seed) {
                body.shader = p.shader
                parts.append(p)
            }
            addEyelid(z: 1)
        } else {
            // AI 精细分层：后发 → 身体 → 脸 → 眼皮 → 头顶发根 → 各束前发（前后顺序）
            let order: [FinePart.Role] = [.backHair, .body, .face, .crown, .strand]
            var z: CGFloat = 0
            let cropPx = CGSize(width: r.width * textureSize.width, height: r.height * textureSize.height)
            for role in order {
                for part in person.fineParts where part.role == role {
                    guard let cg = NSImage(contentsOfFile: part.path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
                    let node = SKSpriteNode(texture: SKTexture(cgImage: cg), size: size)
                    node.position = center
                    node.zPosition = z; z += 1
                    container.addChild(node)
                    sprites.append(node)
                    if let sway = part.sway, sway.count == 3, person.behaviors.contains(.hair) {
                        let ampUV = sway[0] * (textureSize.width / 2560) / max(cropPx.width, 1) * amp
                        let shader = SKShader(source: fineSwaySource, uniforms: [
                            SKUniform(name: "u_t", float: 0),
                            SKUniform(name: "u_speed", float: Float(2 * Double.pi / 5)),
                            SKUniform(name: "u_amp", float: Float(ampUV)),
                            SKUniform(name: "u_lag", float: Float(sway[1])),
                            SKUniform(name: "u_cur", float: Float(sway[2])),
                            SKUniform(name: "u_top", float: Float(1 - part.top)),        // 纹理坐标 y 向上
                            SKUniform(name: "u_bot", float: Float(1 - part.bottom)),
                        ])
                        node.shader = shader
                        swayShaders.append(shader)
                    }
                    if role == .body, let p = PersonPartsShader.make(person: person, imageSize: textureSize, amplitude: amp, seed: seed, include: [.accessory]) {
                        node.shader = p.shader
                        parts.append(p)
                    }
                    if role == .face {
                        if let p = PersonPartsShader.make(person: person, imageSize: textureSize, amplitude: amp, seed: seed, include: [.eyes]) {
                            node.shader = p.shader
                            parts.append(p)
                        }
                        addEyelid(z: z); z += 1                // 眼皮在脸上、刘海下
                    }
                }
            }
        }

        // 骨骼：原图点 → 裁切图局部坐标（左下原点，SKWarpGeometryGrid 约定）
        var puppet: PuppetSystem?
        var boneIDs: [UUID] = []
        if let chain = person.rig, chain.count >= 3 {
            var bones: [PuppetBone] = []
            for pt in chain {
                let bone = PuppetBone(parent: bones.last?.id, x: (pt.x - r.x) / r.width, y: 1 - (pt.y - r.y) / r.height)
                bones.append(bone)
            }
            let config = PuppetConfig(bones: bones, swayAmplitudeDegrees: 0, swaySpeed: 0, influenceRadius: 0.3, gridSize: 24)
            let aspect = (r.width * textureSize.width) / max(r.height * textureSize.height, 1)
            let system = PuppetSystem(config: config, aspect: aspect)
            if system.isActive {
                puppet = system
                boneIDs = bones.dropFirst().map(\.id)
            }
        }
        return PersonRig(container: container, sprites: sprites, eyelid: eyelid, puppet: puppet, boneIDs: boneIDs,
                         amplitude: amp, breathe: person.behaviors.contains(.breathe), seed: seed, parts: parts, swayShaders: swayShaders)
    }

    /// 自测用：某个材质效果当前写入着色器的时间
    func debugMaterialTime(_ id: UUID) -> Float? { materialShaders[id]?.uniformNamed("u_t")?.floatValue }

    /// 自测用：人物图层的运行时状态
    var debugPerson: (hasPuppet: Bool, spriteCount: Int, hasEyelid: Bool, container: SKNode?)? {
        person.map { ($0.puppet != nil, $0.sprites.count, $0.eyelid != nil, $0.container) }
    }
    /// 自测用：人物细件着色器（头发 / 饰品 / 眼神）
    var debugParts: PersonPartsShader.Runtime? { person?.parts.first }
    /// 自测用：AI 精细分层的摆动着色器数量
    var debugSwayCount: Int { person?.swayShaders.count ?? 0 }
    func debugPersonWarp(at t: Double) -> SKWarpGeometryGrid? {
        guard let rig = person else { return nil }
        animatePerson(t)
        return rig.sprites.last(where: { $0 !== rig.eyelid })?.warpGeometry as? SKWarpGeometryGrid
    }

    private static let textureCache = NSCache<NSString, SKTexture>()

    /// 背景纹理；图片背景同时返回源 CGImage（权重图计算用）
    static func backgroundTexture(_ background: LabBackground) -> (SKTexture, CGImage?) {
        switch background {
        case .image(let path):
            guard let image = NSImage(contentsOfFile: path),
                  let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                return (solidTexture(top: 0x1A1430, bottom: 0x3A2552), nil)
            }
            if let hit = textureCache.object(forKey: path as NSString) { return (hit, cg) }
            let texture = SKTexture(cgImage: cg)
            textureCache.setObject(texture, forKey: path as NSString)
            return (texture, cg)
        case .solid(let top, let bottom):
            return (solidTexture(top: top, bottom: bottom), nil)
        }
    }

    /// 纯色 / 竖向双色渐变（16:9，低分辨率足够，线性过滤放大无色带）
    static func solidTexture(top: UInt32, bottom: UInt32) -> SKTexture {
        let w = 64, h = 36
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        func ch(_ c: UInt32, _ s: UInt32) -> Double { Double((c >> s) & 0xFF) }
        for y in 0..<h {
            let f = Double(y) / Double(h - 1)
            for x in 0..<w {
                let i = (y * w + x) * 4
                rgba[i] = UInt8(ch(top, 16) * (1 - f) + ch(bottom, 16) * f)
                rgba[i + 1] = UInt8(ch(top, 8) * (1 - f) + ch(bottom, 8) * f)
                rgba[i + 2] = UInt8(ch(top, 0) * (1 - f) + ch(bottom, 0) * f)
            }
        }
        guard let image = RegionMask.rgbaImage(&rgba, width: w, height: h) else { return SKTexture() }
        let texture = SKTexture(cgImage: image)
        texture.filteringMode = .linear
        return texture
    }
}

// MARK: - 氛围元素工厂

enum AtmosphereFactory {

    /// 烟雾贴图预处理为「纯白 + 原透明度」：原图是灰色，SpriteKit 染色是乘法，灰 × 白仍是灰（云会发脏）
    private static func bundled(_ name: String) -> SKTexture? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Atmosphere"),
              let image = NSImage(contentsOf: url),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = cg.width, h = cg.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        for i in stride(from: 0, to: rgba.count, by: 4) {
            let a = rgba[i + 3]
            rgba[i] = a; rgba[i + 1] = a; rgba[i + 2] = a          // 预乘白色
        }
        guard let white = RegionMask.rgbaImage(&rgba, width: w, height: h) else { return nil }
        return SKTexture(cgImage: white)
    }
    private static let smoke: [SKTexture] = ["smoke_04", "smoke_07", "smoke_08"].compactMap(bundled)

    /// 花瓣 / 叶片：代码绘制的软边椭圆
    private static func petalTexture(color: NSColor) -> SKTexture {
        let image = NSImage(size: NSSize(width: 32, height: 18), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
        return SKTexture(image: image)
    }
    private static let petal = petalTexture(color: NSColor(srgbRed: 1, green: 0.78, blue: 0.86, alpha: 0.95))
    private static let leaf = petalTexture(color: NSColor(srgbRed: 0.72, green: 0.82, blue: 0.42, alpha: 0.95))

    /// 竹叶：细长披针形（长:宽 ≈ 6:1）+ 渐变 + 中脉；近景一版预先模糊（景深）
    /// 用户素材优先：Application Support/AIWallpaper/Assets/竹叶/*.png 有图就用（多张随机取），没有才用代码画的
    private static func bambooTextures() -> (sharp: [SKTexture], blurred: [SKTexture]) {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIWallpaper/Assets/竹叶")
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "png" }.sorted { $0.path < $1.path }
        var images: [CGImage] = files.compactMap { NSImage(contentsOf: $0)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        if images.isEmpty {
            images = [(0.60, 0.78, 0.30), (0.72, 0.84, 0.38), (0.50, 0.70, 0.26), (0.86, 0.78, 0.46)].compactMap { c in   // 逆光嫩绿 ×3 + 枯黄 ×1：绿色场景里也看得见
                let img = NSImage(size: NSSize(width: 120, height: 22), flipped: false) { r in
                    let path = NSBezierPath()
                    let h = r.height, w = r.width
                    path.move(to: NSPoint(x: 2, y: h / 2))
                    path.curve(to: NSPoint(x: w - 2, y: h / 2), controlPoint1: NSPoint(x: w * 0.22, y: h - 1), controlPoint2: NSPoint(x: w * 0.7, y: h * 0.82))
                    path.curve(to: NSPoint(x: 2, y: h / 2), controlPoint1: NSPoint(x: w * 0.7, y: h * 0.18), controlPoint2: NSPoint(x: w * 0.22, y: 1))
                    path.close()
                    let base = NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
                    NSGradient(starting: base.blended(withFraction: 0.35, of: .black) ?? base, ending: base.blended(withFraction: 0.3, of: .white) ?? base)?
                        .draw(in: path, angle: 90)
                    NSColor(white: 1, alpha: 0.28).setStroke()
                    let rib = NSBezierPath(); rib.move(to: NSPoint(x: 6, y: h / 2)); rib.line(to: NSPoint(x: w - 8, y: h / 2 + 0.5)); rib.lineWidth = 0.8; rib.stroke()
                    return true
                }
                return img.cgImage(forProposedRect: nil, context: nil, hints: nil)
            }
        }
        let ctx = CIContext()
        let blurred: [SKTexture] = images.compactMap { cg in
            let ci = CIImage(cgImage: cg)
            let pad = ci.extent.insetBy(dx: -8, dy: -8)
            let b = ci.clampedToExtent().cropped(to: ci.extent).applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 3.5]).cropped(to: pad)
            return ctx.createCGImage(b, from: pad).map { SKTexture(cgImage: $0) }
        }
        return (images.map { SKTexture(cgImage: $0) }, blurred)
    }
    private static let bamboo = bambooTextures()

    static func make(_ effect: AtmosphereEffect, sceneSize: CGSize, windDegrees: Double, into container: SKNode) -> [LabScene.Particle] {
        // 种子取 UUID 字节（hashValue 每次启动随机化，重启后分布会变）
        var rng = SeededRandom(seed: effect.id.uuidString.utf8.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1)) &* 1099511628211 })
        let W = sceneSize.width, H = sceneSize.height
        let r = effect.region.cgRect
        let wind = CGVector(dx: cos(windDegrees * .pi / 180), dy: -sin(windDegrees * .pi / 180))   // 场景 y 向上
        func scenePoint(_ nx: Double, _ ny: Double) -> CGPoint { CGPoint(x: (nx - 0.5) * W, y: (0.5 - ny) * H) }
        let speedFactor = 0.3 + effect.speed * 1.2
        var out: [LabScene.Particle] = []

        switch effect.kind {
        case .clouds, .fog:
            let isFog = effect.kind == .fog
            let count = isFog ? 3 + Int(effect.density * 5) : 3 + Int(effect.density * 6)
            for k in 0..<count {
                guard let texture = smoke.randomElement(using: &rng) else { break }
                let node = SKSpriteNode(texture: texture)
                let base = W * (isFog ? 0.5 : 0.32) * CGFloat(rng.range(0.85, 1.25))
                node.size = isFog ? CGSize(width: base, height: base * 0.14) : CGSize(width: base, height: base * 0.42)
                node.color = isFog ? NSColor(srgbRed: 0.93, green: 0.94, blue: 0.97, alpha: 1) : .white
                node.colorBlendFactor = 1
                node.alpha = 0
                container.addChild(node)
                let origin = scenePoint(Double(r.minX) + rng.range(0, 1) * Double(r.width),
                                        Double(r.minY) + rng.range(0.15, 0.85) * Double(r.height))
                let travel = CGVector(dx: wind.dx * W * (isFog ? 0.15 : 0.12), dy: wind.dy * H * 0.02)
                out.append(.init(node: node, phase: Double(k) / Double(count), period: (isFog ? 26 : 32) / speedFactor * rng.range(0.85, 1.15),
                                 origin: origin, travel: travel,
                                 baseAlpha: CGFloat((isFog ? 0.35 : 0.5) + effect.density * (isFog ? 0.35 : 0.4)),
                                 flutter: 0, spin: 0))
            }
        case .bamboo:
            // 三档景深：远（小、淡、慢）45%，中 40%，近（大、虚、快）15%
            let count = 10 + Int(effect.density * 26)
            let unit = W / 2560
            for _ in 0..<count {
                let roll = rng.range(0, 1)
                let tier = roll < 0.45 ? 0 : roll < 0.85 ? 1 : 2
                let pool = tier == 2 ? bamboo.blurred : bamboo.sharp
                guard let tex = pool.randomElement(using: &rng) else { break }
                let node = SKSpriteNode(texture: tex)
                let len = CGFloat([85.0, 150.0, 280.0][tier] * rng.range(0.8, 1.2)) * unit
                node.size = CGSize(width: len, height: len * tex.size().height / max(tex.size().width, 1))
                node.alpha = 0
                node.zPosition = CGFloat(tier)
                container.addChild(node)
                let origin = scenePoint(Double(r.minX) + rng.range(-0.15, 0.95) * Double(r.width), Double(r.minY) - 0.06)
                let fall = [0.85, 1.0, 1.35][tier]
                let travel = CGVector(dx: wind.dx * W * 0.28 * fall, dy: -(Double(r.height) + 0.14) * H)
                out.append(.init(node: node, phase: rng.range(0, 1), period: 13 / speedFactor / fall * rng.range(0.8, 1.2),
                                 origin: origin, travel: travel, baseAlpha: CGFloat([0.75, 0.95, 0.85][tier]),
                                 flutter: Double(len) * 0.45, spin: rng.range(0.6, 1.6)))
            }
        case .petals, .leaves:
            let isLeaf = effect.kind == .leaves
            let count = 10 + Int(effect.density * (isLeaf ? 22 : 40))
            let unit = W / 2560
            for _ in 0..<count {
                let node = SKSpriteNode(texture: isLeaf ? leaf : petal)
                let s = CGFloat(rng.range(isLeaf ? 10 : 7, isLeaf ? 18 : 14)) * unit * 1.6
                node.size = CGSize(width: s * 2, height: s * 1.1)
                node.alpha = 0
                container.addChild(node)
                let origin = scenePoint(Double(r.minX) + rng.range(-0.1, 0.9) * Double(r.width), Double(r.minY) - 0.04)
                let travel = CGVector(dx: wind.dx * W * 0.3, dy: -(Double(r.height) + 0.08) * H)
                out.append(.init(node: node, phase: rng.range(0, 1), period: (isLeaf ? 11 : 9) / speedFactor * rng.range(0.8, 1.2),
                                 origin: origin, travel: travel, baseAlpha: 0.92,
                                 flutter: Double(30 * unit * 1.6), spin: rng.range(1, 3)))
            }
        }
        return out
    }
}

/// 可复现的随机数（同一工程每次构建元素分布一致）
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return state
    }
    mutating func range(_ a: Double, _ b: Double) -> Double {
        a + (b - a) * Double(next() % 1_000_000) / 1_000_000
    }
}
