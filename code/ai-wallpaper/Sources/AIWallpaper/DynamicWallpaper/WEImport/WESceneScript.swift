import Foundation
import JavaScriptCore

// WE SceneScript 运行时（JavaScriptCore，系统自带）：直接跑壁纸里绑在图层属性上的原脚本
// 支持的 API（够这批壁纸用）：engine.frametime / runtime / registerAudioBuffers(n)；createScriptProperties() 构造器；
// Vec3；input.cursorScreenPosition / cursorWorldPosition；thisLayer / thisScene 的空壳（点击动画、播放声音不做）
// 脚本是 ES 模块写法：去掉 export 关键字，包进一个函数作用域，取出 init / update
// 一个属性脚本 = 一个实例；每帧 update(当前值) → 新值

final class WESceneScriptHost {
    let context: JSContext
    private var lastError: String?

    /// 复刻对比：把脚本里的「现在」固定成录屏时刻（秒，1970 起）+ 播放时间
    static var fakeNow: Double?

    init() {
        context = JSContext()!
        context.exceptionHandler = { [weak self] _, ex in
            let msg = ex?.toString() ?? "?"
            if self?.lastError != msg { NSLog("[SceneScript] %@", msg) }
            self?.lastError = msg
        }
        context.evaluateScript(Self.prelude)
        if let now = Self.fakeNow {
            context.evaluateScript("""
            (function() { var Base = Date; var base = \(now * 1000);
              var F = function() { if (arguments.length) { var a = Array.prototype.slice.call(arguments); return new (Function.prototype.bind.apply(Base, [null].concat(a)))(); } return new Base(base + engine.runtime * 1000); };
              F.now = function() { return base + engine.runtime * 1000; }; F.prototype = Base.prototype; Date = F; })();
            """)
        }
    }

    func setFrame(time: Double, frametime: Double, cursor: CGPoint, sceneSize: CGSize) {
        context.evaluateScript("engine.runtime = \(time); engine.frametime = \(frametime); input.cursorScreenPosition = new Vec3(\(cursor.x), \(cursor.y), 0); input.cursorWorldPosition = new Vec3(\(cursor.x), \(cursor.y), 0);")
    }

    /// 把当前频谱写进脚本注册过的缓冲（原地改数组，脚本拿着的引用保持有效）
    func setAudio(_ spectrum: WEAudioSpectrum?) {
        guard let spectrum else { return }
        var js = ""
        for r in WEAudioSpectrum.resolutions {
            guard let cur = spectrum.current[r] else { continue }
            let l = cur.left.map { String(format: "%.4f", $0) }.joined(separator: ","), rr = cur.right.map { String(format: "%.4f", $0) }.joined(separator: ",")
            js += "engine._setAudio(\(r), [\(l)], [\(rr)]);"
        }
        context.evaluateScript(js)
    }

