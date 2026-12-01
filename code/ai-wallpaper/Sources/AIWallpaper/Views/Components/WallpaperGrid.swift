import SwiftUI

// 3-4 列自适应壁纸网格
struct WallpaperGrid: View {
    let wallpapers: [Wallpaper]
    var showsDownload = false

    private let columns = [GridItem(.adaptive(minimum: 190, maximum: 280), spacing: 16)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 20) {
                ForEach(wallpapers) { wallpaper in
                    WallpaperCard(wallpaper: wallpaper, showsDownload: showsDownload)
                }
            }
            .padding(16)
        }
    }
}
