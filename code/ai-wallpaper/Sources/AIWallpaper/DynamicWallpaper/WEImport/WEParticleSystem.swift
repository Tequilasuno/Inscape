import AppKit
import SpriteKit

// WE 粒子系统（复刻用的子集，按 WE 粒子 JSON 的字段名实现；行为对着录屏校）
// 发射器：sphererandom（origin / distancemin/max / directions / rate / speedmin/max）
// 初始化：lifetimerandom / sizerandom / velocityrandom / colorrandom / mapsequencearoundcontrolpoint
// 运算：movement（gravity / drag）/ oscillateposition / alphafade / sizechange / controlpointattract / vortex
// 渲染：sprite / spritetrail（沿速度拉长）/ rope（按生成顺序连线）
// 控制点 0 的 flags & 1 = 跟随鼠标；图层的 instanceoverride（count / rate / lifetime / size / speed / alpha / colorn）是倍率
// 坐标：粒子位置用图层本地坐标（场景坐标 − 图层原点），y 向上

final class WEParticleSystem: SKNode {

    private struct P {
        var pos: CGPoint
        var vel: CGVector
        var age: Double
        var life: Double
        var size: Double
        var color: SIMD3<Double>
        var phase: Double
        var freq: Double
        var oscScale: Double
        var seq: Int
        var node: SKSpriteNode?
    }

    private var particles: [P] = []
    private var emitAccum = 0.0
    private var spawned = 0
    private let def: [String: Any]
    private let texture: SKTexture?
    private let additive: Bool
    private let isRope: Bool
    private let isTrail: Bool
    private var rope: SKShapeNode?
    private var cp: [CGPoint] = Array(repeating: .zero, count: 8)
    private var cpFollowsCursor: [Bool] = Array(repeating: false, count: 8)
    private var cpOffset: [CGPoint] = Array(repeating: .zero, count: 8)
    private var rng = SystemRandomNumberGenerator()
    // instanceoverride 倍率
    private let mCount, mRate, mLife, mSize, mSpeed, mAlpha: Double
    private let mColor: SIMD3<Double>
    private var warmedUp = false

