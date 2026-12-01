import Foundation

// WE 场景导入（学习用：复刻 WE 壁纸到我们的引擎，验收对比用）
// 读解包后的 scene.json：图层（图片 / 文字 / 粒子 / 声音）+ 每层效果栈（效果名 + 各 pass 的常量 / 贴图 / 组合开关）
// 文件查找顺序同 WE：先壁纸包（unpacked/），再 WE 内置资源（we_assets/）
// 用户属性绑定的值（{"user": ..., "value": ...}）取默认值

struct WEScene {
    struct Pass {
        var constants: [String: [Double]] = [:]     // 数值 / 向量统一成 [Double]
        var textures: [String?] = []
        var combos: [String: Int] = [:]
    }
    struct Effect {
        let name: String                            // effects/<name>/effect.json 里的 <name>（workshop 效果取目录名）
        let visible: Bool
        let passes: [Pass]
    }
    enum Kind { case image, compose, text, particle, sound, other }
    struct TextInfo {
        var text: String
        var font: String?                           // 解析后的字体文件路径
        var pointSize: Double
        var align: String
    }
    struct Layer {
        let id: Int
        let name: String
        let kind: Kind
        var visible: Bool
        let origin: SIMD3<Double>
        let size: SIMD2<Double>
        let scale: SIMD3<Double>
        let angles: SIMD3<Double>
        let alpha: Double
        let color: SIMD3<Double>
        let parent: Int?
        let imagePath: String?                      // 解析后的贴图绝对路径
        let effects: [Effect]
        let parallaxDepth: SIMD2<Double>
        let scripts: [String: String]               // 属性名 → SceneScript 源码（scale / origin / angles / text / visible / alpha）
        let textInfo: TextInfo?
        let particlePath: String?
        let raw: [String: Any]
    }

    let root: URL                                   // unpacked/
    let assets: URL?                                // we_assets/
    let width: Double
    let height: Double
    let cameraParallax: Bool
    let parallaxAmount: Double
    let parallaxDelay: Double
    let parallaxMouse: Double
    let clearColor: SIMD3<Double>
    var layers: [Layer]

    /// 资源路径：先壁纸包、再 WE 内置资源；贴图名补 materials/ 与 .png
    func resolve(_ rel: String) -> String? {
        if rel.hasPrefix("/") { return FileManager.default.fileExists(atPath: rel) ? rel : nil }   // 工作室：直接给绝对路径
        var candidates = [rel]
        if !rel.contains(".") { candidates += ["materials/\(rel).png", "\(rel).png"] }
        for c in candidates {
            for base in [root, assets].compactMap({ $0 }) {
                let p = base.appendingPathComponent(c).path
                if FileManager.default.fileExists(atPath: p) { return p }
            }
        }
        return nil
    }

    // MARK: - 解析

    enum LoadError: LocalizedError {
        case missing(String)
        var errorDescription: String? { if case .missing(let s) = self { return "找不到 \(s)" }; return nil }
    }

