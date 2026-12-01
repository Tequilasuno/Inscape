import SpriteKit

// 背景像素效果 = 材质预设（规格 §三）。用户圈区域、选材质；不接触原始参数。
// 旧 EffectRegistry 实测「很假」的根因：位移按画面比例（水流 12% ≈ 300px）、摇摆锚点反向、不分材质。
// 新规则：
// - 位移以像素计（2560 宽为基准，按实际纹理宽度折算），每种材质有双线标定：可见下限 ~ 安全上限
// - 权重图 R = 区域羽化 × 线稿保护；G = 布料锚点坐标（0=固定端，1=自由端）
// - 时间用自定义 u_t（场景每帧写入）：暂停即冻结、可复现；内置 u_time 按真实时钟走，不受暂停控制
// - 水面波光 = 随机闪点（哈希格子），禁止规则周期图案（spike 中正弦相乘出过网格点阵）

struct MaterialSpec {
    let material: Material
    let displayName: String
    let icon: String
    let summary: String
    let minPx: Double          // 可见下限（强度 0 时）
    let maxPx: Double          // 安全上限（强度 1 时）
    let secondaryName: String
    let shaderSource: String
}

enum MaterialCatalog {

    static let referenceWidth = 2560.0

    static func spec(_ material: Material) -> MaterialSpec {
        switch material {
        case .water: return water
        case .foliage: return foliage
        case .cloth: return cloth
        case .light: return light
        case .flow: return flow
        case .sky: return sky
        }
    }

    static let all: [Material] = [.water, .foliage, .cloth, .light, .flow, .sky]

    // MARK: - M5（着色器派生自 WE，见 WEDerived/MaterialShadersM5.swift）

    /// 流水：u_amp = 每个周期纹理沿流向滑动的像素（不是扭曲，可比其他材质大）
    private static let flow = MaterialSpec(
        material: .flow, displayName: "流水", icon: "arrow.right.to.line", summary: "河、溪、瀑布顺着流",
        minPx: 10, maxPx: 36, secondaryName: "速度", shaderSource: MaterialShadersM5.flow)

    /// 原图里的云：u_amp = 噪声推动的最大像素
    private static let sky = MaterialSpec(
        material: .sky, displayName: "云", icon: "cloud", summary: "原图里的云慢慢飘",
        minPx: 4, maxPx: 16, secondaryName: "速度", shaderSource: MaterialShadersM5.sky)

    // MARK: - 水面：小幅波动 + 波光闪烁

    private static let water = MaterialSpec(
        material: .water, displayName: "水面", icon: "water.waves", summary: "波光 + 轻微波动",
        minPx: 1.5, maxPx: 6, secondaryName: "波光",
        shaderSource: """
        void main() {
            vec2 uv = v_tex_coord;
            vec4 w = texture2D(u_weight, uv);
            float m = w.r;
            vec2 p = uv / u_texel - u_wind * u_t * u_speed * 6.0;   // M5：波纹顺着风向（流向）缓慢推移
            float k = 6.2831853 / 40.0;
            float t = u_t * u_speed;
            vec2 d = vec2((sin(p.y * k * 0.7 + p.x * k * 0.3 + t) + 0.5 * sin(p.x * k * 1.3 - 2.0 * t)) / 1.5,
                          cos(p.x * k * 0.5 + p.y * k + t) * 0.5) * u_amp * m;
            vec4 c = texture2D(u_texture, uv + d * u_texel);
            vec2 cellSize = vec2(30.0, 14.0);
            vec2 cell = floor(p / cellSize);
            float h = fract(sin(dot(cell, vec2(127.1, 311.7))) * 43758.5453);
            if (h < u_secondary * 0.4) {
                vec2 f = fract(p / cellSize) - 0.5;
                float e = exp(-(f.x * f.x * 16.0 + f.y * f.y * 80.0));
                float tw = pow(max(sin(u_t * (0.8 + h * 3.0) + h * 40.0), 0.0), 6.0);
                c.rgb += vec3(1.0, 0.93, 0.96) * e * tw * m * 0.85 * c.a;
            }
            gl_FragColor = c;
        }
        """)

    // MARK: - 树叶 / 草：阵风轻摇（空间低频相位，主要水平）

    private static let foliage = MaterialSpec(
        material: .foliage, displayName: "树叶 / 草", icon: "leaf", summary: "阵风轻摇",
        minPx: 1, maxPx: 4, secondaryName: "速度",
        shaderSource: MaterialShadersM5.foliage)     // M5：对照 WE foliagesway 改为不重复的正弦叠加

