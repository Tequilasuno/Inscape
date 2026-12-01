import SwiftUI

// 本地库：网格 + 来源/收藏筛选
struct LocalLibraryView: View {
    @EnvironmentObject private var appState: AppState

    @State private var sourceFilter: WallpaperSource?
    @State private var favoritesOnly = false

    private var filtered: [Wallpaper] {
        appState.localWallpapers.filter { wallpaper in
            (sourceFilter == nil || wallpaper.source == sourceFilter)
                && (!favoritesOnly || wallpaper.isFavorite)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            // 资源框：网格进磨砂玻璃容器，框外露高清背景原图
            Group {
                if filtered.isEmpty {
                    emptyFilterResult
                } else {
                    WallpaperGrid(wallpapers: filtered)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glassPanel()
            .padding(.horizontal, 18)
            .padding(.bottom, 12)
        }
    }

    // 居中筛选 chips（A5 美术稿）+ 导入按钮（本地库 v2 显式导入制）
    private var filterBar: some View {
        HStack(spacing: 8) {
            Button {
                appState.presentImportPanel()
            } label: {
                Label("导入", systemImage: "plus")
            }
            .buttonStyle(AccentOutlineButtonStyle(compact: true))
            .help("从文件夹挑图导入本地库（复制进应用，原文件不动；同内容自动去重）")

            FilterChip(title: "全部", isOn: sourceFilter == nil && !favoritesOnly) {
                sourceFilter = nil
                favoritesOnly = false
            }
            Menu {
                Button("全部来源") { sourceFilter = nil }
                ForEach(WallpaperSource.allCases, id: \.self) { source in
                    Button(source.displayName) { sourceFilter = source }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(sourceFilter?.displayName ?? "来源")
                        .font(.system(size: 12, weight: sourceFilter != nil ? .semibold : .regular))
                    Image(systemName: "chevron.down").font(.system(size: 8))
                }
                .padding(.horizontal, 12).padding(.vertical, 5)
                .foregroundStyle(sourceFilter != nil ? .white : DS.theme.textSecondary)
                .background(sourceFilter != nil ? AnyShapeStyle(DS.theme.accentGradient)
                                                : AnyShapeStyle(DS.theme.bgPanel), in: Capsule())
                .overlay(Capsule().strokeBorder(sourceFilter != nil ? .clear : DS.theme.borderSubtle))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            FilterChip(title: "仅收藏", systemImage: "heart", isOn: favoritesOnly) {
                favoritesOnly.toggle()
            }
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .trailing) {
            HStack(spacing: 8) {
                if let status = appState.annotationStatus {
                    Text(status)
                        .font(.system(size: 10.5))
                        .foregroundStyle(DS.theme.accentSolid)
                }
                if let status = appState.upscaleStatus {
                    Text(status)
                        .font(.system(size: 10.5))
                        .foregroundStyle(DS.theme.accentSolid)
                }
                Text("\(filtered.count) 张")
                    .font(.system(size: 11))
                    .foregroundStyle(DS.theme.textSecondary)
            }
            .padding(.trailing, 16)
        }
        .padding(.vertical, 6)
    }

    private var emptyFilterResult: some View {
        VStack(spacing: 8) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.largeTitle)
                .foregroundStyle(.tertiary)
            Text("没有符合筛选条件的壁纸")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
