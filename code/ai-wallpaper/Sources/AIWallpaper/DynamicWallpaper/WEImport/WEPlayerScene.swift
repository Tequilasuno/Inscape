import AppKit
import CoreText
import SpriteKit

// WE 场景播放器：把 WEScene 摆成 SpriteKit 节点（场景坐标 = WE 正交投影坐标，原点左下、y 向上，和 SpriteKit 一致）
// 每个图层 = 变换容器（位置 / 缩放 / 旋转 / 可见性，子图层挂在这里）+ 绘制节点（贴图 / 文字，带透明度和效果栈）
//   —— WE 的透明度不往子图层传（「纯色占位符」是透明度 0 的分组父节点），SpriteKit 会传，所以拆两层
// 合成层（util/composelayer，用来画音频条）= 透明精灵 + 「生成类」效果；文字层 = SKLabelNode（字体文件缺失时用等宽体顶上）
// 属性脚本（SceneScript）每帧求值；鼠标视差按图层 parallaxDepth 平移顶层容器
// 桌面渲染：铺满裁切（同 WE）

class WEPlayerScene: SKScene {

    private(set) var unsupported: [String] = []
    private(set) var coverScale: CGFloat = 1
    private(set) var coverOffset: CGPoint = .zero
    private var shaders: [SKShader] = []
    private var startTime: TimeInterval?
    private var lastT: Double = 0
    /// 自测 / 离线渲染：直接指定时间（秒）
    var fixedTime: Double?
    /// 鼠标位置（场景归一化 0–1，原点左下）；nil = 读真实鼠标
    var cursorOverride: (() -> CGPoint)?
    /// 视差系数校准（WE 的具体公式未公开，按录屏对齐）
    static var parallaxGain: Double = 0.1

    private var we: WEScene!
    /// 工作室：根节点（插入粒子等额外节点）、每帧回调（时间 t，帧间隔 dt）
    private(set) var rootNode = SKNode()
    var onUpdate: ((Double, Double) -> Void)?
    /// 图层 id → 顶层容器（工作室按图层做整层漂浮 / 旋转）
    private(set) var containersByID: [Int: SKNode] = [:]
    private var spectrum: WEAudioSpectrum?
    private var scriptHost: WESceneScriptHost?
    private var scripted: [(WEPropertyScript, SKNode, SKNode)] = []        // 脚本、容器、绘制节点
    private var parallaxNodes: [(SKNode, CGPoint, SIMD2<Double>)] = []      // 顶层容器、原位置、视差深度
    private var smoothCursor = CGPoint(x: 0.5, y: 0.5)
    private var particleSystems: [(WEParticleSystem, SKNode)] = []

    /// viewSize = 屏幕 / 离屏视图尺寸；场景按「铺满裁切」（同 WE）把 WE 坐标系缩放居中放进一个根节点
    /// WE 文字字号 → SpriteKit 字号（WE 的 pointsize 不是像素；按录屏里时钟数字的高度校）
    static var textScale: Double = 3.2

