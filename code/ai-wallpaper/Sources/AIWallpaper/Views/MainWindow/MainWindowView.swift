import SwiftUI

// 主窗口容器：胶囊 tab 栏 + 底部常驻输入条 + 可展开的 AI 对话抽屉（展开时背景压暗）
struct MainWindowView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(spacing: 0) {
            TabBar()

            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    tabContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if appState.isChatExpanded {
                        Color.black.opacity(0.25)
                            .onTapGesture { appState.isChatExpanded = false }
                            .transition(.opacity)

                        ChatPanelView()
                            .frame(height: geo.size.height * 0.52)
                            .background(DS.theme.bgPanelElevated,
                                        in: UnevenRoundedRectangle(topLeadingRadius: DS.radiusCard,
                                                                   topTrailingRadius: DS.radiusCard))
                            .overlay(UnevenRoundedRectangle(topLeadingRadius: DS.radiusCard,
                                                            topTrailingRadius: DS.radiusCard)
                                .strokeBorder(DS.theme.borderSubtle))
                            .shadow(color: .black.opacity(0.25), radius: 22, y: -4)
                            .transition(.move(edge: .bottom))
                    }
                }
            }
            .animation(.easeInOut(duration: 0.25), value: appState.isChatExpanded)

            // AI 对话输入条只在消费型 tab 出现；自创建有自己的生成输入，实验室要满屏空间
            if appState.selectedTab != .create {
                ChatInputBar()
            }
        }
        .background(LightFieldBackground(ambientSource: appState.currentWallpaper?.imagePath))
        .sheet(item: $appState.detailWallpaper) { wallpaper in
            WallpaperDetail(wallpaper: wallpaper)
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        // 一次性入场：切 tab 时内容 fade+slide 0.35s，之后完全静止
        Group {
            switch appState.selectedTab {
            case .local: LocalLibraryView()
            case .community: CommunityView()
            case .create: CreateView()
            }
        }
        .transition(.opacity.combined(with: .offset(y: 10)))
        .animation(.easeOut(duration: 0.35), value: appState.selectedTab)
    }
}
