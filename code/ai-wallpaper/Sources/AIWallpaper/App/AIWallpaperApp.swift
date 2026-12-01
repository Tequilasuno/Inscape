import SwiftUI

@main
struct AIWallpaperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState.shared

    var body: some Scene {
        Window("AI 壁纸", id: "main") {
            RootView()
                .environmentObject(appState)
                .frame(minWidth: 720, minHeight: 480)
        }
        .defaultSize(width: 960, height: 640)
        .windowToolbarStyle(.unified)
    }
}

/// 菜单栏应用：无 Dock 图标（SwiftPM 可执行没有 Info.plist，
/// 用 activationPolicy(.accessory) 等价实现 LSUIElement = true）
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        setvbuf(stdout, nil, _IONBF, 0)   // 日志重定向到文件时不缓冲
        // 调试开关：AIWALLPAPER_LABFLOW_SELFTEST=<图片> 时只跑实验室引导流程自测，跑完退出（不建菜单栏、不碰桌面）
        // 调试开关：AIWALLPAPER_WE_REPLICA=<WE 壁纸目录> 时只跑 WE 复刻对比（Scripts/we-replica.sh），跑完退出
        // 调试开关：AIWALLPAPER_STUDIO_SELFTEST=<图片> 只跑工作室全流程自测（每页截图 + 成品 GIF），跑完退出
        if StudioSelfTest.isRequested {
            NSApp.setActivationPolicy(.accessory)
            Task { await StudioSelfTest.run() }
            return
        }
        // 调试开关：AIWALLPAPER_FIT_TEST=<图片> 只跑「变清晰 + 适配屏幕」（AIWALLPAPER_FIT_OUT 输出目录，AIWALLPAPER_FIT_AI=0 不调扩图接口）
        if let fitPath = ProcessInfo.processInfo.environment["AIWALLPAPER_FIT_TEST"] {
            NSApp.setActivationPolicy(.accessory)
            let env = ProcessInfo.processInfo.environment
            Task { @MainActor in
                let out = URL(fileURLWithPath: env["AIWALLPAPER_FIT_OUT"] ?? NSTemporaryDirectory())
                let screen = CGSize(width: Double(env["AIWALLPAPER_FIT_W"] ?? "2940") ?? 2940, height: Double(env["AIWALLPAPER_FIT_H"] ?? "1912") ?? 1912)
                let t0 = Date()
                do {
                    let r = try await WallpaperFitService.fit(imagePath: fitPath, screen: screen, outDir: out, useAI: env["AIWALLPAPER_FIT_AI"] != "0", model: env["AIWALLPAPER_FIT_MODEL"])
                    print(String(format: "适配完成 %.1fs：%@ · 接口成本 %@", Date().timeIntervalSince(t0), r.note, r.costUSD.map { String(format: "$%.4f", $0) } ?? "无"))
                } catch { print("FAIL \((error as? LocalizedError)?.errorDescription ?? "\(error)")") }
                exit(0)
            }
            return
        }
        // 调试开关：AIWALLPAPER_INPAINT_TEST=<整图> 补底模型对比（见 Debug/InpaintBakeoff.swift）
        if InpaintBakeoff.imagePath != nil {
            NSApp.setActivationPolicy(.accessory)
            Task { @MainActor in await InpaintBakeoff.run() }
            return
        }
        // 调试开关：AIWALLPAPER_WE_FINGERPRINT=<录屏> 只量质量指纹（《高质量动效壁纸标准》的尺子），跑完退出
        if WEReplicaTest.fingerprintRequested != nil {
            NSApp.setActivationPolicy(.accessory)
            Task { await WEReplicaTest.runFingerprint() }
            return
        }
        if WEReplicaTest.isRequested {
            NSApp.setActivationPolicy(.accessory)
            Task { await WEReplicaTest.run() }
            return
        }
        if LabFlowSelfTest.isRequested {
            NSApp.setActivationPolicy(.accessory)
            Task { await LabFlowSelfTest.run() }
            return
        }
        // 调试开关：AIWALLPAPER_DOCK=1 时保留 Dock 图标并抬高窗口层级（便于自动化测试驱动）
        let debugMode = ProcessInfo.processInfo.environment["AIWALLPAPER_DOCK"] == "1"
            || UserDefaults.standard.bool(forKey: "debugDock")
        NSApp.setActivationPolicy(debugMode ? .regular : .accessory)
        if debugMode {
            NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
                if let window = note.object as? NSWindow, window.level.rawValue >= 0, window.level.rawValue < 21 {
                    window.level = NSWindow.Level(rawValue: 21)
                }
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        // 菜单栏图标在 applicationDidFinishLaunching 时机创建（onAppear 时机在 accessory 模式下不上屏）
        AppState.shared.installMenuBarIfNeeded()
        // Window scene 在 accessory 模式下不会自动展示，手动带出主窗口（窗口创建时机不定，带重试）
        showMainWindow(attempt: 0)
        // 桌面动效壁纸恢复（延迟到场景就位之后）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            AppState.shared.restoreDynamicWallpaperIfNeeded()
        }
    }

    private func showMainWindow(attempt: Int) {
        if let main = NSApp.windows.first(where: { $0.identifier?.rawValue.contains("main") == true }) {
            main.makeKeyAndOrderFront(nil)
            // 调试模式直接抬层级（不等 didBecomeKey）：macOS 26 合作式激活下
            // 后台启动的应用可能始终拿不到 key，窗口停在 layer 0 会被程序坞的
            // 全屏命中层（layer 20）挡住自动化点击
            let debugMode = ProcessInfo.processInfo.environment["AIWALLPAPER_DOCK"] == "1"
                || UserDefaults.standard.bool(forKey: "debugDock")
            if debugMode, main.level.rawValue < 21 {
                main.level = NSWindow.Level(rawValue: 21)
            }
        } else if attempt < 8 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.showMainWindow(attempt: attempt + 1)
            }
        }
    }

    /// 点 Dock 图标 / open 重新激活时，把主窗口带回来
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppState.shared.openMainWindow()
        return true
    }
}

/// 首次启动显示引导页，完成后进入主窗口内容
struct RootView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        Group {
            if appState.hasCompletedOnboarding {
                MainWindowView()
            } else {
                OnboardingView()
            }
        }
        .animation(.easeInOut(duration: 0.25), value: appState.hasCompletedOnboarding)
        .onAppear { appState.installMenuBarIfNeeded() }
    }
}
