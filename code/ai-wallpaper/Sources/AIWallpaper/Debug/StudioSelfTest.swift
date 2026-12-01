import AppKit
import AVFoundation
import ImageIO
import SpriteKit
import SwiftUI
import UniformTypeIdentifiers

// 工作室全流程自测：上传 → 画面准备 → 拆分图层 → 动效与图层 → 应用页；每页截图 + 动效 GIF
// 用法：AIWALLPAPER_STUDIO_SELFTEST=<图片> AIWALLPAPER_STUDIO_OUT=<目录>
//   AIWALLPAPER_STUDIO_AI=1 时适配走 AI 扩图（约 ¥0.13）、识别走真实视觉模型；否则裁切 + 模拟识别（不花钱）
//   不会真的设桌面（应用页只截图）
//   AIWALLPAPER_STUDIO_RENDER=1 只把当前工程导出 MP4；AIWALLPAPER_STUDIO_VIDEO=1 流程末尾也导出
//   换图跑：AIWALLPAPER_STUDIO_TITLE / _TEMPLATE（none = 不选风格）/ _DESCRIBE（拆层那句话）/ _MANUAL=0（跳过雨夜图专用的手动圈招牌）

enum StudioSelfTest {
    static var isRequested: Bool { ProcessInfo.processInfo.environment["AIWALLPAPER_STUDIO_SELFTEST"] != nil }
    private static var results: [(String, Bool, String)] = []
    private static var out = URL(fileURLWithPath: NSTemporaryDirectory())

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        results.append((name, ok, detail))
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  —  \(detail)")")
    }

    @MainActor static func run() async {
        let env = ProcessInfo.processInfo.environment
        let image = env["AIWALLPAPER_STUDIO_SELFTEST"]!
        out = URL(fileURLWithPath: env["AIWALLPAPER_STUDIO_OUT"] ?? NSTemporaryDirectory())
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        // AIWALLPAPER_STUDIO_RENDER=1：不走流程，只把当前工程渲染成 MP4（改完动效参数后重出视频，不花钱）
        // AIWALLPAPER_STUDIO_SHOWCASE=1：打开当前工程，按真实窗口逐页截图（检查「重新打开时每页都还原」，不花钱）
        if env["AIWALLPAPER_STUDIO_SHOWCASE"] == "1", let p = StudioStore.loadCurrent() {
            // 0. 实验室开始页（看「最近做的」那一排）
            AppState.shared.isStudioPresented = false
            AppState.shared.lab.onStartPage = true
            let host = NSHostingView(rootView: LabView(lab: AppState.shared.lab).environmentObject(AppState.shared)
                .environment(\.labStaticLayout, true).frame(width: 1440, height: 860))
            host.frame = NSRect(x: 0, y: 0, width: 1440, height: 860)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            window.level = .floating
            window.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(2.5))
            let cap = Process()
            cap.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            cap.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", out.appendingPathComponent("0-实验室开始页.png").path]
            try? cap.run(); cap.waitUntilExit()
            window.orderOut(nil)
            let studio = AppState.shared.studio
            studio.open(p)
            for (i, s) in StudioController.Step.allCases.enumerated() {
                studio.step = s
                if s == .effects { studio.rebuildScene() }
                snapDelayed("\(i + 1)-\(s.title)", after: 2.5)
                try? await Task.sleep(for: .seconds(3.5))
            }
            print("PASS  逐页截图完成：\(p.name)")
            exit(0)
        }
        // AIWALLPAPER_STUDIO_BLINK=1（配合 RENDER=1）：先给当前工程第一个拆出层加眨眼（约 ¥0.14），再导出
        if env["AIWALLPAPER_STUDIO_RENDER"] == "1", env["AIWALLPAPER_STUDIO_BLINK"] == "1" {
            let studio = AppState.shared.studio
            studio.resumeIfPossible()
            if let l = studio.project?.layers.first(where: { $0.kind == .cutout && $0.maskPNG != nil }) {
                studio.makeBlink(for: l.id)
                try? await Task.sleep(for: .milliseconds(300))
                for _ in 0..<1200 where studio.blinkingLayer != nil { try? await Task.sleep(for: .milliseconds(100)) }
                let done = studio.project?.layers.first(where: { $0.id == l.id })
                print(done?.blinkPath != nil ? "PASS  眨眼层：\(done!.blinkPath!)" : "FAIL  眨眼没做成：\(studio.toast ?? "")")
            }
        }
        if env["AIWALLPAPER_STUDIO_RENDER"] == "1", let p = StudioStore.loadCurrent() {
            let ok = await renderMP4(p, name: "6-成品动效.mp4", seconds: Double(env["AIWALLPAPER_STUDIO_SECONDS"] ?? "8") ?? 8)
            print(ok ? "PASS  视频已导出" : "FAIL  视频导出失败")
            exit(ok ? 0 : 1)
        }
        let useAI = env["AIWALLPAPER_STUDIO_AI"] == "1"
        let app = AppState.shared
        let studio = app.studio
        let template = env["AIWALLPAPER_STUDIO_TEMPLATE"] ?? "sakura"
        let manual = env["AIWALLPAPER_STUDIO_MANUAL"] != "0"
        if !useAI { OverlayCleanService.scanOverride = { #"{"items":[]}"# } }
        app.startStudio(imagePath: image, title: env["AIWALLPAPER_STUDIO_TITLE"] ?? "雨夜霓虹", templateID: template == "none" ? nil : template)
        if var p = studio.project { p.isTest = true; studio.markTest(p) }
        check("上传 → 进入画面准备，自动诊断", studio.step == .prepare && studio.diagnosis != nil,
              studio.diagnosis.map { "\($0.resolutionText)；\($0.aspectText)" } ?? "无诊断")
        for _ in 0..<600 where studio.scanningOverlays { try? await Task.sleep(for: .milliseconds(100)) }
        check("检查乱入的文字 / 水印", !studio.scanningOverlays,
              studio.overlays.isEmpty ? "没有" : studio.overlays.map { o in String(format: "%@[%.2f,%.2f,%.2f,%.2f]", o.name, o.box.minX, o.box.minY, o.box.width, o.box.height) }.joined(separator: " "))
        snap("1-画面准备-诊断")

        // ① 适配
        studio.fitMode = useAI ? .aiExtend : .crop
        let t0 = Date()
        studio.prepare()
        for _ in 0..<1200 where studio.preparing { try? await Task.sleep(for: .milliseconds(100)) }
        let prepared = studio.project?.preparedPath.flatMap { NSImage(contentsOfFile: $0)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        check("一键适配：屏幕原生分辨率 + 屏幕比例", prepared.map { abs(Double($0.width) - (studio.project?.screenWidth ?? 0)) < 2 } ?? false,
              String(format: "%.1fs · %@ · %@", Date().timeIntervalSince(t0), studio.project?.prepNote ?? "", studio.prepError ?? ""))
        snap("2-画面准备-前后对比")

        // ② 拆层（模拟识别：女孩 = 画面右半的前景实例；头发 = 头部框）
        studio.goToLayers()
        if !useAI {
            StudioSegmenter.detectOverride = { _ in #"{"items":[{"name":"女孩","box":[520,120,900,1000],"point":[700,600]}]}"# }
        }
        studio.describe = env["AIWALLPAPER_STUDIO_DESCRIBE"] ?? "女孩"
        studio.detect()
        for _ in 0..<600 where studio.detecting { try? await Task.sleep(for: .milliseconds(100)) }
        check("用一句话认出图层", !studio.candidates.isEmpty,
              studio.candidates.map { "\($0.name)（\($0.source)，\(Int($0.mask.coverage * 100))%）" }.joined(separator: "、") + (studio.detectError ?? ""))
        for c in studio.candidates { studio.confirm(c.id) }
        if manual {
        // 手动圈：在左上角招牌处点魔棒
        studio.addManual()
        studio.tool = .wand
        studio.canvasInput(CGPoint(x: 0.28, y: 0.16), ended: true)
        if (studio.candidates.last?.mask.coverage ?? 0) == 0 {
            // 魔棒漫太多被撤回（有提示）→ 像用户一样换画笔刷一笔
            studio.tool = .brush
            for k in 0..<12 { studio.canvasInput(CGPoint(x: 0.2 + Double(k) * 0.012, y: 0.14 + Double(k % 3) * 0.01), ended: k == 11) }
        }
        if let id = studio.editingID { studio.rename(id, "霓虹招牌") }
        check("手动圈：魔棒点一下出选区", (studio.candidates.last?.mask.coverage ?? 0) > 0.001,
              String(format: "%.1f%%", (studio.candidates.last?.mask.coverage ?? 0) * 100))
        }
        snap("3-拆分图层-认出来的")
        studio.editingID = nil
        StudioSegmenter.detectOverride = nil

        let savedInpaint = UserDefaults.standard.object(forKey: "studioAIInpaint")
        studio.aiInpaint = useAI                        // 免费模式不调 AI 补底；didSet 会写 defaults，拆完恢复用户原设置
        studio.split()
        for _ in 0..<1200 where studio.splitting { try? await Task.sleep(for: .milliseconds(100)) }
        UserDefaults.standard.set(savedInpaint, forKey: "studioAIInpaint")
        let layers = studio.project?.layers ?? []
        check("拆分：背景（已补洞）+ 各层", layers.filter { $0.kind == .cutout }.count >= 1 && layers.first?.kind == .background,
              layers.map { "\($0.name)[\($0.effects.map(\.kind.label).joined(separator: "/"))]" }.joined(separator: " · "))
        // AIWALLPAPER_STUDIO_PARTICLES=bamboo,petals…：拆完后从「添加图层」加飘落特效
        for k in (env["AIWALLPAPER_STUDIO_PARTICLES"] ?? "").split(separator: ",").compactMap({ AtmosphereKind(rawValue: String($0)) }) {
            studio.addParticles(k)
        }
        if let occ = studio.project?.layers.first(where: { $0.imagePath?.contains("layer-occluder") ?? false }) {
            check("前景遮挡单独成层", true, "「\(occ.name)」在最前面，主体从去遮挡的干净图里拆")
        } else if !studio.occluderNames.isEmpty {
            check("前景遮挡单独成层", false, "认出了「\(studio.occluderNames.joined(separator: "、"))」但没拆成层")
        }
        if template == "sakura" { check("开始页选的风格「樱花飘落」→ 自动加花瓣层", layers.contains { $0.particle == .petals }) }
        if useAI, let bg = layers.first(where: { $0.kind == .background }) {
            check("AI 补底", bg.aiFillPath != nil && bg.imagePath == bg.aiFillPath, bg.imagePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "")
        }
        snapDelayed("4-拆完-图层炸开", after: 1.6)
        try? await Task.sleep(for: .seconds(1.8))
        studio.dismissExplode()

        // ③ 动效：选中女孩，加「飘动」，调景深；改上下顺序
        if let girl = layers.first(where: { $0.name == "女孩" }) {
            studio.selectedLayerID = girl.id
            studio.toggleEffect(.flutter, on: girl.id)
            studio.setEffect(.flutter, on: girl.id, strength: 0.6)
        }
        if let sign = studio.project?.layers.first(where: { $0.name == "霓虹招牌" }) {
            let before = studio.project?.layers.firstIndex { $0.id == sign.id } ?? 0
            studio.move(sign.id, up: true)
            let after = studio.project?.layers.firstIndex { $0.id == sign.id } ?? 0
            check("上下顺序：招牌往上挪一层", after == before + 1, "\(before) → \(after)")
        }
        try? await Task.sleep(for: .milliseconds(400))
        studio.rebuildScene()
        check("预览场景建好，没有不支持的效果", studio.scene != nil && (studio.scene?.unsupported.isEmpty ?? false),
              studio.scene?.unsupported.joined(separator: "；") ?? "无场景")
        snap("5-动效与图层")
        if let p = studio.project {
            let motion = renderGIF(p, name: "6-成品动效.gif")
            check("成品在动（离屏渲染 2 秒前后帧差）", motion > 0.3, String(format: "平均像素差 %.2f", motion))
            if env["AIWALLPAPER_STUDIO_VIDEO"] == "1" {
                let ok = await renderMP4(p, name: "6-成品动效.mp4", seconds: 8)
                check("成品视频（8 秒 30fps，鼠标绕圈看景深）", ok)
            }
        }
        studio.step = .done
        snap("7-应用")
        // AIWALLPAPER_STUDIO_APPLY=1：真的设到桌面，抓桌面渲染层，再撤掉并清掉记录（不留在用户桌面上）
        if env["AIWALLPAPER_STUDIO_APPLY"] == "1" {
            studio.apply(appState: app)
            check("设为壁纸：桌面记录已保存", StudioStore.loadDesktop() != nil)
            try? await Task.sleep(for: .seconds(4))
            let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
            let mine = list.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == ProcessInfo.processInfo.processIdentifier
                && (($0[kCGWindowLayer as String] as? Int) ?? 0) < -1000 }
            if let id = mine.first?[kCGWindowNumber as String] as? Int {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-x", "-o", "-l", "\(id)", out.appendingPathComponent("8-桌面实拍.png").path]
                try? p.run(); p.waitUntilExit()
                check("桌面渲染层已出画面", FileManager.default.fileExists(atPath: out.appendingPathComponent("8-桌面实拍.png").path))
            } else {
                check("桌面渲染层已出画面", false, "没找到桌面层窗口")
            }
            app.stopDynamicWallpaper()
            check("撤掉并清掉记录", StudioStore.loadDesktop() == nil)
        }
        let failed = results.filter { !$0.1 }
        print("\n== 工作室自测：\(results.count - failed.count)/\(results.count) 通过 ==")
        exit(failed.isEmpty ? 0 : 1)
    }

    @MainActor private static func snap(_ name: String) {
        let size = NSSize(width: 1440, height: 860)
        let host = NSHostingView(rootView: StudioView(studio: AppState.shared.studio).environmentObject(AppState.shared)
            .environment(\.labStaticLayout, true).frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("\(name).png"))
    }

    @MainActor private static func snapDelayed(_ name: String, after: Double) {
        // 炸开动画要在真实窗口里跑：放进离屏窗口，等动画走完再截
        let size = NSSize(width: 1440, height: 860)
        let host = NSHostingView(rootView: StudioView(studio: AppState.shared.studio).environmentObject(AppState.shared)
            .environment(\.labStaticLayout, true).frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.level = .floating
        window.orderFrontRegardless()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(after))
            // cacheDisplay 走绘制路径，3D 旋转 / 缩放这类图层变换拍不到 → 按窗口编号抓真实合成画面
            let path = out.appendingPathComponent("\(name).png").path
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", path]
            try? p.run()
            p.waitUntilExit()
            window.orderOut(nil)
        }
    }

    /// 离屏渲染成品 MP4（屏幕一半分辨率、30fps），鼠标慢慢绕圈——看景深错位
    @MainActor private static func renderMP4(_ p: StudioProject, name: String, seconds: Double) async -> Bool {
        let w = Int(p.screenWidth / 2) / 2 * 2, h = Int(p.screenHeight / 2) / 2 * 2
        let scene = StudioScene.build(p, viewSize: CGSize(width: w, height: h))
        let view = SKView(frame: CGRect(x: 0, y: 0, width: w, height: h))
        view.presentScene(scene)
        let url = out.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 16_000_000],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        ])
        writer.add(input)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)
        let fps = 30, frames = Int(seconds * Double(fps))
        var t = 0.0
        scene.cursorOverride = { CGPoint(x: 0.5 + 0.32 * cos(t * 2 * .pi / seconds), y: 0.5 + 0.22 * sin(t * 2 * .pi / seconds)) }
        for k in 0..<frames {
            t = Double(k) / Double(fps)
            scene.fixedTime = t
            scene.update(0)
            guard let cg = view.texture(from: scene)?.cgImage(), let pool = adaptor.pixelBufferPool else { continue }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            guard let pb else { continue }
            CVPixelBufferLockBaseAddress(pb, [])
            if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            while !input.isReadyForMoreMediaData { try? await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: CMTimeScale(fps)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        return writer.status == .completed
    }

    /// 离屏渲染 4 秒成品 GIF（960 宽），返回第 0.5s 与第 2.5s 两帧的平均像素差
    @MainActor private static func renderGIF(_ p: StudioProject, name: String) -> Double {
        let w = 960.0, h = w * p.screenHeight / p.screenWidth
        let scene = StudioScene.build(p, viewSize: CGSize(width: w, height: h))
        let view = SKView(frame: CGRect(x: 0, y: 0, width: w, height: h))
        view.presentScene(scene)
        let url = out.appendingPathComponent(name) as CFURL
        guard let dest = CGImageDestinationCreateWithURL(url, UTType.gif.identifier as CFString, 24, nil) else { return 0 }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        var a: [UInt8]? , b: [UInt8]?
        scene.cursorOverride = { CGPoint(x: 0.5, y: 0.5) }
        for k in 0..<24 {
            let t = Double(k) / 6
            scene.fixedTime = t
            scene.update(0)
            guard let cg = view.texture(from: scene)?.cgImage() else { continue }
            CGImageDestinationAddImage(dest, cg, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / 6]] as CFDictionary)
            if k == 3 { a = pixels(cg) }
            if k == 15 { b = pixels(cg) }
        }
        CGImageDestinationFinalize(dest)
        guard let a, let b, a.count == b.count else { return 0 }
        var s = 0
        for i in stride(from: 0, to: a.count, by: 4) { s += abs(Int(a[i]) - Int(b[i])) + abs(Int(a[i + 1]) - Int(b[i + 1])) + abs(Int(a[i + 2]) - Int(b[i + 2])) }
        return Double(s) / Double(a.count / 4 * 3)
    }

    private static func pixels(_ cg: CGImage) -> [UInt8] {
        let w = 320, h = max(1, 320 * cg.height / cg.width)
        var b = [UInt8](repeating: 0, count: w * h * 4)
        let c = CGContext(data: &b, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return b
    }
}