    /// dir = 壁纸目录（含 unpacked/、we_assets/）
    static func load(dir: URL) throws -> WEScene {
        let root = dir.appendingPathComponent("unpacked")
        let assets = dir.appendingPathComponent("we_assets")
        guard let data = try? Data(contentsOf: root.appendingPathComponent("scene.json")),
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LoadError.missing("scene.json") }
        let general = json["general"] as? [String: Any] ?? [:]
        let ortho = general["orthogonalprojection"] as? [String: Any] ?? [:]
        var scene = WEScene(root: root, assets: FileManager.default.fileExists(atPath: assets.path) ? assets : nil,
                            width: num(ortho["width"]) ?? 1920, height: num(ortho["height"]) ?? 1080,
                            cameraParallax: bool(general["cameraparallax"]) ?? false,
                            parallaxAmount: num(general["cameraparallaxamount"]) ?? 0.5,
                            parallaxDelay: num(general["cameraparallaxdelay"]) ?? 0.1,
                            parallaxMouse: num(general["cameraparallaxmouseinfluence"]) ?? 0,
                            clearColor: vec3(general["clearcolor"]) ?? SIMD3(0.7, 0.7, 0.7),
                            layers: [])
        for obj in json["objects"] as? [[String: Any]] ?? [] {
            scene.layers.append(scene.parseLayer(obj))
        }
        return scene
    }

    private func parseLayer(_ o: [String: Any]) -> Layer {
        var kind: Kind = o["image"] != nil ? .image : o["text"] != nil ? .text : o["particle"] != nil ? .particle
            : o["sound"] != nil ? .sound : .other
        var imagePath: String?
        if let model = Self.str(o["image"]) {
            if model.hasSuffix("util/composelayer.json") { kind = .compose } else { imagePath = texturePath(model: model) }
        }
        var scripts: [String: String] = [:]
        for key in ["scale", "origin", "angles", "text", "visible", "alpha"] {
            if let d = o[key] as? [String: Any], let src = d["script"] as? String { scripts[key] = src }
        }
        var textInfo: TextInfo?
        if kind == .text {
            let t = o["text"]
            textInfo = TextInfo(text: Self.str(t) ?? "", font: Self.str(o["font"]).flatMap(resolve),
                                pointSize: Self.num(o["pointsize"]) ?? 32, align: Self.str(o["horizontalalign"]) ?? "center")
        }
        let particlePath = kind == .particle ? Self.str(o["particle"]).flatMap(resolve) : nil
        let effects: [Effect] = (o["effects"] as? [[String: Any]] ?? []).map { e in
            let file = Self.str(e["file"]) ?? ""
            let comps = file.split(separator: "/").map(String.init)
            let name = comps.count >= 2 ? comps[comps.count - 2] : file
            let passes: [Pass] = (e["passes"] as? [[String: Any]] ?? []).map { p in
                var pass = Pass()
                for (k, v) in p["constantshadervalues"] as? [String: Any] ?? [:] {
                    if let arr = Self.numbers(Self.unwrap(v)) { pass.constants[k] = arr }
                }
                pass.textures = (p["textures"] as? [Any] ?? []).map { $0 as? String }
                for (k, v) in p["combos"] as? [String: Any] ?? [:] { pass.combos[k] = Int(Self.num(v) ?? 0) }
                return pass
            }
            return Effect(name: name, visible: Self.bool(e["visible"]) ?? true, passes: passes)
        }
        return Layer(id: Int(Self.num(o["id"]) ?? 0), name: Self.str(o["name"]) ?? "",
                     kind: kind, visible: Self.bool(o["visible"]) ?? true,
                     origin: Self.vec3(o["origin"]) ?? .zero,
                     size: { let v = Self.numbers(Self.unwrap(o["size"])) ?? []; return v.count >= 2 ? SIMD2(v[0], v[1]) : SIMD2(0, 0) }(),
                     scale: Self.vec3(o["scale"]) ?? SIMD3(1, 1, 1),
                     angles: Self.vec3(o["angles"]) ?? .zero,
                     alpha: Self.num(o["alpha"]) ?? 1,
                     color: Self.vec3(o["color"]) ?? SIMD3(1, 1, 1),
                     parent: (o["parent"]).flatMap { Self.num($0) }.map { Int($0) },
                     imagePath: imagePath, effects: effects,
                     parallaxDepth: { let v = Self.numbers(Self.unwrap(o["parallaxDepth"])) ?? []; return v.count >= 2 ? SIMD2(v[0], v[1]) : SIMD2(1, 1) }(),
                     scripts: scripts, textInfo: textInfo, particlePath: particlePath,
                     raw: o)
    }

    /// models/x.json → materials/x.json → 第一张贴图
    private func texturePath(model: String) -> String? {
        guard let mp = resolve(model), let md = try? Data(contentsOf: URL(fileURLWithPath: mp)),
              let mj = try? JSONSerialization.jsonObject(with: md) as? [String: Any],
              let matRel = mj["material"] as? String, let matPath = resolve(matRel),
              let matData = try? Data(contentsOf: URL(fileURLWithPath: matPath)),
              let mat = try? JSONSerialization.jsonObject(with: matData) as? [String: Any],
              let pass = (mat["passes"] as? [[String: Any]])?.first,
              let tex = (pass["textures"] as? [Any])?.first as? String else { return nil }
        return resolve(tex)
    }

    // MARK: - 取值（属性可能包成 {"user": ..., "value": ...}）

    static func unwrap(_ v: Any?) -> Any? {
        if let d = v as? [String: Any] {
            if let inner = d["value"] { return inner }
            if d["script"] != nil { return nil }            // 纯脚本属性：初值走默认
        }
        return v
    }
    static func str(_ v: Any?) -> String? { unwrap(v) as? String }
    static func bool(_ v: Any?) -> Bool? {
        let u = unwrap(v)
        if let b = u as? Bool { return b }
        if let n = u as? NSNumber { return n.boolValue }
        return nil
    }
    static func num(_ v: Any?) -> Double? {
        let u = unwrap(v)
        if let n = u as? NSNumber { return n.doubleValue }
        if let s = u as? String { return Double(s.split(separator: " ").first.map(String.init) ?? "") }
        return nil
    }
    static func numbers(_ v: Any?) -> [Double]? {
        if let n = v as? NSNumber { return [n.doubleValue] }
        if let s = v as? String {
            let parts = s.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
            return parts.isEmpty ? nil : parts
        }
        if let a = v as? [Any] { let r = a.compactMap { ($0 as? NSNumber)?.doubleValue }; return r.isEmpty ? nil : r }
        return nil
    }
    static func vec3(_ v: Any?) -> SIMD3<Double>? {
        guard let a = numbers(unwrap(v)), a.count >= 3 else { return nil }
        return SIMD3(a[0], a[1], a[2])
    }
}

extension WEScene.Pass {
    func value(_ key: String, _ fallback: Double) -> Double { constants[key]?.first ?? fallback }
    func vec(_ key: String, _ fallback: [Double]) -> [Double] { constants[key] ?? fallback }
    func combo(_ key: String, _ fallback: Int) -> Int { combos[key] ?? fallback }
    func texture(_ index: Int) -> String? { index < textures.count ? textures[index] : nil }
}
