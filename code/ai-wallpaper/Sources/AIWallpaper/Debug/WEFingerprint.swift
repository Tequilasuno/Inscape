import AVFoundation
import AppKit

// 动效壁纸「质量指纹」：只要一段录屏（30 秒左右），量出可比较的质量指标——《高质量动效壁纸标准》的尺子
// 用法：AIWALLPAPER_WE_FINGERPRINT=<录屏.mp4> AIWALLPAPER_WE_OUT=<输出目录> [AIWALLPAPER_WE_CROP_BOTTOM=0.04（去掉任务栏）]
// 15fps 抽帧，480×270 灰度；压缩噪声用「几乎不动的像素」的运动中位数当底噪扣掉
//
// 指标（全部与相位无关，不需要源文件）：
//  1 运动覆盖率      运动高于底噪 3 倍的像素占比（活着的面积）
//  2 运动集中度      运动量最大的 10% 像素占总运动量的比例（焦点：越高越集中）
//  3 整体浮动        整帧竖直位移的均方根（% 屏高）与主周期
//  4 节奏            8×8 块亮度序列的主周期中位数（秒）与周期种类数（相差 >15% 算不同）
//  5 同步度          运动块两两之间亮度序列相关的平均值（越高越像「一起动」）
//  6 光的变化        块平均亮度（去掉运动后）的时间标准差的中位数（0–255）
//  7 循环可见度      2–15 秒里整帧最像开头的那一刻，帧差 / 相邻帧差（越小越容易看出在循环）

extension WEReplicaTest {
    static var fingerprintRequested: String? { ProcessInfo.processInfo.environment["AIWALLPAPER_WE_FINGERPRINT"] }

    struct Fingerprint: Codable {
        var coverage: Double, concentration: Double
        var floatRMSPercent: Double, floatPeriod: Double
        var rhythmMedianPeriod: Double, rhythmKinds: Int
        var synchrony: Double, lightChange: Double, loopVisibility: Double
        var noiseFloor: Double
    }

    @MainActor static func runFingerprint() async {
        let env = ProcessInfo.processInfo.environment
        let url = URL(fileURLWithPath: env["AIWALLPAPER_WE_FINGERPRINT"]!)
        let out = URL(fileURLWithPath: env["AIWALLPAPER_WE_OUT"] ?? NSTemporaryDirectory())
        let cropBottom = Double(env["AIWALLPAPER_WE_CROP_BOTTOM"] ?? "0.04") ?? 0.04
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        do {
            let dur = try await CMTimeGetSeconds(AVURLAsset(url: url).load(.duration))
            let n = Int(min(30, dur) * 15)
            let validBig = (0..<(Frames.bw * Frames.bh)).map { $0 / Frames.bw < Int(Double(Frames.bh) * (1 - cropBottom)) }
            let f = try await Frames.extract(url: url, count: n, fps: 15, shiftMask: validBig)
            let fp = fingerprint(f, cropBottom: cropBottom)
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(fp).write(to: out.appendingPathComponent("fingerprint.json"))
            print(String(format: "指纹：覆盖率 %.0f%% · 集中度 %.0f%% · 整体浮动 %.2f%% 屏高 / 周期 %.1fs · 节奏 中位 %.1fs / %d 种 · 同步度 %.2f · 光变化 %.2f · 循环可见度 %.2f · 底噪 %.2f",
                         fp.coverage * 100, fp.concentration * 100, fp.floatRMSPercent, fp.floatPeriod, fp.rhythmMedianPeriod, fp.rhythmKinds,
                         fp.synchrony, fp.lightChange, fp.loopVisibility, fp.noiseFloor))
            exit(0)
        } catch { print("FAIL \(error)"); exit(1) }
    }

