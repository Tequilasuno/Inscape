import Foundation

// 工程命令（规格 §7.5）：卡片、引导任务、对话对工程的一切修改都走这里。
// apply 是纯函数：输入工程 + 配置，输出新工程——便于撤销（快照）与测试。

enum LabCommand: Equatable {
    case setFraming(NormRect?)
    case setSolidBackground(top: UInt32, bottom: UInt32)
    case addMaterialRegion(MaterialEffect)
    case updateMaterialRegion(id: UUID, png: Data, coverage: Double)
    case setMaterialKind(id: UUID, material: Material)
    case setClothAnchor(id: UUID, anchor: NormPoint?)
    case removeMaterial(id: UUID)
    case nudgeMaterial(material: Material, field: String, delta: Int)
    case setFeel(Feel)
    case setWind(WindChoice)
    case addAtmosphere(AtmosphereKind)
    case removeAtmosphere(AtmosphereKind)
    case setAtmosphereRegion(id: UUID, region: NormRect)
    case nudgeAtmosphere(kind: AtmosphereKind, field: String, delta: Int)
    case setParallax(ParallaxChoice)
    // —— M2 人物 ——
    case setPersonLayer(PersonLayer?)
    case toggleBehavior(PersonBehavior, on: Bool)
    case setRigFromTaps([NormPoint])
    case setBlinkLayer(path: String, costYuan: Double)
    // —— M3 头发 / 饰品 ——
    case addHairZone(HairZone)
    case removeHairZone(id: UUID)
    case addAccessory(AccessoryPin)
    case removeAccessory(id: UUID)
    case setEyeCenters([NormPoint])
    // —— M5 流水 ——
    case setFlowStrokes(id: UUID, strokes: [[NormPoint]])
    case setFineParts([FinePart], costYuan: Double)
    case flipFlow

    /// 命令名契约（lab-chat-intents.json 的 command 只能引用这些）。
    /// toggleMaterial / toggleBehavior / setBehaviors 等人物与对话命令在 M2 / M4 实现，名字先占位以便配置校验
    static let names = ["setFraming", "setSolidBackground", "addMaterialRegion", "updateMaterialRegion", "setMaterialKind",
                        "setClothAnchor", "removeMaterial", "nudgeMaterial", "toggleMaterial", "setFeel", "setWind",
                        "addAtmosphere", "removeAtmosphere", "setAtmosphereRegion", "nudgeAtmosphere", "setParallax",
                        "setAtmosphereSelection", "setBehaviors", "toggleBehavior", "setPersonLayer", "setRigFromTaps",
                        "setEyeCenters", "addHairZone", "addAccessory", "setFlowStrokes", "flipFlow", "setFineParts"]

    static let nudgeStep = 0.15
}

enum LabCommandApplier {