    /// 编译一个属性脚本；失败返回 nil（日志里有原因）
    func instantiate(_ source: String) -> JSValue? {
        var src = source
        // 去掉 ES 模块语法
        src = src.replacingOccurrences(of: #"(?m)^\s*import[^\n]*\n"#, with: "\n", options: .regularExpression)
        src = src.replacingOccurrences(of: #"\bexport\s+(default\s+)?"#, with: "", options: .regularExpression)
        let wrapped = """
        (function() {
            var thisLayer = engine._makeLayer();
            var thisScene = engine._scene;
            \(src)
            ;return {
                init: (typeof init === 'function') ? init : null,
                update: (typeof update === 'function') ? update : null,
                applyUserProperties: (typeof applyUserProperties === 'function') ? applyUserProperties : null
            };
        })()
        """
        let v = context.evaluateScript(wrapped)
        return (v?.isObject ?? false) ? v : nil
    }

    static let prelude = """
    var console = { log: function() {} };
    function Vec3(x, y, z) {
        if (x !== undefined && typeof x === 'object') { this.x = x.x || 0; this.y = x.y || 0; this.z = x.z || 0; return; }
        this.x = x || 0; this.y = (y === undefined ? (x || 0) : y); this.z = (z === undefined ? (x === undefined ? 0 : (y === undefined ? x : 0)) : z);
    }
    Vec3.prototype.add = function(o) { return new Vec3(this.x + o.x, this.y + o.y, this.z + o.z); };
    Vec3.prototype.subtract = function(o) { return new Vec3(this.x - o.x, this.y - o.y, this.z - o.z); };
    Vec3.prototype.multiply = function(s) { return typeof s === 'number' ? new Vec3(this.x * s, this.y * s, this.z * s) : new Vec3(this.x * s.x, this.y * s.y, this.z * s.z); };
    Vec3.prototype.length = function() { return Math.sqrt(this.x * this.x + this.y * this.y + this.z * this.z); };
    Vec3.prototype.copy = function() { return new Vec3(this.x, this.y, this.z); };
    function Vec2(x, y) { this.x = x || 0; this.y = (y === undefined ? (x || 0) : y); }
    var input = { cursorScreenPosition: new Vec3(0,0,0), cursorWorldPosition: new Vec3(0,0,0) };
    var engine = {
        runtime: 0, frametime: 1/30, _buffers: {},
        registerAudioBuffers: function(n) {
            if (!this._buffers[n]) {
                var z = function() { var a = []; for (var i = 0; i < n; i++) a.push(0); return a; };
                this._buffers[n] = { left: z(), right: z(), average: z() };
            }
            return this._buffers[n];
        },
        _setAudio: function(n, l, r) {
            var b = this._buffers[n]; if (!b) return;
            for (var i = 0; i < n; i++) { b.left[i] = l[i]; b.right[i] = r[i]; b.average[i] = (l[i] + r[i]) * 0.5; }
        },
        _makeLayer: function() {
            return { getAnimation: function() { return { play: function() {}, stop: function() {}, pause: function() {} }; },
                     play: function() {}, stop: function() {}, visible: true, origin: new Vec3(0,0,0), scale: new Vec3(1,1,1), angles: new Vec3(0,0,0) };
        },
        _scene: { getLayer: function() { return { play: function() {}, stop: function() {}, visible: true }; } },
        isDesktopDevice: function() { return true; }, isWallpaper: function() { return true; },
        screenResolution: new Vec2(2560, 1440), canvasSize: new Vec2(2560, 1440)
    };
    function createScriptProperties() {
        var values = {};
        var b = {
            addCheckbox: function(o) { values[o.name] = o.value; return b; },
            addSlider: function(o) { values[o.name] = o.value; return b; },
            addText: function(o) { values[o.name] = o.value; return b; },
            addCombo: function(o) { values[o.name] = o.options ? (o.value !== undefined ? o.value : o.options[0].value) : o.value; return b; },
            addColor: function(o) { values[o.name] = o.value; return b; },
            addFile: function(o) { values[o.name] = o.value; return b; },
            addDirectory: function(o) { values[o.name] = o.value; return b; },
            finish: function() { return values; }
        };
        return b;
    }
    """
}

/// 绑在一个图层属性上的脚本实例
final class WEPropertyScript {
    enum Property { case scale, origin, angles, text, visible, alpha }
    let property: Property
    private let instance: JSValue
    private var value: JSValue?

    init?(host: WESceneScriptHost, source: String, property: Property, initial: Any) {
        guard let inst = host.instantiate(source) else { return nil }
        self.property = property
        self.instance = inst
        let ctx = host.context
        switch initial {
        case let v as SIMD3<Double>: value = ctx.evaluateScript("new Vec3(\(v.x), \(v.y), \(v.z))")
        case let s as String: value = JSValue(object: s, in: ctx)
        case let b as Bool: value = JSValue(bool: b, in: ctx)
        case let d as Double: value = JSValue(double: d, in: ctx)
        default: value = JSValue(nullIn: ctx)
        }
        if let initFn = inst.objectForKeyedSubscript("init"), !initFn.isNull, !initFn.isUndefined {
            initFn.call(withArguments: [value as Any])
        }
    }

    /// 每帧：update(当前值) → 新值（脚本没有 update 时返回 nil）
    func update() -> JSValue? {
        guard let fn = instance.objectForKeyedSubscript("update"), !fn.isNull, !fn.isUndefined else { return nil }
        guard let out = fn.call(withArguments: [value as Any]), !out.isUndefined, !out.isNull else { return nil }
        value = out
        return out
    }

    static func vec3(_ v: JSValue) -> SIMD3<Double> {
        SIMD3(v.objectForKeyedSubscript("x")?.toDouble() ?? 0, v.objectForKeyedSubscript("y")?.toDouble() ?? 0, v.objectForKeyedSubscript("z")?.toDouble() ?? 0)
    }
}