    static func build(_ we: WEScene, viewSize: CGSize, spectrum: WEAudioSpectrum? = nil) -> WEPlayerScene {
        let scene = WEPlayerScene(size: viewSize)
        scene.we = we
        // 没有音频也要有一份全 0 的频谱：音频条着色器引用了频谱贴图，缺了就编译失败
        scene.spectrum = spectrum ?? WEAudioSpectrum()
        scene.anchorPoint = .zero
        scene.scaleMode = .resizeFill
        let s = max(viewSize.width / we.width, viewSize.height / we.height)
        let root = scene.rootNode
        root.setScale(s)
        root.position = CGPoint(x: (viewSize.width - we.width * s) / 2, y: (viewSize.height - we.height * s) / 2)
        scene.addChild(root)
        scene.coverScale = s
        scene.coverOffset = root.position
        scene.backgroundColor = NSColor(red: we.clearColor.x, green: we.clearColor.y, blue: we.clearColor.z, alpha: 1)
        if we.layers.contains(where: { !$0.scripts.isEmpty }) { scene.scriptHost = WESceneScriptHost() }

        var containers: [Int: SKNode] = [:]
        for (z, layer) in we.layers.enumerated() {
            let container = SKNode()
            container.position = CGPoint(x: layer.origin.x, y: layer.origin.y)
            container.xScale = layer.scale.x
            container.yScale = layer.scale.y
            container.zRotation = layer.angles.z
            container.isHidden = !layer.visible
            container.zPosition = CGFloat(z)
            container.name = layer.name

            var drawable: SKNode?
            switch layer.kind {
            case .image, .compose:
                let tex: SKTexture
                if layer.kind == .compose {
                    tex = SKTexture(image: NSImage(size: NSSize(width: 4, height: 4)))
                } else if let path = layer.imagePath, let t = WEEffectStack.loadTexture(path) {
                    tex = t
                } else {
                    scene.unsupported.append("\(layer.name)：贴图缺失"); continue
                }
                let sprite = SKSpriteNode(texture: tex)
                sprite.size = CGSize(width: layer.size.x, height: layer.size.y)
                sprite.alpha = layer.alpha
                let texSize = layer.kind == .compose ? CGSize(width: layer.size.x, height: layer.size.y) : tex.size()
                if let built = WEEffectStack.build(layer: layer, scene: we, textureSize: texSize, spectrum: scene.spectrum) {
                    sprite.shader = built.shader
                    scene.shaders.append(built.shader)
                    scene.unsupported += built.unsupported.map { "\(layer.name)：效果 \($0)" }
                } else if layer.kind == .compose {
                    continue                                                   // 合成层没有生成类效果：画不出东西
                } else if layer.color != SIMD3(1, 1, 1) {
                    sprite.color = NSColor(red: layer.color.x, green: layer.color.y, blue: layer.color.z, alpha: 1)
                    sprite.colorBlendFactor = 1
                }
                drawable = sprite
            case .text:
                guard let info = layer.textInfo else { continue }
                let label = SKLabelNode(text: info.text)
                label.fontName = Self.fontName(info.font) ?? "Menlo-Bold"
                if info.font != nil, Self.fontName(info.font) == nil { scene.unsupported.append("\(layer.name)：字体加载失败") }
                if info.font == nil { scene.unsupported.append("\(layer.name)：字体文件缺失（用等宽体代替）") }
                label.fontSize = info.pointSize * Self.textScale
                label.fontColor = NSColor(red: layer.color.x, green: layer.color.y, blue: layer.color.z, alpha: 1)
                label.alpha = layer.alpha
                label.horizontalAlignmentMode = info.align == "left" ? .left : info.align == "right" ? .right : .center
                label.verticalAlignmentMode = .center
                drawable = label
            case .particle:
                if let path = layer.particlePath,
                   let ps = WEParticleSystem(path: path, override: layer.raw["instanceoverride"] as? [String: Any], scene: we) {
                    scene.particleSystems.append((ps, container))
                    drawable = ps
                } else {
                    scene.unsupported.append("\(layer.name)：粒子定义缺失")
                }
            case .sound, .other:
                break
            }
            if let drawable { container.addChild(drawable) }

            // 属性脚本
            if let host = scene.scriptHost {
                for (key, src) in layer.scripts {
                    let prop: WEPropertyScript.Property
                    let initial: Any
                    switch key {
                    case "scale": prop = .scale; initial = layer.scale
                    case "origin": prop = .origin; initial = layer.origin
                    case "angles": prop = .angles; initial = layer.angles
                    case "text": prop = .text; initial = layer.textInfo?.text ?? ""
                    case "visible": prop = .visible; initial = layer.visible
                    default: prop = .alpha; initial = layer.alpha
                    }
                    if let s = WEPropertyScript(host: host, source: src, property: prop, initial: initial) {
                        scene.scripted.append((s, container, drawable ?? container))
                    } else {
                        scene.unsupported.append("\(layer.name)：\(key) 脚本编译失败")
                    }
                }
            }

            if let pid = layer.parent, let parent = containers[pid] {
                parent.addChild(container)
            } else {
                root.addChild(container)
                scene.parallaxNodes.append((container, container.position, layer.parallaxDepth))
            }
            containers[layer.id] = container
        }
        scene.containersByID = containers
        // 看不见的图层不算「不支持」（避免噪声）
        let hidden = Set(we.layers.filter { !$0.visible && $0.scripts["visible"] == nil }.map(\.name))
        scene.unsupported = scene.unsupported.filter { item in !hidden.contains(where: { item.hasPrefix($0 + "：") }) }
        return scene
    }

