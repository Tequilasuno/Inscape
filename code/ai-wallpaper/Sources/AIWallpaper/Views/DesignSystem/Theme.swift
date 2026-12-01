import SwiftUI
import AppKit

// 设计系统主题层：主题 = 风格(Style) × 外观(明/暗)
// token 全部为动态颜色（明暗双值），视图只引 token 不写死色值。
// 换风格 = 新增一个 ThemeStyle 实现；外观由系统外观驱动（可手动覆盖，见 AppearanceMode）。

// MARK: - 外观模式

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    /// 应用到全局（覆盖所有窗口，含菜单栏 popover 与渲染窗口 chrome）
    func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    static var stored: AppearanceMode {
        AppearanceMode(rawValue: UserDefaults.standard.string(forKey: "appearanceMode") ?? "system") ?? .system
    }

    func store() { UserDefaults.standard.set(rawValue, forKey: "appearanceMode") }
}

// MARK: - 风格协议与 S1 实现

protocol ThemeStyle {
    var bgBase: Color { get }            // 窗口底
    var bgPanel: Color { get }           // 面板/卡片
    var bgPanelElevated: Color { get }   // 浮层/效果卡
    var bgSelected: Color { get }        // 选中行/轨道底
    var borderSubtle: Color { get }      // 描边
    var borderActive: Color { get }      // 选中描边
    var accentStart: Color { get }       // 主渐变起
    var accentEnd: Color { get }         // 主渐变止
    var accentSolid: Color { get }       // 链接/图标高亮
    var textPrimary: Color { get }
    var textSecondary: Color { get }
    var danger: Color { get }
    var keyframe: Color { get }
    var glow: Color { get }              // 主按钮外发光
}

extension ThemeStyle {
    var accentGradient: LinearGradient {
        LinearGradient(colors: [accentStart, accentEnd], startPoint: .leading, endPoint: .trailing)
    }

    // 承光描边（静态光场语言）：全局约定光源=左上，描边受光侧亮、背光侧暗
    var borderLit: Color { borderSubtle }
    var borderShade: Color { borderSubtle }

    /// 承光描边渐变：135°（左上→右下），所有卡片共享同一光源方向
    var litBorderGradient: LinearGradient {
        LinearGradient(colors: [borderLit, borderShade],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// S2 · 黑丝绒（Resend 风：纯黑画布 + 发丝线描边 + 鸢尾紫点缀）
/// 暗色值来自风格参考文档（2026-07-10）；浅色值为暗稿推导的占位，待浅色稿校准
struct ThemeS2: ThemeStyle {
    let bgBase          = dyn(light: 0xFFFFFF, dark: 0x000000)   // void black：画布必须纯黑
    let bgPanel         = dyn(light: 0xFFFFFF, dark: 0x000000)   // 卡片同底色，靠描边分层（Do's：不给卡片填色）
    let bgPanelElevated = dyn(light: 0xFAFAFB, dark: 0x0B0E14)   // surface lift
    let bgSelected      = dyn(light: 0x9281F7, lightAlpha: 0.10, dark: 0x9281F7, darkAlpha: 0.14)
    let borderSubtle    = dyn(light: 0x0A0A0A, lightAlpha: 0.10, dark: 0x292D30)   // graphite hairline
    let borderActive    = dyn(light: 0x0A0A0A, lightAlpha: 0.45, dark: 0xFFFFFF, darkAlpha: 0.45)  // hover 描边趋白
    let accentStart     = Color(hex: 0x9281F7)                   // iris violet 渐变
    let accentEnd       = Color(hex: 0x9A54DC)
    let accentSolid     = dyn(light: 0x6E5BE6, dark: 0x9281F7)
    let textPrimary     = dyn(light: 0x0A0A0A, dark: 0xFFFFFF)
    let textSecondary   = dyn(light: 0x6E727A, dark: 0xA1A4A5)   // iron / ash gray
    let danger          = dyn(light: 0xE5484D, dark: 0xFF9592)   // alarm red
    let keyframe        = dyn(light: 0x7C6CF0, dark: 0xBAA7FF)   // iris violet glow
    let glow            = dyn(light: 0x9281F7, lightAlpha: 0.18, dark: 0x9281F7, darkAlpha: 0.35)

    // 承光描边（覆盖协议默认）：受光端明显、背光端几乎融入画布
    let borderLit       = dyn(light: 0x0A0A0A, lightAlpha: 0.30, dark: 0xFFFFFF, darkAlpha: 0.26)
    let borderShade     = dyn(light: 0x0A0A0A, lightAlpha: 0.07, dark: 0xFFFFFF, darkAlpha: 0.045)
}

// MARK: - 全局入口
// 2026-07-10 拍板：撤销风格双轨（S1 液态玻璃已删），黑丝绒为唯一设计，只保留明暗外观轴。

enum DS {
    static let theme: ThemeStyle = ThemeS2()
    static let radiusCard: CGFloat = 16
    static let radiusControl: CGFloat = 10
}

// MARK: - 颜色工具

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

/// 明暗动态色：随窗口有效外观自动切换（AppearanceMode 覆盖 NSApp.appearance 后同样生效）
private func dyn(light: UInt32, lightAlpha: Double = 1, dark: UInt32, darkAlpha: Double = 1) -> Color {
    func nsColor(_ hex: UInt32, _ alpha: Double) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: alpha)
    }
    return Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? nsColor(dark, darkAlpha) : nsColor(light, lightAlpha)
    })
}
