// 壁纸管理：持有渲染器，封装"设为壁纸 / 暂停恢复"等桌面侧操作
import AppKit
import Foundation

@MainActor
final class WallpaperManager {
    private let renderer = WallpaperRenderer()

    func setAsDesktopWallpaper(_ wallpaper: Wallpaper) {
        renderer.setWallpaper(imagePath: wallpaper.imagePath)
    }

    /// 把动效场景设为桌面壁纸（全屏尺寸重新构建场景）
    func setDynamicDesktopWallpaper(project: LabProject) {
        let screenSize = (NSScreen.main ?? NSScreen.screens[0]).frame.size
        let scene = LabScene.build(project: project, size: screenSize)
        renderer.setDynamicScene(scene)
    }

    /// 工作室工程设为桌面（场景尺寸 = 屏幕点尺寸，铺满裁切）
    @MainActor
    func setStudioWallpaper(_ project: StudioProject) {
        let screenSize = (NSScreen.main ?? NSScreen.screens[0]).frame.size
        renderer.setDynamicScene(StudioScene.build(project, viewSize: screenSize))
    }

    func stopDynamicWallpaper() {
        renderer.clearDynamicScene()
    }

    var isDynamicActive: Bool { renderer.isDynamicActive }

    func setUserPaused(_ paused: Bool) {
        renderer.setUserPaused(paused)
    }

    func setAllowOnBattery(_ allow: Bool) {
        renderer.setAllowOnBattery(allow)
    }

    var isPaused: Bool { renderer.isPaused }
}
