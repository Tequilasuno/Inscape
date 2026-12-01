import SwiftUI

// 社区库：WE 式标签筛选侧边栏 + 网格（2026-07-13 大改）。
// 筛选组全部由 10 维标注驱动（受控词表红利：标签集干净有限）；
// 组内多选 OR、组间 AND、带计数——对齐 Wallpaper Engine 创意工坊的浏览范式。
struct CommunityView: View {
    @EnvironmentObject private var appState: AppState

    @State private var selectedScenes: Set<String> = []
    @State private var selectedThemes: Set<String> = []
    @State private var selectedMoods: Set<String> = []
    @State private var selectedColors: Set<String> = []      // 基础色字
    @State private var selectedBrightness: Set<String> = []  // dark/light/mixed

    private var hasFilters: Bool {
        !(selectedScenes.isEmpty && selectedThemes.isEmpty && selectedMoods.isEmpty
            && selectedColors.isEmpty && selectedBrightness.isEmpty)
    }

    private var filtered: [Wallpaper] {
        appState.communityWallpapers.filter { w in
            let m = w.metadata
            return (selectedScenes.isEmpty || !selectedScenes.isDisjoint(with: m.scene))
                && (selectedThemes.isEmpty || !selectedThemes.isDisjoint(with: m.theme))
                && (selectedMoods.isEmpty || !selectedMoods.isDisjoint(with: m.mood))
                && (selectedColors.isEmpty
                    || m.color.dominant.contains { d in selectedColors.contains { d.contains($0) } })
                && (selectedBrightness.isEmpty || selectedBrightness.contains(m.color.brightness))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if appState.communitySearchResults != nil {
                searchResultBar
            }
            // 资源框：筛选侧栏 + 网格同住磨砂玻璃容器，框外露高清背景原图
            Group {
                if let results = appState.communitySearchResults {
                    WallpaperGrid(wallpapers: results, showsDownload: true)
                } else if appState.communityWallpapers.isEmpty {
                    comingSoon
                } else {
                    HStack(spacing: 0) {
                        sidebar
                        Divider().overlay(DS.theme.borderSubtle)
                        VStack(spacing: 0) {
                            gridHeader
                            if filtered.isEmpty {
                                noMatch
                            } else {
                                WallpaperGrid(wallpapers: filtered, showsDownload: true)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glassPanel()
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 12)
        }
    }

    // MARK: - 筛选侧栏（WE 式）

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                filterSection("场景", tags: tally(\.metadata.scene), selection: $selectedScenes)
                filterSection("主题", tags: tally(\.metadata.theme), selection: $selectedThemes)
                filterSection("情绪", tags: tally(\.metadata.mood), selection: $selectedMoods)
                filterSection("色系", tags: colorTally, selection: $selectedColors, swatch: true)
                filterSection("明暗", tags: brightnessTally, selection: $selectedBrightness,
                              display: Self.brightnessNames)
            }
            .padding(12)
        }
        .frame(width: 168)
    }

    private func filterSection(_ title: String, tags: [(String, Int)],
                               selection: Binding<Set<String>>,
                               swatch: Bool = false,
                               display: [String: String] = [:]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(DS.theme.textSecondary)
            ForEach(tags, id: \.0) { tag, count in
                let isOn = selection.wrappedValue.contains(tag)
                Button {
                    if isOn { selection.wrappedValue.remove(tag) }
                    else { selection.wrappedValue.insert(tag) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isOn ? "checkmark.square.fill" : "square")
                            .font(.system(size: 11))
                            .foregroundStyle(isOn ? DS.theme.accentSolid : DS.theme.textSecondary)
                        if swatch {
                            Circle()
                                .fill(Self.colorSwatches[tag] ?? .gray)
                                .frame(width: 8, height: 8)
                                .overlay(Circle().strokeBorder(DS.theme.borderSubtle))
                        }
                        Text(display[tag] ?? tag)
                            .font(.system(size: 11.5, weight: isOn ? .medium : .regular))
                            .foregroundStyle(isOn ? DS.theme.textPrimary : DS.theme.textSecondary)
                        Spacer(minLength: 0)
                        Text("\(count)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(DS.theme.textSecondary.opacity(0.7))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 标签统计（来自库内真实标注，带计数；空标签组自动不出现）

    private func tally(_ path: KeyPath<Wallpaper, [String]>) -> [(String, Int)] {
        var counts: [String: Int] = [:]
        for w in appState.communityWallpapers {
            for v in w[keyPath: path] where v != "待标注" { counts[v, default: 0] += 1 }
        }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
    }

    private var colorTally: [(String, Int)] {
        VocabularyStore.current.colorBases.compactMap { base in
            let n = appState.communityWallpapers.filter {
                $0.metadata.color.dominant.contains { $0.contains(base) }
            }.count
            return n > 0 ? (base, n) : nil
        }
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
    }

    private var brightnessTally: [(String, Int)] {
        var counts: [String: Int] = [:]
        for w in appState.communityWallpapers { counts[w.metadata.color.brightness, default: 0] += 1 }
        return counts.filter { Self.brightnessNames[$0.key] != nil }
            .sorted { $0.value > $1.value }.map { ($0.key, $0.value) }
    }

    private static let brightnessNames = ["dark": "深色", "light": "浅色", "mixed": "混合"]

    private static let colorSwatches: [String: Color] = [
        "黑": .black, "白": .white, "灰": .gray, "蓝": .blue, "青": .cyan, "绿": .green,
        "黄": .yellow, "橙": .orange, "红": .red, "粉": .pink, "紫": .purple, "棕": .brown,
        "金": Color(hex: 0xD4AF37), "银": Color(hex: 0xC0C0C0),
    ]

    // MARK: - 网格头（计数 + 清除）

    private var gridHeader: some View {
        HStack {
            Text("\(filtered.count) 张")
                .font(.system(size: 11))
                .foregroundStyle(DS.theme.textSecondary)
            Spacer()
            if hasFilters {
                Button("清除筛选") {
                    selectedScenes = []; selectedThemes = []; selectedMoods = []
                    selectedColors = []; selectedBrightness = []
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(DS.theme.accentSolid)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    /// 搜索甄选态横幅：banner 检索本地不够匹配时，被带到这里的语境说明 + 退出口
    private var searchResultBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkle.magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(DS.theme.accentSolid)
            Text(appState.communitySearchLabel ?? "搜索结果")
                .font(.system(size: 12))
                .foregroundStyle(DS.theme.textPrimary)
            Button("清除") {
                appState.clearCommunitySearch()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5))
            .foregroundStyle(DS.theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private var comingSoon: some View {
        VStack(spacing: 8) {
            Image(systemName: "person.3")
                .font(.largeTitle)
                .foregroundStyle(.tertiary)
            Text("社区库即将上线")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noMatch: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.largeTitle)
                .foregroundStyle(.tertiary)
            Text("当前筛选组合下暂无壁纸")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
