import SwiftUI

// 引导页（A1 美术稿）：看图选 vibe（4 选 1）→ 选中辉光描边 → 渐变确认按钮
struct OnboardingView: View {
    @EnvironmentObject private var appState: AppState
    @State private var selectedID: String?
    @State private var hoveringID: String?

    var body: some View {
        VStack(spacing: 30) {
            VStack(spacing: 8) {
                // 衬线 hero 时刻（静态光场语言：全应用仅此一两处，印刷感）+ 纵向明度渐变
                Text("你喜欢什么感觉的桌面？")
                    .font(.system(size: 30, weight: .regular, design: .serif))
                    .foregroundStyle(LinearGradient(
                        colors: [DS.theme.textPrimary, DS.theme.textPrimary.opacity(0.55)],
                        startPoint: .top, endPoint: .bottom))
                Text("✦ 选择一种氛围，我们将为你推荐更适合的桌面风格 ✦")
                    .font(.system(size: 12.5))
                    .foregroundStyle(DS.theme.textSecondary)
            }

            HStack(spacing: 18) {
                ForEach(MockDataService.vibeOptions) { option in
                    vibeCard(option)
                }
            }
            .frame(maxWidth: 860)

            Button {
                if let selectedID { appState.completeOnboarding(vibe: selectedID) }
            } label: {
                Text("就这个感觉  →")
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 26)
                    .padding(.vertical, 3)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(selectedID == nil)
            .opacity(selectedID == nil ? 0.5 : 1)
        }
        .padding(44)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LightFieldBackground(ambientSource: nil))   // 引导页同享全局光场背景
    }

    private func vibeCard(_ option: MockDataService.VibeOption) -> some View {
        let isSelected = selectedID == option.id
        let isHovering = hoveringID == option.id
        return VStack(spacing: 0) {
            ZStack(alignment: .topTrailing) {
                if let path = option.imagePath {
                    WallpaperThumbnail(path: path, maxPixel: 640)
                        .aspectRatio(1, contentMode: .fit)
                } else {
                    Rectangle().fill(DS.theme.bgSelected)
                        .aspectRatio(1, contentMode: .fit)
                }
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.white, DS.theme.accentStart)
                        .padding(8)
                }
            }

            Text(option.name)
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(DS.theme.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(DS.theme.bgPanel)
        }
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusCard))
        .overlay {
            RoundedRectangle(cornerRadius: DS.radiusCard)
                .strokeBorder(isSelected ? DS.theme.borderActive : (isHovering ? DS.theme.borderSubtle : .clear),
                              lineWidth: isSelected ? 2.5 : 1)
        }
        .shadow(color: isSelected ? DS.theme.glow : .black.opacity(isHovering ? 0.18 : 0.08),
                radius: isSelected ? 16 : 8, y: 4)
        .scaleEffect(isHovering || isSelected ? 1.02 : 1.0)
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .animation(.easeOut(duration: 0.15), value: isSelected)
        .onHover { hoveringID = $0 ? option.id : nil }
        .contentShape(Rectangle())
        .onTapGesture { selectedID = option.id }
    }
}
