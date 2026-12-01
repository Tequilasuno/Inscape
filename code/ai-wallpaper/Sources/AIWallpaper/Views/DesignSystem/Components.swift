import SwiftUI

// 通用组件库：对应美术稿 S0 组件板。所有样式走 DS.theme token。

// MARK: - 按钮

/// 主按钮：胶囊渐变 + 辉光（美术稿"主要操作"）
struct PrimaryButtonStyle: ButtonStyle {
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 14 : 20)
            .padding(.vertical, compact ? 5 : 8)
            .background(DS.theme.accentGradient, in: Capsule())
            .shadow(color: DS.theme.glow, radius: 9, y: 2)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// 次按钮：面板底 + 细描边
struct SecondaryButtonStyle: ButtonStyle {
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13))
            .foregroundStyle(DS.theme.textPrimary)
            .padding(.horizontal, compact ? 12 : 16)
            .padding(.vertical, compact ? 5 : 7)
            .background(DS.theme.bgPanel, in: RoundedRectangle(cornerRadius: DS.radiusControl))
            .overlay(RoundedRectangle(cornerRadius: DS.radiusControl).strokeBorder(DS.theme.borderSubtle))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// 强调描边按钮（美术稿"AI 拆层"）：accent 描边 + accent 文字
struct AccentOutlineButtonStyle: ButtonStyle {
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13, weight: .medium))
            .foregroundStyle(DS.theme.accentSolid)
            .padding(.horizontal, compact ? 12 : 16)
            .padding(.vertical, compact ? 5 : 7)
            .background(DS.theme.bgSelected.opacity(0.5), in: RoundedRectangle(cornerRadius: DS.radiusControl))
            .overlay(RoundedRectangle(cornerRadius: DS.radiusControl).strokeBorder(DS.theme.borderActive))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

// MARK: - Chips / 徽标

/// 筛选 chip：胶囊，选中态渐变填充
struct FilterChip: View {
    let title: String
    var systemImage: String? = nil
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: 10)) }
                Text(title).font(.system(size: 12, weight: isOn ? .semibold : .regular))
            }
            .padding(.horizontal, 12).padding(.vertical, 5)
            .foregroundStyle(isOn ? .white : DS.theme.textSecondary)
            .background(isOn ? AnyShapeStyle(DS.theme.accentGradient) : AnyShapeStyle(DS.theme.bgPanel), in: Capsule())
            .overlay(Capsule().strokeBorder(isOn ? .clear : DS.theme.borderSubtle))
        }
        .buttonStyle(.plain)
    }
}

/// 能力小徽标（图层行的「视差」「骨骼」）
struct CapabilityBadge: View {
    let title: String
    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "diamond.fill").font(.system(size: 6))
            Text(title).font(.system(size: 9, weight: .medium))
        }
        .padding(.horizontal, 5).padding(.vertical, 2)
        .foregroundStyle(DS.theme.accentSolid)
        .background(DS.theme.bgSelected, in: RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(DS.theme.borderActive.opacity(0.5)))
    }
}

// MARK: - 面板与区块

extension View {
    /// 面板卡片：面板底 + 大圆角 + 承光描边（S2 左上受光渐变；S1 退化为纯色）
    func panelCard(elevated: Bool = false, radius: CGFloat = DS.radiusCard) -> some View {
        self.background(elevated ? DS.theme.bgPanelElevated : DS.theme.bgPanel,
                        in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(DS.theme.litBorderGradient))
    }
}

/// 区块小标题（右栏「效果栈」「木偶骨骼」等）
struct SectionLabel: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(DS.theme.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 看图选图（缩略图网格弹出选择器）

/// 壁纸选择按钮：点开 popover 缩略图网格，看图选图——导入图标题多为哈希文件名，
/// 文字菜单不可用（实验室「添加/AI 拆层」首用；将来选参考图等场景可复用）
struct WallpaperPickerButton<L: View>: View {
    let wallpapers: [Wallpaper]
    let action: (Wallpaper) -> Void
    @ViewBuilder let label: () -> L

    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 8)], spacing: 8) {
                    ForEach(wallpapers) { wallpaper in
                        PickerThumbCell(wallpaper: wallpaper) {
                            action(wallpaper)
                            isPresented = false
                        }
                    }
                }
                .padding(10)
            }
            .frame(width: 384, height: wallpapers.count > 6 ? 296 : 168)
        }
    }
}

private struct PickerThumbCell: View {
    let wallpaper: Wallpaper
    let choose: () -> Void
    @State private var isHovering = false

    var body: some View {
        WallpaperThumbnail(path: wallpaper.imagePath, maxPixel: 240)
            .aspectRatio(16 / 10, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isHovering ? DS.theme.borderActive : DS.theme.borderSubtle,
                              lineWidth: isHovering ? 2 : 1))
            .scaleEffect(isHovering ? 1.03 : 1)
            .animation(.easeOut(duration: 0.12), value: isHovering)
            .onHover { isHovering = $0 }
            .contentShape(Rectangle())
            .onTapGesture(perform: choose)
    }
}

// MARK: - 参数滑杆（滑杆 + 带单位数值框，B1 采纳）

struct ValueSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var unit: String = ""            // "°" "Hz" "x" 等，来自效果 schema
    var fractionDigits: Int = 2

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(DS.theme.textSecondary)
                .frame(width: 30, alignment: .leading)
            Slider(value: $value, in: range)
                .controlSize(.small)
                .tint(DS.theme.accentStart)
            Text(formatted)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(DS.theme.textPrimary)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .frame(minWidth: 46)
                .background(DS.theme.bgPanel, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DS.theme.borderSubtle))
        }
    }

    private var formatted: String {
        String(format: "%.\(fractionDigits)f%@", value, unit)
    }
}
