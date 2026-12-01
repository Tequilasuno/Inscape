import AVFoundation
import AppKit
import SpriteKit

// WE 壁纸复刻验收：渲染我们的版本 → 按录屏的码率编码（让两边都带同样的压缩噪声）→ 两段视频同样抽帧 → 10 项功能指标 + 并排视频 + 热力图
// 用法：AIWALLPAPER_WE_REPLICA=<壁纸目录（含 unpacked/ we_assets/）> AIWALLPAPER_WE_REF=<录屏.mp4> AIWALLPAPER_WE_OUT=<输出目录>
// 录屏底部是 Windows 任务栏：比对时去掉底部 4%
// 时间相位对不齐（WE 的时钟从加载壁纸开始），所以指标都不依赖相位：运动分布、各区运动强度、周期、幅度、闪烁强度

enum WEReplicaTest {
    static var isRequested: Bool { ProcessInfo.processInfo.environment["AIWALLPAPER_WE_REPLICA"] != nil }

    struct Item: Codable { let name: String; let pass: Bool; let ours: Double; let ref: Double; let rule: String }

    @MainActor static func run() async {
        let env = ProcessInfo.processInfo.environment
        let dir = URL(fileURLWithPath: env["AIWALLPAPER_WE_REPLICA"]!)
        let refURL = URL(fileURLWithPath: env["AIWALLPAPER_WE_REF"] ?? "")
        let out = URL(fileURLWithPath: env["AIWALLPAPER_WE_OUT"] ?? NSTemporaryDirectory())
        let seconds = Double(env["AIWALLPAPER_WE_SECONDS"] ?? "30") ?? 30
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        do {
            let we = try WEScene.load(dir: dir)
            // 对照实验：AIWALLPAPER_WE_CONTROL = static（全静止）/ half（位移减半）/ nogodrays / double
            switch env["AIWALLPAPER_WE_CONTROL"] ?? "" {
            case "static": WEEffectStack.disabled = WEEffectStack.supported
            case "half": WEEffectStack.amplitudeScale = 0.5
            case "double": WEEffectStack.amplitudeScale = 2
            case "nogodrays": WEEffectStack.disabled = ["godrays"]
            default: break
            }
            let refAsset = AVURLAsset(url: refURL)
            guard let track = try await refAsset.loadTracks(withMediaType: .video).first else { print("FAIL 录屏读不了"); exit(1) }
            let natural = try await track.load(.naturalSize)
            let rate = try await track.load(.estimatedDataRate)
            let dur = try await CMTimeGetSeconds(refAsset.load(.duration))
            print(String(format: "录屏 %.0f×%.0f %.1fs %.2f Mbps", natural.width, natural.height, dur, rate / 1e6))
            let vw = natural.width, vh = natural.height

            // 音频（录屏音轨）与时钟（录屏时刻）：AIWALLPAPER_WE_AUDIO=<音频文件>、AIWALLPAPER_WE_CLOCK=<yyyy-MM-dd HH:mm:ss>
            let spectrum = env["AIWALLPAPER_WE_AUDIO"].flatMap { WEAudioSpectrum.load(audioURL: URL(fileURLWithPath: $0), seconds: min(seconds, dur) + 1) }
            if let g = env["AIWALLPAPER_WE_AUDIO_GAIN"].flatMap(Double.init) { spectrum?.gain = Float(g) }
            if let clock = env["AIWALLPAPER_WE_CLOCK"] {
                let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
                WESceneScriptHost.fakeNow = fmt.date(from: clock)?.timeIntervalSince1970
            }
            if let g = env["AIWALLPAPER_WE_PARALLAX"].flatMap(Double.init) { WEPlayerScene.parallaxGain = g }
            // 1. 渲染我们的版本（30fps）并按录屏码率编码
            let scene = WEPlayerScene.build(we, viewSize: CGSize(width: vw, height: vh), spectrum: spectrum)
            let hasMasks = we.layers.contains { $0.effects.contains { ["foliagesway", "shake"].contains($0.name) } }
            var elementMasks: [String: [Bool]] = [:]
            var refFirst: Frames?
            if !hasMasks {
                // 元素模式：先读录屏认出鼠标轨迹，我们的渲染按同样的轨迹走
                elementMasks = WEReplicaTest.elementMasks(scene: scene)
                let n0 = Int(min(seconds, dur) * 15)
                let r = try await Frames.extract(url: refURL, count: n0, fps: 15, shiftMask: [Bool](repeating: false, count: Frames.bw * Frames.bh))
                let track = cursorTrack(r)
                try? track.map { String(format: "%.3f,%.3f", $0.x, $0.y) }.joined(separator: "\n").write(to: out.appendingPathComponent("鼠标轨迹.csv"), atomically: true, encoding: .utf8)
                scene.cursorOverride = { [weak scene] in
                    let t = scene?.fixedTime ?? 0
                    return track.isEmpty ? CGPoint(x: 0.5, y: 0.5) : track[min(track.count - 1, max(0, Int(t * 15)))]
                }
                refFirst = r
            }
            if !scene.unsupported.isEmpty { print("      暂不支持：\(scene.unsupported.joined(separator: "；"))") }
            let oursURL = out.appendingPathComponent("ours.mp4")
            let t0 = Date()
            try await renderVideo(scene: scene, size: CGSize(width: vw, height: vh), seconds: min(seconds, dur), bitrate: Double(rate), to: oursURL)
            print(String(format: "      渲染 + 编码 %.1fs", Date().timeIntervalSince(t0)))

            // 2. 两边同样抽帧（15fps，480×270 灰度 + 960×540 灰度用于测整体位移）
            // 区域：按场景坐标把 WE 遮罩映射到 480×270（整图位移在 960×540 的「其它区」上测）
            let regions = Regions.make(we: we, scene: scene, viewSize: CGSize(width: vw, height: vh))
            let n = Int(min(seconds, dur) * 15)
            let ref: Frames
            if let refFirst { ref = refFirst } else { ref = try await Frames.extract(url: refURL, count: n, fps: 15, shiftMask: regions.otherBig) }
            let ours = try await Frames.extract(url: oursURL, count: n, fps: 15, shiftMask: hasMasks ? regions.otherBig : [Bool](repeating: false, count: Frames.bw * Frames.bh))
            print("      抽帧 \(ref.count) / \(ours.count)")
            let items = hasMasks ? Metrics.evaluate(ref: ref, ours: ours, regions: regions, out: out)
                : evaluateElements(ref: ref, ours: ours, masks: elementMasks, valid: regions.valid, out: out)
            let passed = items.filter(\.pass).count
            var report = "# 复刻对比：\(dir.lastPathComponent)\n\n功能准确率 **\(passed)/\(items.count) = \(Int(Double(passed) / Double(items.count) * 100))%**\n\n| 项 | 结果 | 我们 | 录屏 | 规则 |\n|-|-|-|-|-|\n"
            for it in items {
                report += "| \(it.name) | \(it.pass ? "✅" : "❌") | \(String(format: "%.3f", it.ours)) | \(String(format: "%.3f", it.ref)) | \(it.rule) |\n"
                print("\(it.pass ? "PASS" : "FAIL")  \(it.name)  —  我们 \(String(format: "%.3f", it.ours)) · 录屏 \(String(format: "%.3f", it.ref)) · \(it.rule)")
            }
            if !scene.unsupported.isEmpty { report += "\n暂不支持：\(scene.unsupported.joined(separator: "；"))\n" }
            try report.write(to: out.appendingPathComponent("report.md"), atomically: true, encoding: .utf8)
            try JSONEncoder().encode(items).write(to: out.appendingPathComponent("report.json"))
            try await SideBySide.write(ref: refURL, ours: oursURL, seconds: min(seconds, dur, 20), to: out.appendingPathComponent("并排对比.mp4"))
            print("== 功能准确率 \(passed)/\(items.count) = \(Int(Double(passed) / Double(items.count) * 100))% ==")
            exit(0)
        } catch {
            print("FAIL \(error)")
            exit(1)
        }
    }