    /// 字体文件 → PostScript 名（注册到进程）
    private static var registeredFonts: [String: String] = [:]
    static func fontName(_ path: String?) -> String? {
        guard let path else { return nil }
        if let n = registeredFonts[path] { return n }
        let url = URL(fileURLWithPath: path) as CFURL
        CTFontManagerRegisterFontsForURL(url, .process, nil)
        guard let descs = CTFontManagerCreateFontDescriptorsFromURL(url) as? [CTFontDescriptor], let d = descs.first,
              let name = CTFontDescriptorCopyAttribute(d, kCTFontNameAttribute) as? String else { return nil }
        registeredFonts[path] = name
        return name
    }

    override func update(_ currentTime: TimeInterval) {
        let t: Double
        if let fixedTime {
            t = fixedTime
        } else {
            if startTime == nil { startTime = currentTime }
            t = currentTime - (startTime ?? currentTime)
        }
        let dt = max(1.0 / 120, min(0.25, t - lastT))
        lastT = t
        for s in shaders { s.uniformNamed("u_t")?.floatValue = Float(t) }
        defer { onUpdate?(t, dt) }                                       // 放最后：视差先把位置定好，回调再叠漂浮
        spectrum?.update(time: t)

        // 鼠标（归一化，原点左下）
        let cursor: CGPoint
        if let cursorOverride {
            cursor = cursorOverride()
        } else if let screen = NSScreen.main {
            let m = NSEvent.mouseLocation
            cursor = CGPoint(x: m.x / screen.frame.width, y: m.y / screen.frame.height)
        } else {
            cursor = CGPoint(x: 0.5, y: 0.5)
        }
        // 视差：顶层容器按深度平移（延迟 = 指数平滑）
        if we.cameraParallax {
            let k = min(1, dt / max(we.parallaxDelay, 0.01))
            smoothCursor.x += (cursor.x - smoothCursor.x) * k
            smoothCursor.y += (cursor.y - smoothCursor.y) * k
            let dx = (smoothCursor.x - 0.5) * we.width, dy = (smoothCursor.y - 0.5) * we.height
            let g = we.parallaxAmount * we.parallaxMouse * Self.parallaxGain
            for (node, base, depth) in parallaxNodes {
                node.position = CGPoint(x: base.x + dx * g * depth.x, y: base.y + dy * g * depth.y)
            }
        }
        // 粒子（控制点 0 = 鼠标，换到图层本地坐标）
        for (ps, container) in particleSystems where !container.isHidden {
            let world = CGPoint(x: cursor.x * we.width, y: cursor.y * we.height)
            let local = CGPoint(x: (world.x - container.position.x) / max(container.xScale, 1e-6),
                                y: (world.y - container.position.y) / max(container.yScale, 1e-6))
            ps.step(dt: dt, cursorLocal: local)
        }
        // 脚本
        if let host = scriptHost {
            host.setFrame(time: t, frametime: dt, cursor: CGPoint(x: cursor.x * we.width, y: cursor.y * we.height),
                          sceneSize: CGSize(width: we.width, height: we.height))
            host.setAudio(spectrum)
            for (script, container, drawable) in scripted {
                guard let v = script.update() else { continue }
                switch script.property {
                case .scale:
                    let s = WEPropertyScript.vec3(v); container.xScale = s.x; container.yScale = s.y
                case .origin:
                    let o = WEPropertyScript.vec3(v); container.position = CGPoint(x: o.x, y: o.y)
                case .angles:
                    container.zRotation = WEPropertyScript.vec3(v).z
                case .text:
                    (drawable as? SKLabelNode)?.text = v.toString()
                case .visible:
                    container.isHidden = !v.toBool()
                case .alpha:
                    drawable.alpha = v.toDouble()
                }
            }
        }
    }
}