    /// - Parameter strengthCap: 当前域的强度上限（lab-presets domains.<域>.strengthCap，缺省 1）
    static func apply(_ command: LabCommand, to project: LabProject, presets: LabPresets, strengthCap: Double = 1) -> LabProject {
        var p = project
        var restyleNeeded = false
        switch command {
        case .setFraming(let rect):
            p.framing = rect
        case .setSolidBackground(let top, let bottom):
            p.background = .solid(top: top, bottom: bottom)
            p.materials = []
            p.framing = nil
        case .addMaterialRegion(let effect):
            p.materials.append(effect)
            restyleNeeded = true
        case .updateMaterialRegion(let id, let png, let coverage):
            if let i = p.materials.firstIndex(where: { $0.id == id }) {
                p.materials[i].regionPNG = png
                p.materials[i].regionCoverage = coverage
            }
        case .setMaterialKind(let id, let material):
            if let i = p.materials.firstIndex(where: { $0.id == id }) {
                p.materials[i].material = material
                if material != .cloth { p.materials[i].anchor = nil }
                restyleNeeded = true
            }
        case .setClothAnchor(let id, let anchor):
            if let i = p.materials.firstIndex(where: { $0.id == id }) { p.materials[i].anchor = anchor }
        case .removeMaterial(let id):
            p.materials.removeAll { $0.id == id }
        case .nudgeMaterial(let material, let field, let delta):
            for i in p.materials.indices where p.materials[i].material == material {
                let d = Double(delta) * LabCommand.nudgeStep
                if field == "speed" {
                    p.materials[i].speedScale = min(max(p.materials[i].speedScale + d * 2, 0.4), 1.8)   // 每档 ±0.3 倍
                } else {
                    p.materials[i].strength = clamp(p.materials[i].strength + d)
                }
                p.materials[i].userTuned = true
            }
        case .setFeel(let feel):
            p.feel = feel
            restyleNeeded = true
        case .setWind(let wind):
            p.wind = wind
            restyleNeeded = true
        case .addAtmosphere(let kind):
            guard !p.atmosphere.contains(where: { $0.kind == kind }) else { break }
            var effect = AtmosphereEffect(kind: kind)
            if let k = presets.atmosphere.kinds[kind.rawValue], k.defaultRegion.count == 4 {
                effect.region = NormRect(x: k.defaultRegion[0], y: k.defaultRegion[1], width: k.defaultRegion[2], height: k.defaultRegion[3])
                effect.inFront = k.inFront
            }
            p.atmosphere.append(effect)
            restyleNeeded = true
        case .removeAtmosphere(let kind):
            p.atmosphere.removeAll { $0.kind == kind }
        case .setAtmosphereRegion(let id, let region):
            if let i = p.atmosphere.firstIndex(where: { $0.id == id }) {
                p.atmosphere[i].region = region
                p.atmosphere[i].userTuned = true
            }
        case .nudgeAtmosphere(let kind, let field, let delta):
            for i in p.atmosphere.indices where p.atmosphere[i].kind == kind {
                let d = Double(delta) * LabCommand.nudgeStep
                if field == "speed" {
                    p.atmosphere[i].speed = clamp(p.atmosphere[i].speed + d)
                } else {
                    p.atmosphere[i].density = clamp(p.atmosphere[i].density + d)
                }
                p.atmosphere[i].userTuned = true
            }
        case .setParallax(let choice):
            p.parallaxChoice = choice
            p.parallax = strength(of: choice, presets: presets)
        case .setPersonLayer(let layer):
            // 分层后背景换成补洞图；取消分层回到原图（原图始终只读）
            p.person = layer
            if let layer {
                if p.originalImagePath == nil { p.originalImagePath = p.background.imagePath }
                p.background = .image(path: layer.filledBackgroundPath)
            } else if let original = p.originalImagePath {
                p.background = .image(path: original)
            }
        case .toggleBehavior(let behavior, let on):
            if on { p.person?.behaviors.insert(behavior) } else { p.person?.behaviors.remove(behavior) }
        case .setRigFromTaps(let points):
            p.person?.rig = points
            p.person?.rigSource = .userTaps
        case .setBlinkLayer(let path, let cost):
            p.person?.blinkLayerPath = path
            p.person?.spentYuan += cost
            p.person?.behaviors.insert(.blink)
        case .addHairZone(let zone):
            p.person?.hairZones.append(zone)
            p.person?.behaviors.insert(.hair)
        case .removeHairZone(let id):
            p.person?.hairZones.removeAll { $0.id == id }
            if p.person?.hairZones.isEmpty == true { p.person?.behaviors.remove(.hair) }
        case .addAccessory(let pin):
            p.person?.accessories.append(pin)
            p.person?.behaviors.insert(.accessory)
        case .removeAccessory(let id):
            p.person?.accessories.removeAll { $0.id == id }
            if p.person?.accessories.isEmpty == true { p.person?.behaviors.remove(.accessory) }
        case .setFlowStrokes(let id, let strokes):
            if let i = p.materials.firstIndex(where: { $0.id == id }) { p.materials[i].flowStrokes = strokes }
        case .setFineParts(let parts, let cost):
            p.person?.fineParts = parts
            p.person?.spentYuan += cost
            if !parts.isEmpty { p.person?.behaviors.insert(.hair) }
        case .flipFlow:
            // 「水流反了」：所有流水的笔画倒过来；没画过流向的跟风向走，翻转 = 风向掉头
            var flippedWind = false
            for i in p.materials.indices where p.materials[i].material == .flow {
                if p.materials[i].flowStrokes.isEmpty { flippedWind = true }
                p.materials[i].flowStrokes = p.materials[i].flowStrokes.map { Array($0.reversed()) }
            }
            if flippedWind {
                let flipped: WindChoice = p.wind == .rightToLeft ? .leftToRight : .rightToLeft
                p.wind = flipped
                restyleNeeded = true
            }
        case .setEyeCenters(let centers):
            p.person?.eyeCenters = centers
            if centers.count == 2 { p.person?.behaviors.insert(.eyes) } else { p.person?.behaviors.remove(.eyes) }
        }
        return restyleNeeded ? restyle(p, presets: presets, strengthCap: strengthCap) : p
    }

    /// 按当前 feel + 风向重写所有未被用户单独调过的条目（规格 §4.6）
    static func restyle(_ project: LabProject, presets: LabPresets, strengthCap: Double = 1) -> LabProject {
        var p = project
        guard let feel = presets.feel[p.feel.rawValue], let wind = presets.wind[p.wind.rawValue] else { return p }
        p.windDegrees = wind.degrees
        for i in p.materials.indices where !p.materials[i].userTuned {
            let m = p.materials[i].material
            let sway = (m == .foliage || m == .cloth) ? wind.swayFactor : 1
            p.materials[i].strength = clamp(min(feel.materialStrength, strengthCap) * sway)
            if m != .water { p.materials[i].secondary = clamp(feel.materialSpeed) }   // 水面的 secondary 是「波光多少」
        }
        for i in p.atmosphere.indices where !p.atmosphere[i].userTuned {
            p.atmosphere[i].density = clamp(feel.atmosphereDensity)
            p.atmosphere[i].speed = clamp(feel.atmosphereSpeed * (wind.atmosphereSpeedFactor ?? 1))
        }
        return p
    }

    static func strength(of choice: ParallaxChoice, presets: LabPresets) -> Double {
        switch choice {
        case .off: return presets.parallax.off.strength
        case .subtle: return presets.parallax.subtle.strength
        case .strong: return presets.parallax.strong.strength
        }
    }

    private static func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }
}
