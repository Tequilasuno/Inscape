// 桌面渲染：桌面层窗口显示图片 + 切换淡入 + 轻动效（呼吸缩放） + 自动暂停
// 从 spike 迁移适配：渐变占位改为真实图片渲染，暂停机制原样保留
import AppKit
import QuartzCore
import SpriteKit

final class WallpaperRenderer {
    private let window: NSWindow
    private let imageLayer = CALayer()
    private var skView: SKView?          // 动效壁纸模式（SpriteKit 场景）

    private var pausedByOcclusion = false
    private var motionOn = true
    private var motionStarted = false

    private(set) var userPaused = false       // 用户手动暂停
    var isPaused: Bool { !motionOn }

    /// 电池动效开关已写入 defaults（PowerPolicy 直接读），这里只需重新核查
    func setAllowOnBattery(_ on: Bool) {
        applyPause(reason: on ? "电池动效:开" : "电池动效:关")
    }

    func setUserPaused(_ on: Bool) {
        userPaused = on
        applyPause(reason: on ? "手动暂停" : "手动恢复")
    }

    init() {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        configure(on: screen)
    }

    private func configure(on screen: NSScreen) {
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.isOpaque = true
        window.hasShadow = false
        window.ignoresMouseEvents = true

        let view = NSView(frame: screen.frame)
        // layer-hosting：必须先设 layer 再开 wantsLayer，图片层直接作为 root layer（与 spike 同构）
        imageLayer.frame = view.bounds
        imageLayer.backgroundColor = NSColor.black.cgColor
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.masksToBounds = true
        view.layer = imageLayer
        view.wantsLayer = true
        window.contentView = view
        window.setFrame(screen.frame, display: true)

        NotificationCenter.default.addObserver(
            self, selector: #selector(occlusionChanged),
            name: NSWindow.didChangeOcclusionStateNotification, object: window)

        // 低电量模式实时监听（通知在任意线程到达，回主线程再核查）
        NotificationCenter.default.addObserver(
            self, selector: #selector(powerStateChanged),
            name: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil)

        // 遮挡轮询（2s，一次 CGWindowList 扫描毫秒级，成本可忽略）；顺带核查电池状态，
        // 补上"运行中拔电源"只在 show() 时才被发现的空窗
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.refreshCover()
            self?.applyPause(reason: "电源轮询")
        }
    }

    @objc private func powerStateChanged() {
        DispatchQueue.main.async { [weak self] in
            self?.applyPause(reason: systemLowPowerMode() ? "低电量模式:开" : "低电量模式:关")
        }
    }

    // MARK: - 动效壁纸模式

    /// 在桌面层播放 SpriteKit 动效场景（与静态图互斥）
    func setDynamicScene(_ scene: SKScene) {
        if skView == nil {
            guard let contentView = window.contentView else { return }
            let view = SKView(frame: contentView.bounds)
            view.autoresizingMask = [.width, .height]
            view.preferredFramesPerSecond = 30   // 壁纸场景 30fps 足够，省电
            view.ignoresSiblingOrder = true
            contentView.addSubview(view)
            skView = view
        }
        scene.scaleMode = .aspectFill
        skView?.presentScene(scene)
        skView?.isHidden = false
        if !window.isVisible { show() }
        // bad case #7：遮挡/电池策略若在首帧渲染前就暂停，桌面只有黑屏——
        // 必须先跑起来渲出首帧，再按策略核查（暂停的正确形态=定格画面而非无画面）
        // 固定等 0.5s 不够：大贴图 + 首次编译着色器（WE 复刻场景 5279×3500 + 体积光）0.5s 内画不出第一帧，
        // 暂停后桌面只剩清屏色（2026-11-20 实机抓到）→ 等真的渲染过几帧再按策略暂停（最多等 8s）
        skView?.isPaused = false
        frameCounter.count = 0
        skView?.delegate = frameCounter
        waitFirstFrames(deadline: Date().addingTimeInterval(8))
    }

    private let frameCounter = FrameCounter()

    private func waitFirstFrames(deadline: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.isDynamicActive else { return }
            if self.frameCounter.count >= 3 || Date() > deadline {
                self.skView?.isPaused = !self.motionOn
            } else {
                self.waitFirstFrames(deadline: deadline)
            }
        }
    }

    /// 退出动效模式（回到静态图层）
    func clearDynamicScene() {
        skView?.presentScene(nil)
        skView?.isHidden = true
    }

    var isDynamicActive: Bool { skView?.isHidden == false && skView?.scene != nil }

    /// 把图片渲染到桌面层，1.2s 淡入切换
    func setWallpaper(imagePath: String) {
        clearDynamicScene()
        guard let image = NSImage(contentsOfFile: imagePath) else {
            print("⚠️ 无法加载壁纸图片: \(imagePath)")
            return
        }
        var rect = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return }

        if !window.isVisible { show() }

        if motionOn {
            let transition = CATransition()
            transition.duration = 1.2             // 切换淡入
            transition.type = .fade
            imageLayer.add(transition, forKey: "switch")
            imageLayer.contents = cgImage
        } else {
            // 暂停态下 layer 时间轴被冻结（speed=0），过渡动画不会播放，直接切图
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            imageLayer.contents = cgImage
            CATransaction.commit()
        }
        startMotionIfNeeded()
    }

    func show() {
        window.orderFrontRegardless()
        refreshBattery()
    }

    func hide() {
        window.orderOut(nil)
    }

    // 轻动效：极缓慢的呼吸缩放（占位，将来替换为真实动态壁纸渲染）
    private func startMotionIfNeeded() {
        guard !motionStarted else { return }
        motionStarted = true
        let a = CABasicAnimation(keyPath: "transform.scale")
        a.fromValue = 1.0
        a.toValue = 1.04
        a.duration = 12
        a.autoreverses = true
        a.repeatCount = .infinity
        imageLayer.add(a, forKey: "motion")
    }

    @objc private func occlusionChanged() {
        pausedByOcclusion = !window.occlusionState.contains(.visible)
        applyPause(reason: pausedByOcclusion ? "被遮挡" : "重新可见")
    }

    // MARK: - 遮挡即暂停（2026-07-08 拍板：前方有应用窗口就停，不等完全遮挡）

    private var pausedByCover = false

    func refreshCover() {
        // 逃生开关：defaults pauseOnAnyCover -bool false 回退到"仅完全遮挡才停"
        let enabled = UserDefaults.standard.object(forKey: "pauseOnAnyCover") == nil
            || UserDefaults.standard.bool(forKey: "pauseOnAnyCover")
        let covered = enabled && Self.anyAppWindowOnScreen()
        if covered != pausedByCover {
            pausedByCover = covered
            applyPause(reason: covered ? "前方有窗口" : "桌面可见")
        }
    }

    /// 是否存在他人的普通层级窗口在屏（忽略极小窗口如气泡/浮条）
    private static func anyAppWindowOnScreen() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return false }
        let myPID = Int(ProcessInfo.processInfo.processIdentifier)
        let screen = NSScreen.main?.frame ?? .zero
        let minArea = Double(screen.width * screen.height) * 0.02
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? Int) != myPID,
                  ((w[kCGWindowAlpha as String] as? Double) ?? 1) > 0.1,
                  let bounds = w[kCGWindowBounds as String] as? [String: Any] else { continue }
            let area = ((bounds["Width"] as? Double) ?? 0) * ((bounds["Height"] as? Double) ?? 0)
            if area >= minArea { return true }
        }
        return false
    }

    func refreshBattery() {
        applyPause(reason: systemOnBattery() ? "电池" : "接电")
    }

    private func applyPause(reason: String) {
        // 暂停条件：手动 ‖ 完全遮挡 ‖ 前方有窗口 ‖ 电源策略不允许（低电量模式/电池且未开开关）
        let run = !userPaused && !pausedByOcclusion && !pausedByCover
            && PowerPolicy.allowsSustainedRender
        guard run != motionOn else { return }
        motionOn = run
        if run { resume() } else { pause() }
        print("渲染层动效[\(reason)] → \(run ? "运行" : "暂停省电")")
    }

    private func pause() {
        let p = imageLayer.convertTime(CACurrentMediaTime(), from: nil)
        imageLayer.speed = 0
        imageLayer.timeOffset = p
        skView?.isPaused = true
    }

    private func resume() {
        let p = imageLayer.timeOffset
        imageLayer.speed = 1; imageLayer.timeOffset = 0; imageLayer.beginTime = 0
        let since = imageLayer.convertTime(CACurrentMediaTime(), from: nil) - p
        imageLayer.beginTime = since
        skView?.isPaused = false
    }
}


/// 数一数 SKView 实际渲染了几帧（首帧就绪后才允许按策略暂停）
final class FrameCounter: NSObject, SKViewDelegate {
    var count = 0
    func view(_ view: SKView, shouldRenderAtTime time: TimeInterval) -> Bool {
        count += 1
        return true
    }
}