    /// 原自写的阵风版树叶（M5 前在用）。发布前若删除 WE 派生代码，换回这个即可（发布前风险清单）
    static let legacyFoliageSource = """
        void main() {
            vec2 uv = v_tex_coord;
            float m = texture2D(u_weight, uv).r;
            vec2 p = uv / u_texel;
            float t = u_t * u_speed;
            float gust = sin(t + dot(uv, u_wind) * 3.0 + uv.y * 2.0);
            float flutter = sin(2.0 * t + (p.x + p.y) * 6.2831853 / 90.0);
            vec2 d = vec2((gust * 0.7 + flutter * 0.3) * u_wind.x,
                          0.25 * cos(2.0 * t + p.x * 6.2831853 / 120.0)) * u_amp * m;
            gl_FragColor = texture2D(u_texture, uv + d * u_texel);
        }
        """

    // MARK: - 布料：固定端不动、自由端摆，波沿下摆传播

    private static let cloth = MaterialSpec(
        material: .cloth, displayName: "布料", icon: "flag", summary: "旗帜、帘子、衣摆",
        minPx: 1.5, maxPx: 5, secondaryName: "速度",
        shaderSource: """
        void main() {
            vec2 uv = v_tex_coord;
            vec4 w = texture2D(u_weight, uv);
            float s = w.g;
            float t = u_t * u_speed;
            float wave = sin(t - s * 2.2);
            vec2 d = vec2(wave * u_wind.x, wave * 0.15) * u_amp * w.r * pow(s, 1.6);
            gl_FragColor = texture2D(u_texture, uv + d * u_texel);
        }
        """)

    // MARK: - 灯光 / 星星：只改亮度不位移，每小块随机相位

    private static let light = MaterialSpec(
        material: .light, displayName: "灯光 / 星星", icon: "sparkles", summary: "明暗闪烁",
        minPx: 0.08, maxPx: 0.4, secondaryName: "速度",
        shaderSource: """
        void main() {
            vec2 uv = v_tex_coord;
            float m = texture2D(u_weight, uv).r;
            vec2 p = uv / u_texel;
            vec2 cell = floor(p / 18.0);
            float h = fract(sin(dot(cell, vec2(91.7, 247.3))) * 43758.5453);
            float pulse = sin(u_t * u_speed * (0.7 + h * 1.6) + h * 30.0);
            vec4 c = texture2D(u_texture, uv);
            c.rgb *= 1.0 + pulse * u_amp * m;
            gl_FragColor = c;
        }
        """)

    // MARK: - 参数映射

    /// 强度 0–1 → 实际幅度（像素位移按纹理宽度折算；灯光为亮度系数）
    static func amplitude(_ effect: MaterialEffect, textureWidth: Double) -> Float {
        let spec = spec(effect.material)
        let value = spec.minPx + effect.strength * (spec.maxPx - spec.minPx)
        if effect.material == .light { return Float(value) }
        return Float(value * textureWidth / referenceWidth)
    }

    /// 速度：secondary 0–1 → 时间倍率 0.4–1.6（水面的 secondary 是波光多少，速度固定）
    static func speed(_ effect: MaterialEffect) -> Float {
        let base = effect.material == .water ? 0.9 : 0.4 + effect.secondary * 1.2
        return Float(base * effect.speedScale)
    }

    static func windVector(degrees: Double) -> vector_float2 {
        let r = degrees * .pi / 180
        // 风向：0° 向右；着色器 uv 原点左下，y 取反
        return vector_float2(Float(cos(r)), Float(-sin(r)))
    }

    static func makeShader(_ effect: MaterialEffect, weight: SKTexture, textureSize: CGSize, windDegrees: Double) -> SKShader {
        SKShader(source: spec(effect.material).shaderSource, uniforms: [
            SKUniform(name: "u_weight", texture: weight),
            SKUniform(name: "u_texel", vectorFloat2: vector_float2(Float(1 / textureSize.width), Float(1 / textureSize.height))),
            SKUniform(name: "u_amp", float: amplitude(effect, textureWidth: textureSize.width)),
            SKUniform(name: "u_speed", float: speed(effect)),
            SKUniform(name: "u_secondary", float: Float(effect.secondary)),
            SKUniform(name: "u_wind", vectorFloat2: windVector(degrees: windDegrees)),
            SKUniform(name: "u_t", float: 0),   // 场景时间，由 LabScene.update 每帧写入（不用内置 u_time：它不随暂停冻结）
        ])
    }

    /// 滑杆实时生效（不重编译 shader）
    static func update(_ shader: SKShader, effect: MaterialEffect, textureWidth: Double, windDegrees: Double) {
        shader.uniformNamed("u_amp")?.floatValue = amplitude(effect, textureWidth: textureWidth)
        shader.uniformNamed("u_speed")?.floatValue = speed(effect)
        shader.uniformNamed("u_secondary")?.floatValue = Float(effect.secondary)
        shader.uniformNamed("u_wind")?.vectorFloat2Value = windVector(degrees: windDegrees)
    }
}
