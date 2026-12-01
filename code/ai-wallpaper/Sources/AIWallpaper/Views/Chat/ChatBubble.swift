import SwiftUI

// 消息气泡：用户右对齐蓝色，assistant 左对齐灰色（可附带推荐壁纸卡片）
struct ChatBubble: View {
    @EnvironmentObject private var appState: AppState
    let message: ChatMessage

    private var isUser: Bool { message.role == .user }

    var body: some View {
        HStack {
            if isUser { Spacer(minLength: 60) }

            VStack(alignment: isUser ? .trailing : .leading, spacing: 8) {
                Text(message.content)
                    .textSelection(.enabled)
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        isUser ? AnyShapeStyle(DS.theme.accentGradient) : AnyShapeStyle(DS.theme.bgPanel),
                        in: UnevenRoundedRectangle(topLeadingRadius: isUser ? 12 : 3,
                                                   bottomLeadingRadius: 12,
                                                   bottomTrailingRadius: 12,
                                                   topTrailingRadius: isUser ? 3 : 12)
                    )
                    .overlay(UnevenRoundedRectangle(topLeadingRadius: isUser ? 12 : 3,
                                                    bottomLeadingRadius: 12,
                                                    bottomTrailingRadius: 12,
                                                    topTrailingRadius: isUser ? 3 : 12)
                        .strokeBorder(isUser ? .clear : DS.theme.borderSubtle))
                    .foregroundStyle(isUser ? .white : DS.theme.textPrimary)

                if let wallpapers = message.wallpapers, !wallpapers.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(wallpapers) { wallpaper in
                            recommendedCard(wallpaper)
                        }
                    }
                }
            }

            if !isUser { Spacer(minLength: 60) }
        }
    }

    /// 推荐卡：缩略图 + 「设为壁纸」按钮（A5 美术稿——回复里可直接操作）
    private func recommendedCard(_ wallpaper: Wallpaper) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            WallpaperThumbnail(path: wallpaper.imagePath, maxPixel: 400)
                .frame(width: 170, height: 106)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DS.theme.borderSubtle))
                .contentShape(Rectangle())
                .onTapGesture { appState.detailWallpaper = wallpaper }
            Button {
                appState.setAsWallpaper(wallpaper)
            } label: {
                Text("设为壁纸").frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButtonStyle(compact: true))
            .frame(width: 170)
        }
        .contextMenu {
            Button("设为壁纸") { appState.setAsWallpaper(wallpaper) }
            Button("查看详情") { appState.detailWallpaper = wallpaper }
            Button(wallpaper.isFavorite ? "取消收藏" : "收藏") { appState.toggleFavorite(wallpaper) }
        }
        .help("点击图片查看详情，右键更多操作")
    }
}