    init?(path: String, override o: [String: Any]?, scene we: WEScene) {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        def = json
        func ov(_ k: String) -> Double { WEScene.num(o?[k]) ?? 1 }
        mCount = ov("count"); mRate = ov("rate"); mLife = ov("lifetime"); mSize = ov("size"); mSpeed = ov("speed"); mAlpha = ov("alpha")
        mColor = WEScene.vec3(o?["colorn"]) ?? SIMD3(1, 1, 1)
        // 材质 → 贴图 + 混合
        var tex: SKTexture?
        var add = false
        if let matRel = json["material"] as? String, let matPath = we.resolve(matRel),
           let md = try? Data(contentsOf: URL(fileURLWithPath: matPath)),
           let mat = try? JSONSerialization.jsonObject(with: md) as? [String: Any],
           let pass = (mat["passes"] as? [[String: Any]])?.first {
            add = (pass["blending"] as? String) == "additive"
            if let t = (pass["textures"] as? [Any])?.first as? String, let tp = we.resolve(t) { tex = WEEffectStack.loadTexture(tp) }
        }
        texture = tex
        additive = add
        let renderer = ((json["renderer"] as? [[String: Any]])?.first?["name"] as? String) ?? "sprite"
        isRope = renderer == "rope"
        isTrail = renderer == "spritetrail"
        super.init()
        for c in json["controlpoint"] as? [[String: Any]] ?? [] {
            guard let id = (c["id"] as? NSNumber)?.intValue, id < 8 else { continue }
            cpFollowsCursor[id] = (((c["flags"] as? NSNumber)?.intValue ?? 0) & 1) == 1
            if let off = WEScene.vec3(c["offset"]) { cpOffset[id] = CGPoint(x: off.x, y: off.y) }
        }
        if isRope {
            let r = SKShapeNode()
            r.lineCap = .round
            r.lineJoin = .round
            r.blendMode = additive ? .add : .alpha
            addChild(r)
            rope = r
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private var emitter: [String: Any] { (def["emitter"] as? [[String: Any]])?.first ?? [:] }
    private var maxCount: Int { Int(Double((def["maxcount"] as? NSNumber)?.intValue ?? 100) * mCount) }

    private func rand(_ a: Double, _ b: Double) -> Double { a == b ? a : Double.random(in: min(a, b)...max(a, b), using: &rng) }

    /// cursorLocal = 鼠标在本图层坐标
    func step(dt: Double, cursorLocal: CGPoint) {
        for i in 0..<8 { cp[i] = cpFollowsCursor[i] ? CGPoint(x: cursorLocal.x + cpOffset[i].x, y: cursorLocal.y + cpOffset[i].y) : cpOffset[i] }
        if !warmedUp {
            warmedUp = true
            let start = (def["starttime"] as? NSNumber)?.doubleValue ?? 0
            var t = 0.0
            while t < start { simulate(dt: 1.0 / 15, render: false); t += 1.0 / 15 }
        }
        simulate(dt: dt, render: true)
    }

    private func simulate(dt: Double, render: Bool) {
        // 发射
        let e = emitter
        let rate = ((e["rate"] as? NSNumber)?.doubleValue ?? 10) * mRate
        emitAccum += rate * dt
        while emitAccum >= 1 {
            emitAccum -= 1
            if particles.count < maxCount { particles.append(spawn()) }
        }
        // 运算
        let ops = def["operator"] as? [[String: Any]] ?? []
        var alive: [P] = []
        alive.reserveCapacity(particles.count)
        for var p in particles {
            p.age += dt
            if p.age >= p.life { p.node?.removeFromParent(); continue }
            for op in ops {
                switch op["name"] as? String ?? "" {
                case "movement":
                    let g = WEScene.vec3(op["gravity"]) ?? .zero
                    p.vel.dx += g.x * dt; p.vel.dy += g.y * dt
                    let drag = WEScene.num(op["drag"]) ?? 0
                    if drag > 0 { let k = max(0, 1 - drag * dt); p.vel.dx *= k; p.vel.dy *= k }
                case "controlpointattract":
                    let id = Int(WEScene.num(op["controlpoint"]) ?? 0)
                    let o = WEScene.vec3(op["origin"]) ?? .zero
                    let target = CGPoint(x: cp[min(id, 7)].x + o.x, y: cp[min(id, 7)].y + o.y)
                    let dx = target.x - p.pos.x, dy = target.y - p.pos.y
                    let d = max(1, (dx * dx + dy * dy).squareRoot())
                    let threshold = WEScene.num(op["threshold"]) ?? 100
                    if d < threshold {
                        let s = (WEScene.num(op["scale"]) ?? 1) * dt
                        p.vel.dx += dx / d * s; p.vel.dy += dy / d * s
                    }
                case "vortex":
                    let id = Int(WEScene.num(op["controlpoint"]) ?? 0)
                    let c = cp[min(id, 7)]
                    let dx = p.pos.x - c.x, dy = p.pos.y - c.y
                    let d = max(1, (dx * dx + dy * dy).squareRoot())
                    let inner = WEScene.num(op["distanceinner"]) ?? 0, outer = WEScene.num(op["distanceouter"]) ?? 100
                    let si = WEScene.num(op["speedinner"]) ?? 100, so = WEScene.num(op["speedouter"]) ?? 0
                    let k = d <= inner ? 0 : d >= outer ? 1 : (d - inner) / max(outer - inner, 1)
                    let sp = (si + (so - si) * k) * dt
                    p.pos.x += -dy / d * sp; p.pos.y += dx / d * sp
                default:
                    break
                }
            }
            p.pos.x += p.vel.dx * dt
            p.pos.y += p.vel.dy * dt
            alive.append(p)
        }
        particles = alive
        guard render else { return }
        draw(ops: ops)
    }

    private func spawn() -> P {
        let e = emitter
        let origin = WEScene.vec3(e["origin"]) ?? .zero
        let dmin = WEScene.num(e["distancemin"]) ?? 0, dmax = WEScene.num(e["distancemax"]) ?? 0
        let dirs = WEScene.vec3(e["directions"]) ?? SIMD3(1, 1, 0)
        let ang = rand(0, 2 * .pi)
        let r = rand(dmin, dmax)
        var pos = CGPoint(x: origin.x + cos(ang) * r * dirs.x, y: origin.y + sin(ang) * r * dirs.y)
        let emitterFollows = (((e["flags"] as? NSNumber)?.intValue ?? 0) & 2) == 2 || cpFollowsCursor[0] && isRope
        if emitterFollows { pos = CGPoint(x: pos.x + cp[0].x, y: pos.y + cp[0].y) }
        let sp = rand(WEScene.num(e["speedmin"]) ?? 0, WEScene.num(e["speedmax"]) ?? 0)
        var vel = CGVector(dx: cos(ang) * sp, dy: sin(ang) * sp)
        var life = 1.0, size = 20.0, color = SIMD3<Double>(1, 1, 1)
        for ini in def["initializer"] as? [[String: Any]] ?? [] {
            switch ini["name"] as? String ?? "" {
            case "lifetimerandom": life = rand(WEScene.num(ini["min"]) ?? 1, WEScene.num(ini["max"]) ?? 1)
            case "sizerandom": size = rand(WEScene.num(ini["min"]) ?? 20, WEScene.num(ini["max"]) ?? 20)
            case "velocityrandom":
                let a = WEScene.vec3(ini["min"]) ?? .zero, b = WEScene.vec3(ini["max"]) ?? .zero
                vel = CGVector(dx: vel.dx + rand(a.x, b.x), dy: vel.dy + rand(a.y, b.y))
            case "colorrandom":
                let a = WEScene.vec3(ini["min"]) ?? SIMD3(255, 255, 255), b = WEScene.vec3(ini["max"]) ?? SIMD3(255, 255, 255)
                let k = rand(0, 1)
                color = (a + (b - a) * k) / 255
            case "mapsequencearoundcontrolpoint":
                let count = max(1, Int(WEScene.num(ini["count"]) ?? 5))
                let a = Double(spawned % count) / Double(count) * 2 * .pi
                let smin = WEScene.vec3(ini["speedmin"]) ?? .zero, smax = WEScene.vec3(ini["speedmax"]) ?? .zero
                let s = SIMD3(rand(smin.x, smax.x), rand(smin.y, smax.y), 0)
                pos = cp[0]
                vel = CGVector(dx: vel.dx + s.x * cos(a) - s.y * sin(a), dy: vel.dy + s.x * sin(a) + s.y * cos(a))
            default: break
            }
        }
        spawned += 1
        let osc = (def["operator"] as? [[String: Any]] ?? []).first { ($0["name"] as? String) == "oscillateposition" }
        return P(pos: pos, vel: CGVector(dx: vel.dx * mSpeed, dy: vel.dy * mSpeed), age: 0, life: life * mLife, size: size * mSize,
                 color: color * mColor, phase: rand(WEScene.num(osc?["phasemin"]) ?? 0, WEScene.num(osc?["phasemax"]) ?? 0),
                 freq: rand(WEScene.num(osc?["frequencymin"]) ?? 0, WEScene.num(osc?["frequencymax"]) ?? 0),
                 oscScale: rand(WEScene.num(osc?["scalemin"]) ?? 0, WEScene.num(osc?["scalemax"]) ?? 0), seq: spawned, node: nil)
    }

    private func draw(ops: [[String: Any]]) {
        let osc = ops.first { ($0["name"] as? String) == "oscillateposition" }
        let mask = WEScene.vec3(osc?["mask"]) ?? SIMD3(1, 1, 0)
        let fade = ops.first { ($0["name"] as? String) == "alphafade" }
        let fin = WEScene.num(fade?["fadeintime"]) ?? 0.5, fout = WEScene.num(fade?["fadeouttime"]) ?? 0.5
        let sizeOps = ops.filter { ($0["name"] as? String) == "sizechange" }
        func alpha(_ p: P) -> Double {
            guard fade != nil else { return 1 }
            let x = p.age / max(p.life, 1e-6)
            var a = 1.0
            if fin > 0 && x < fin { a = x / fin }
            if fout > 0 && x > 1 - fout { a = min(a, (1 - x) / fout) }
            return a
        }
        func sizeMul(_ p: P) -> Double {
            var m = 1.0
            let x = p.age / max(p.life, 1e-6)
            for s in sizeOps {
                let st = WEScene.num(s["starttime"]) ?? 0, et = WEScene.num(s["endtime"]) ?? 1
                let sv = WEScene.num(s["startvalue"]) ?? 1, ev = WEScene.num(s["endvalue"]) ?? 0
                if x < st { continue }
                let k = min(1, (x - st) / max(et - st, 1e-6))
                m *= sv + (ev - sv) * k
            }
            return m
        }
        if isRope, let rope {
            let pts = particles.sorted { $0.seq < $1.seq }.map(\.pos)
            let path = CGMutablePath()
            if let f = pts.first { path.move(to: f); for q in pts.dropFirst() { path.addLine(to: q) } }
            rope.path = path
            let avg = particles.isEmpty ? 0 : particles.map(\.size).reduce(0, +) / Double(particles.count)
            rope.lineWidth = avg
            let c = particles.first?.color ?? SIMD3(1, 1, 1)
            rope.strokeColor = NSColor(red: c.x, green: c.y, blue: c.z, alpha: mAlpha)
            return
        }
        for i in particles.indices {
            var p = particles[i]
            if p.node == nil {
                let n = SKSpriteNode(texture: texture)
                n.blendMode = additive ? .add : .alpha
                addChild(n)
                p.node = n
            }
            guard let n = p.node else { continue }
            let o = osc != nil ? sin(2 * .pi * p.freq * p.age + p.phase * 2 * .pi) * p.oscScale : 0
            n.position = CGPoint(x: p.pos.x + o * mask.x, y: p.pos.y + o * mask.y)
            let s = max(0.5, p.size * sizeMul(p))
            if isTrail {
                let speed = (p.vel.dx * p.vel.dx + p.vel.dy * p.vel.dy).squareRoot()
                n.size = CGSize(width: s, height: s + min(speed * 0.05, s))
                n.zRotation = atan2(p.vel.dy, p.vel.dx) - .pi / 2
            } else {
                n.size = CGSize(width: s, height: s)
            }
            n.color = NSColor(red: p.color.x, green: p.color.y, blue: p.color.z, alpha: 1)
            n.colorBlendFactor = 1
            n.alpha = alpha(p) * mAlpha
            particles[i] = p
        }
    }
}