    // MARK: - 渲染

    @MainActor
    static func renderVideo(scene: WEPlayerScene, size: CGSize, seconds: Double, bitrate: Double, to url: URL) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: max(1_000_000, Int(bitrate))]])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height)])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        let view = SKView(frame: CGRect(origin: .zero, size: size))
        view.presentScene(scene)
        let frames = Int(seconds * 30)
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            autoreleasepool {
                scene.fixedTime = Double(i) / 30
                scene.update(0)
                guard let cg = view.texture(from: scene)?.cgImage(), let pool = adaptor.pixelBufferPool else { return }
                var pb: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
                guard let pb else { return }
                CVPixelBufferLockBaseAddress(pb, [])
                if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: Int(size.width), height: Int(size.height),
                                       bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                    ctx.draw(cg, in: CGRect(origin: .zero, size: size))
                }
                CVPixelBufferUnlockBaseAddress(pb, [])
                adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
    }

    // MARK: - 抽帧

    /// 省内存（2026-11-20：4 个进程各存两份 960×540 浮点帧序列 ≈ 每份 0.9GB，把 16GB 内存撑爆）：
    /// 小帧存 8 位灰度；大帧不存，抽帧时就地算竖直位移
    struct Frames {
        let small: [[UInt8]]          // 480×270 灰度
        let dy: [Double]              // 每帧相对第 0 帧的竖直位移（960×540 像素）
        let meanRGB: [Float]          // 480×270×3 平均
        var count: Int { small.count }
        static let sw = 480, sh = 270, bw = 960, bh = 540

        static func extract(url: URL, count: Int, fps: Double, shiftMask: [Bool]) async throws -> Frames {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero
            gen.maximumSize = CGSize(width: bw, height: bh)
            var small: [[UInt8]] = [], dy: [Double] = []
            var base: [UInt8] = []
            let idx: [Int] = (0..<(bw * bh)).filter { shiftMask[$0] && $0 / bw > 8 && $0 / bw < bh - 8 && ($0 % 3 == 0) }
            var mean = [Float](repeating: 0, count: sw * sh * 3)
            for i in 0..<count {
                autoreleasepool {
                    guard let cg = try? gen.copyCGImage(at: CMTime(seconds: Double(i) / fps + 0.02, preferredTimescale: 600), actualTime: nil) else { return }
                    let big = gray8(rgba(cg, bw, bh), bw * bh)
                    if base.isEmpty { base = big }
                    dy.append(Metrics.shift(big, base, idx))
                    let s = rgba(cg, sw, sh)
                    small.append(gray8(s, sw * sh))
                    for p in 0..<(sw * sh) { for c in 0..<3 { mean[p * 3 + c] += Float(s[p * 4 + c]) } }
                }
            }
            let n = Float(max(small.count, 1))
            return Frames(small: small, dy: dy, meanRGB: mean.map { $0 / n })
        }

        static func rgba(_ cg: CGImage, _ w: Int, _ h: Int) -> [UInt8] {
            var b = [UInt8](repeating: 0, count: w * h * 4)
            let ctx = CGContext(data: &b, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return b
        }
        static func gray8(_ b: [UInt8], _ n: Int) -> [UInt8] {
            var g = [UInt8](repeating: 0, count: n)
            for p in 0..<n {
                let r = Float(b[p * 4]), gr = Float(b[p * 4 + 1]), bl = Float(b[p * 4 + 2])
                let v: Float = 0.299 * r + 0.587 * gr + 0.114 * bl + 0.5
                g[p] = UInt8(min(Float(255), v))
            }
            return g
        }
    }

    // MARK: - 区域（480×270，行 0 = 顶部）

    struct Regions {
        var valid: [Bool]             // 去掉底部任务栏
        var foliage: [Bool]
        var shake: [Bool]
        var other: [Bool]
        var bright: [Bool]
        var otherBig: [Bool]          // 960×540 版

        static func make(we: WEScene, scene: WEPlayerScene, viewSize: CGSize) -> Regions {
            let w = Frames.sw, h = Frames.sh
            // 每个效果的遮罩（取第一个图片层）
            let layer = we.layers.first { $0.kind == .image && $0.visible }
            var foliageMask: [Float]? , shakeMask: [Float]?, brightMask: [Float]?
            var mw = 0, mh = 0
            func load(_ path: String?, channel: (UInt8, UInt8, UInt8, UInt8) -> Float) -> [Float]? {
                guard let path, let cg = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
                mw = 512; mh = Int(512 * Double(cg.height) / Double(cg.width))
                let b = Frames.rgba(cg, mw, mh)
                return (0..<(mw * mh)).map { channel(b[$0 * 4], b[$0 * 4 + 1], b[$0 * 4 + 2], b[$0 * 4 + 3]) }
            }
            for e in layer?.effects ?? [] {
                guard let p = e.passes.first else { continue }
                if e.name == "foliagesway", let m = p.texture(1), m != "util/white" {
                    foliageMask = load(we.resolve(m)) { r, _, _, _ in Float(r) / 255 }
                }
                if e.name == "shake", let m = p.texture(1) {
                    shakeMask = load(we.resolve(m)) { r, g, _, _ in
                        let dx = (Float(r) / 255 - 0.498) * 2, dy = (Float(g) / 255 - 0.498) * 2
                        return (dx * dx + dy * dy).squareRoot()
                    }
                }
                if e.name == "godrays", let img = layer?.imagePath {
                    let th = Float(p.value("raythreshold", 0.5))
                    brightMask = load(img) { r, g, b, _ in (0.11 * Float(r) + 0.59 * Float(g) + 0.3 * Float(b)) / 255 >= th ? 1 : 0 }
                }
            }
            let mwS = mw, mhS = mh
            func sample(_ m: [Float]?, _ x: Int, _ y: Int, _ W: Int, _ H: Int) -> Float {
                guard let m, mwS > 0 else { return 0 }
                // 屏幕像素 → 场景坐标（y 向上）→ 图片 uv（行 0 = 顶部）
                let sx = (CGFloat(x) + 0.5) / CGFloat(W) * viewSize.width, sy = (1 - (CGFloat(y) + 0.5) / CGFloat(H)) * viewSize.height
                let wx = (sx - scene.coverOffset.x) / scene.coverScale, wy = (sy - scene.coverOffset.y) / scene.coverScale
                let u = wx / we.width, v = 1 - wy / we.height
                guard u >= 0, u < 1, v >= 0, v < 1 else { return 0 }
                return m[min(mhS - 1, Int(v * CGFloat(mhS))) * mwS + min(mwS - 1, Int(u * CGFloat(mwS)))]
            }
            var r = Regions(valid: [], foliage: [], shake: [], other: [], bright: [], otherBig: [])
            for y in 0..<h { for x in 0..<w {
                let valid = y < Int(Double(h) * 0.96)
                let f = sample(foliageMask, x, y, w, h) > 0.25, s = sample(shakeMask, x, y, w, h) > 0.15
                r.valid.append(valid)
                r.foliage.append(valid && f)
                r.shake.append(valid && s)
                r.other.append(valid && !f && !s)
                r.bright.append(valid && sample(brightMask, x, y, w, h) > 0.5)
            } }
            for y in 0..<Frames.bh { for x in 0..<Frames.bw {
                let valid = y < Int(Double(Frames.bh) * 0.96)
                r.otherBig.append(valid && sample(foliageMask, x, y, Frames.bw, Frames.bh) <= 0.25 && sample(shakeMask, x, y, Frames.bw, Frames.bh) <= 0.15)
            } }
            return r
        }
    }

    // MARK: - 指标

    enum Metrics {
        static func evaluate(ref: Frames, ours: Frames, regions: Regions, out: URL) -> [Item] {
            let n = min(ref.count, ours.count)
            let P = Frames.sw * Frames.sh
            func motion(_ f: Frames) -> [Float] {
                var m = [Float](repeating: 0, count: P)
                for i in 1..<n { for p in 0..<P { m[p] += abs(Float(f.small[i][p]) - Float(f.small[i - 1][p])) } }
                return m.map { $0 / Float(n - 1) }
            }
            let mr = motion(ref), mo = motion(ours)
            saveHeat(mr, mo, to: out.appendingPathComponent("运动热力图（左录屏 右我们）.png"))
            func mean(_ v: [Float], _ mask: [Bool]) -> Double {
                var s = 0.0, c = 0
                for p in 0..<v.count where mask[p] { s += Double(v[p]); c += 1 }
                return c > 0 ? s / Double(c) : 0
            }
            func corr(_ a: [Float], _ b: [Float], _ mask: [Bool]) -> Double {
                let ma = mean(a, mask), mb = mean(b, mask)
                var sab = 0.0, saa = 0.0, sbb = 0.0
                for p in 0..<a.count where mask[p] {
                    let da = Double(a[p]) - ma, db = Double(b[p]) - mb
                    sab += da * db; saa += da * da; sbb += db * db
                }
                return sab / max((saa * sbb).squareRoot(), 1e-9)
            }
            var items: [Item] = []
            func ratioItem(_ name: String, _ o: Double, _ r: Double, _ lo: Double, _ hi: Double) {
                let ratio = o / max(r, 1e-9)
                items.append(Item(name: name, pass: ratio >= lo && ratio <= hi, ours: o, ref: r, rule: "比值 \(lo)–\(hi)（现 \(String(format: "%.2f", ratio))）"))
            }
            // F1 构图与色彩：平均帧（灰度相关 + RGB 平均差）
            let grayMean: (Frames) -> [Float] = { f in (0..<P).map { 0.299 * f.meanRGB[$0 * 3] + 0.587 * f.meanRGB[$0 * 3 + 1] + 0.114 * f.meanRGB[$0 * 3 + 2] } }
            let gr = grayMean(ref), go = grayMean(ours)
            let c1 = corr(go, gr, regions.valid)
            var mad = 0.0, cnt = 0
            for p in 0..<P where regions.valid[p] { for c in 0..<3 { mad += Double(abs(ours.meanRGB[p * 3 + c] - ref.meanRGB[p * 3 + c])) }; cnt += 3 }
            mad /= Double(max(cnt, 1))
            // 每个功能一项（2026-11-20：之前体积光拆成两项、运动拆成多项，缺一个效果只丢 1/10，「去掉体积光」也能拿 90%——对照实验发现）
            items.append(Item(name: "构图与色彩（平均帧相关 ≥0.95 且平均色差 ≤2）", pass: c1 >= 0.95 && mad <= 2, ours: mad, ref: c1,
                              rule: String(format: "相关 %.3f · 色差 %.2f", c1, mad)))
            // F2 运动分布
            let c2 = corr(mo, mr, regions.valid)
            items.append(Item(name: "运动分布（热力图相关）", pass: c2 >= 0.7, ours: c2, ref: 1, rule: "≥ 0.7"))
            // F3/F4 整图浮动（其它区域的竖直位移时间序列）
            let dyR = Array(ref.dy.prefix(n)), dyO = Array(ours.dy.prefix(n))
            let pr = period(dyR, fps: 15), po = period(dyO, fps: 15)
            try? (zip(dyR, dyO).map { "\($0),\($1)" }.joined(separator: "\n")).write(to: out.appendingPathComponent("dy.csv"), atomically: true, encoding: .utf8)
            items.append(Item(name: "整图浮动周期（秒）", pass: abs(po - pr) <= 0.15 * pr, ours: po, ref: pr, rule: "±15%"))
            ratioItem("整图浮动幅度（px@540，标准差）", std(dyO), std(dyR), 0.8, 1.25)
            // F5–F7 分区运动强度
            ratioItem("树叶区运动强度", mean(mo, regions.foliage), mean(mr, regions.foliage), 0.8, 1.25)
            ratioItem("抖动区（头发 / 饰品）运动强度", mean(mo, regions.shake), mean(mr, regions.shake), 0.8, 1.25)
            ratioItem("其它区运动强度", mean(mo, regions.other), mean(mr, regions.other), 0.8, 1.25)
            // F8/F9 光斑：8×8 块平均后的时间标准差（只剩亮度变化）、平均亮度
            let fr = flicker(ref, regions.bright, n), fo = flicker(ours, regions.bright, n)
            let br = mean(gr, regions.bright), bo = mean(go, regions.bright)
            let fl = fo / max(fr, 1e-9)
            items.append(Item(name: "体积光（光斑区亮度差 ≤1.5 且闪烁比值 0.7–1.4）", pass: abs(bo - br) <= 1.5 && fl >= 0.7 && fl <= 1.4, ours: bo, ref: br,
                              rule: String(format: "亮度差 %.2f · 闪烁比值 %.2f（对照：去掉体积光 亮度差 2.3–3.1）", bo - br, fl)))
            print(String(format: "      位移序列：录屏 std %.2f 周期 %.2fs；我们 std %.2f 周期 %.2fs", std(dyR), pr, std(dyO), po))
            return items
        }

        /// 每帧相对第 0 帧的竖直位移（960×540，±6px 搜索 + 抛物线亚像素）
        /// 一帧相对基准帧的竖直位移（960×540，±6px 搜索 + 抛物线亚像素）
        static func shift(_ cur: [UInt8], _ base: [UInt8], _ idx: [Int]) -> Double {
            let W = Frames.bw
            var sad: [Double] = []
            for d in -6...6 {
                var s = 0
                for p in idx { s += abs(Int(cur[p]) - Int(base[p + d * W])) }
                sad.append(Double(s))
            }
            let k = sad.indices.min { sad[$0] < sad[$1] }!
            var sub = Double(k - 6)
            if k > 0 && k < sad.count - 1 {
                let a = sad[k - 1], b = sad[k], c = sad[k + 1]
                let den = a - 2 * b + c
                if den > 0 { sub += 0.5 * (a - c) / den }
            }
            return sub
        }

        static func std(_ v: [Double]) -> Double {
            let m = v.reduce(0, +) / Double(max(v.count, 1))
            return (v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(max(v.count, 1))).squareRoot()
        }

        /// 主周期：7 帧滑动平均去掉压缩抖动 → 去掉线性漂移 → 归一化自相关，在 0.8–8 秒里找第一个 r > 0.2 的局部峰（没有就取最大）
        /// （旧版直接找第一个峰，抓到的是 H.264 关键帧间隔 7 帧 = 0.47s，两边一样所以「通过」——对照实验发现）
        static func period(_ v: [Double], fps: Double) -> Double {
            guard v.count > 20 else { return 0 }
            var sm = v
            for i in v.indices { let a = max(0, i - 3), b = min(v.count - 1, i + 3); sm[i] = v[a...b].reduce(0, +) / Double(b - a + 1) }
            let n = Double(sm.count), xm = (n - 1) / 2, ym = sm.reduce(0, +) / n
            var sxy = 0.0, sxx = 0.0
            for (i, y) in sm.enumerated() { sxy += (Double(i) - xm) * (y - ym); sxx += (Double(i) - xm) * (Double(i) - xm) }
            let slope = sxy / max(sxx, 1e-9)
            let x = sm.enumerated().map { $0.element - ym - slope * (Double($0.offset) - xm) }
            let c0 = x.map { $0 * $0 }.reduce(0, +) / n
            guard c0 > 1e-6 else { return 0 }
            let lo = Int(0.8 * fps), hi = min(Int(8 * fps), x.count / 2)
            guard hi > lo + 2 else { return 0 }
            var r: [Double] = []
            for lag in 0...hi {
                var s = 0.0
                for i in 0..<(x.count - lag) { s += x[i] * x[i + lag] }
                r.append(s / Double(x.count - lag) / c0)
            }
            for lag in (lo + 1)..<hi where r[lag] > 0.2 && r[lag] >= r[lag - 1] && r[lag] >= r[lag + 1] { return Double(lag) / fps }
            let best = (lo...hi).max { r[$0] < r[$1] } ?? lo
            return Double(best) / fps
        }

        static func flicker(_ f: Frames, _ mask: [Bool], _ n: Int) -> Double {
            let W = Frames.sw, H = Frames.sh, B = 8
            let bw = W / B, bh = H / B
            var blocks: [Int] = []
            for by in 0..<bh { for bx in 0..<bw {
                var c = 0
                for y in 0..<B { for x in 0..<B where mask[(by * B + y) * W + bx * B + x] { c += 1 } }
                if c > B * B / 3 { blocks.append(by * bw + bx) }
            } }
            guard !blocks.isEmpty else { return 0 }
            var total = 0.0
            for b in blocks {
                let bx = b % bw, by = b / bw
                var series: [Double] = []
                for i in 0..<n {
                    var s = 0.0
                    for y in 0..<B { for x in 0..<B { s += Double(f.small[i][(by * B + y) * W + bx * B + x]) } }
                    series.append(s / Double(B * B))
                }
                total += std(series)
            }
            return total / Double(blocks.count)
        }

        static func saveHeat(_ a: [Float], _ b: [Float], to url: URL) {
            let w = Frames.sw, h = Frames.sh
            var bytes = [UInt8](repeating: 255, count: w * 2 * h * 4)
            for y in 0..<h { for x in 0..<w {
                for (k, m) in [a, b].enumerated() {
                    let v = UInt8(min(255, m[y * w + x] * 12))
                    let i = (y * w * 2 + k * w + x) * 4
                    bytes[i] = v; bytes[i + 1] = v; bytes[i + 2] = v
                }
            } }
            let ctx = CGContext(data: &bytes, width: w * 2, height: h, bitsPerComponent: 8, bytesPerRow: w * 8, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            if let cg = ctx.makeImage() { try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: url) }
        }
    }

    // MARK: - 并排视频（左录屏 右我们，各 960×540）

    enum SideBySide {
        static func write(ref: URL, ours: URL, seconds: Double, to url: URL) async throws {
            try? FileManager.default.removeItem(at: url)
            let W = 960, H = 540
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: W * 2, AVVideoHeightKey: H])
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: W * 2, kCVPixelBufferHeightKey as String: H])
            writer.add(input)
            writer.startWriting()
            writer.startSession(atSourceTime: .zero)
            let gens = [ref, ours].map { u -> AVAssetImageGenerator in
                let g = AVAssetImageGenerator(asset: AVURLAsset(url: u))
                g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
                g.maximumSize = CGSize(width: W, height: H)
                return g
            }
            let fps = 15.0
            for i in 0..<Int(seconds * fps) {
                let t = CMTime(seconds: Double(i) / fps + 0.02, preferredTimescale: 600)
                while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
                guard let pool = adaptor.pixelBufferPool else { continue }
                var pb: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
                guard let pb else { continue }
                CVPixelBufferLockBaseAddress(pb, [])
                if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: W * 2, height: H, bitsPerComponent: 8,
                                       bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                    for (k, g) in gens.enumerated() {
                        if let cg = try? g.copyCGImage(at: t, actualTime: nil) { ctx.draw(cg, in: CGRect(x: k * W, y: 0, width: W, height: H)) }
                    }
                }
                CVPixelBufferUnlockBaseAddress(pb, [])
                adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps)))
            }
            input.markAsFinished()
            await writer.finishWriting()
        }
    }
}