    static func fingerprint(_ f: Frames, cropBottom: Double) -> Fingerprint {
        let W = Frames.sw, H = Frames.sh, n = f.count
        let validRows = Int(Double(H) * (1 - cropBottom))
        let P = W * validRows
        // 运动图
        var m = [Double](repeating: 0, count: P)
        for i in 1..<n { for p in 0..<P { m[p] += Double(abs(Int(f.small[i][p]) - Int(f.small[i - 1][p]))) } }
        m = m.map { $0 / Double(n - 1) }
        let sorted = m.sorted()
        let noise = sorted[Int(Double(P) * 0.2)]                            // 最安静的 20% 像素 ≈ 压缩底噪
        let excess = m.map { max(0, $0 - noise) }
        let coverage = Double(m.filter { $0 > noise * 3 + 0.3 }.count) / Double(P)
        let total = excess.reduce(0, +)
        let top = excess.sorted(by: >).prefix(P / 10).reduce(0, +)
        let concentration = total > 0 ? top / total : 0
        // 整体浮动
        let dy = f.dy
        let rms = Metrics.std(dy) / Double(Frames.bh) * 100
        let floatPeriod = Metrics.period(dy, fps: 15)
        // 8×8 块
        let B = 8, bw = W / B, bh = validRows / B
        var series: [[Double]] = []
        var energies: [Double] = []
        for by in 0..<bh { for bx in 0..<bw {
            var s: [Double] = []
            for i in 0..<n {
                var acc = 0
                for y in 0..<B { for x in 0..<B { acc += Int(f.small[i][(by * B + y) * W + bx * B + x]) } }
                s.append(Double(acc) / Double(B * B))
            }
            var e = 0.0
            for y in 0..<B { for x in 0..<B { e += excess[(by * B + y) * W + bx * B + x] } }
            series.append(s); energies.append(e / Double(B * B))
        } }
        let movingIdx = energies.indices.filter { energies[$0] > 0.3 }
        // 节奏：运动块的主周期
        var periods: [Double] = []
        for k in movingIdx.prefix(400) { let p = Metrics.period(series[k], fps: 15); if p > 0 { periods.append(p) } }
        periods.sort()
        let medianP = periods.isEmpty ? 0 : periods[periods.count / 2]
        var kinds: [Double] = []
        for p in periods where !kinds.contains(where: { abs($0 - p) / $0 < 0.15 }) { kinds.append(p) }
        // 同步度：运动块亮度序列（去均值）两两相关的平均（抽样）
        func corr(_ a: [Double], _ b: [Double]) -> Double {
            let ma = a.reduce(0, +) / Double(a.count), mb = b.reduce(0, +) / Double(b.count)
            var sab = 0.0, saa = 0.0, sbb = 0.0
            for i in a.indices { let x = a[i] - ma, y = b[i] - mb; sab += x * y; saa += x * x; sbb += y * y }
            return sab / max((saa * sbb).squareRoot(), 1e-9)
        }
        var cs: [Double] = []
        let sample = Array(movingIdx.shuffled().prefix(80))
        for i in sample.indices { for j in (i + 1)..<sample.count { cs.append(abs(corr(series[sample[i]], series[sample[j]]))) } }
        let synchrony = cs.isEmpty ? 0 : cs.reduce(0, +) / Double(cs.count)
        // 光的变化：每块亮度序列先做 1 秒滑动平均（滤掉边缘抖动），再取时间标准差；取中位数
        var lights: [Double] = []
        for s in series {
            var sm = s
            for i in s.indices { let a = max(0, i - 7), b = min(s.count - 1, i + 7); sm[i] = s[a...b].reduce(0, +) / Double(b - a + 1) }
            lights.append(Metrics.std(sm))
        }
        lights.sort()
        let light = lights.isEmpty ? 0 : lights[lights.count / 2]
        // 循环可见度
        func frameDiff(_ i: Int, _ j: Int) -> Double {
            var s = 0
            for p in stride(from: 0, to: P, by: 7) { s += abs(Int(f.small[i][p]) - Int(f.small[j][p])) }
            return Double(s) / Double(P / 7)
        }
        var adj = 0.0
        for i in 1..<min(n, 60) { adj += frameDiff(i, i - 1) }
        adj /= Double(max(1, min(n, 60) - 1))
        var minLoop = Double.infinity
        for lag in 30..<min(n, 225) { minLoop = min(minLoop, frameDiff(0, lag)) }
        let loop = adj > 0 ? minLoop / adj : 0
        return Fingerprint(coverage: coverage, concentration: concentration, floatRMSPercent: rms, floatPeriod: floatPeriod,
                           rhythmMedianPeriod: medianP, rhythmKinds: kinds.count, synchrony: synchrony, lightChange: light,
                           loopVisibility: loop, noiseFloor: noise)
    }
}
