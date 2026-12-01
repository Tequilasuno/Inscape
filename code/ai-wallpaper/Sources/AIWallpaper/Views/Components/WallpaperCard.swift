import SwiftUI
import ImageIO

// MARK: - 缩略图加载（降采样，避免 4K 原图直接进内存）

enum ThumbnailLoader {
    private static let cache = NSCache<NSString, NSImage>()

    static func load(path: String, maxPixel: CGFloat) async -> NSImage? {
        let key = "\(path)#\(Int(maxPixel))" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let image = await Task.detached(priority: .userInitiated) { () -> NSImage? in
            let url = URL(fileURLWithPath: path)
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }.value
        if let image { cache.setObject(image, forKey: key) }
        return image
    }
}

struct WallpaperThumbnail: View {
    let path: String
    var maxPixel: CGFloat = 640

    @State private var image: NSImage?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Rectangle().fill(.quaternary)
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .task(id: path) {
            image = await ThumbnailLoader.load(path: path, maxPixel: maxPixel)
        }
    }
}

// MARK: - 壁纸卡片

struct WallpaperCard: View {
    @EnvironmentObject private var appState: AppState
    let wallpaper: Wallpaper
    var showsDownload = false      // 社区库卡片带下载按钮

    @State private var isHovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            WallpaperThumbnail(path: wallpaper.imagePath)
                .aspectRatio(16 / 10, contentMode: .fit)

            // 底部渐变遮罩 + 标题（S0 美术稿：信息进图内）
            VStack {
                Spacer()
                HStack(spacing: 6) {
                    Text(wallpaper.title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer()
                    Text(wallpaper.source.displayName)
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .padding(.horizontal, 9)
                .padding(.bottom, 7)
                .padding(.top, 18)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.6)],
                                           startPoint: .top, endPoint: .bottom))
            }

            if showsDownload {
                downloadButton
                    .padding(6)
            } else if wallpaper.isFavorite {
                Image(systemName: "heart.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 2)
                    .padding(8)
            }

            if isHovering {
                hoverActions
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
        .sheenOnHover(isHovering)   // 光泽扫过（clip 前挂载，越界部分被裁掉）
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusCard))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusCard).strokeBorder(DS.theme.litBorderGradient))
        .scaleEffect(isHovering ? 1.02 : 1.0)
        .shadow(color: isHovering ? DS.theme.glow : .black.opacity(0.12), radius: isHovering ? 14 : 6, y: 4)
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .onHover { isHovering = $0 }
        .contentShape(Rectangle())
        .onTapGesture { appState.detailWallpaper = wallpaper }
        .contextMenu { contextMenuItems }
    }

    private var downloadButton: some View {
        Button {
            appState.download(wallpaper)
        } label: {
            Image(systemName: appState.isInLocalLibrary(wallpaper)
                  ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                .font(.title2)
                .foregroundStyle(.white)
                .shadow(radius: 2)
        }
        .buttonStyle(.plain)
        .disabled(appState.isInLocalLibrary(wallpaper))
        .help(appState.isInLocalLibrary(wallpaper) ? "已在本地库" : "下载到本地库")
    }

    private var hoverActions: some View {
        HStack(spacing: 8) {
            Button("设为壁纸") { appState.setAsWallpaper(wallpaper) }
                .buttonStyle(PrimaryButtonStyle(compact: true))
        }
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.45)],
                                   startPoint: .top, endPoint: .bottom))
    }

    @ViewBuilder
    private var contextMenuItems: some View {
        Button("设为壁纸") { appState.setAsWallpaper(wallpaper) }
        Button("查看详情") { appState.detailWallpaper = wallpaper }
        Button("✨ 做成动态") { appState.makeDynamic(wallpaper) }
        if AnnotationService.needsAnnotation(wallpaper) {
            Button("生成 AI 标签") { appState.annotateOne(wallpaper) }
        }
        Button(wallpaper.isFavorite ? "取消收藏" : "收藏") { appState.toggleFavorite(wallpaper) }
        if showsDownload {
            Button("下载到本地库") { appState.download(wallpaper) }
                .disabled(appState.isInLocalLibrary(wallpaper))
        }
        if appState.isInLocalLibrary(wallpaper) {
            Divider()
            Button("删除", role: .destructive) { appState.delete(wallpaper) }
        }
    }
}
