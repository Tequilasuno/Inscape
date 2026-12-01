import SwiftUI

// 壁纸详情：大图 + 10 维元数据标签
struct WallpaperDetail: View {
    @EnvironmentObject private var appState: AppState
    let wallpaper: Wallpaper

    var body: some View {
        VStack(spacing: 0) {
            WallpaperThumbnail(path: wallpaper.imagePath, maxPixel: 1600)
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding([.top, .horizontal], 20)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    Divider()
                    metadataSection
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()
            actionBar
        }
        .frame(width: 620, height: 640)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(wallpaper.title).font(.title2.bold())
            HStack(spacing: 8) {
                Text(wallpaper.source.displayName)
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
                Text(wallpaper.createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var metadataSection: some View {
        let m = wallpaper.metadata
        return VStack(alignment: .leading, spacing: 14) {
            tagGroup("元素", m.elements)
            tagGroup("情绪氛围", m.mood)
            tagGroup("色调", m.color.dominant + ["明度:\(m.color.brightness)", "冷暖:\(m.color.warmth)", "对比:\(m.color.contrast)"])
            tagGroup("场景类型", m.scene)
            tagGroup("主题风格", m.theme)
            tagGroup("光影", m.lighting.sources + ["方向:\(m.lighting.direction)", "强度:\(m.lighting.intensity)"])
            tagGroup("空间感", ["开阔度:\(m.depth.openness)", "层次:\(m.depth.layers)"])
            tagGroup("构图", ["焦点:\(m.composition.focalPoint)", "重心:\(m.composition.weight)"] + m.composition.clearZones.map { "留白:\($0)" })
            tagGroup("时间感", ["时段:\(m.temporal.timeOfDay)", "季节:\(m.temporal.season)"])
            tagGroup("能量级别", [m.energy.displayName])
        }
    }

    private func tagGroup(_ name: String, _ tags: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(name)
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            FlowTags(tags: tags)
        }
    }

    private var actionBar: some View {
        HStack {
            Button {
                appState.toggleFavorite(wallpaper)
            } label: {
                Label(wallpaper.isFavorite ? "取消收藏" : "收藏",
                      systemImage: wallpaper.isFavorite ? "heart.fill" : "heart")
            }

            if appState.isInLocalLibrary(wallpaper) {
                Button(role: .destructive) {
                    appState.delete(wallpaper)
                } label: {
                    Label("删除", systemImage: "trash")
                }
            }

            Spacer()

            Button("关闭") { appState.detailWallpaper = nil }
                .keyboardShortcut(.cancelAction)

            Button {
                appState.setAsWallpaper(wallpaper)
            } label: {
                Label("设为壁纸", systemImage: "photo.on.rectangle")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(16)
    }
}

// 简单流式标签布局
struct FlowTags: View {
    let tags: [String]

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(tags, id: \.self) { tag in
                Text(tag)
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.quaternary, in: Capsule())
            }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = layoutRows(maxWidth: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in layoutRows(maxWidth: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func layoutRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for (index, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > maxWidth, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.indices.append(index)
            current.width = current.indices.count == 1 ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
