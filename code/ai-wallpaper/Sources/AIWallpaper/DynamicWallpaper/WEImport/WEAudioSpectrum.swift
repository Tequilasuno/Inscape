import Accelerate
import AVFoundation
import SpriteKit

// WE 音频频谱（g_AudioSpectrum16/32/64Left/Right、SceneScript 的 registerAudioBuffers）
// 来源：离线 = 一段音频文件按 30fps 预算好每帧的频谱（复刻对比用，录屏的音轨）；没有音频 = 全 0
// 频带：对数分布 30Hz–16kHz，幅度取 dB 后映射到 0–1，再按 WE 的手感做「快升慢降」平滑
// 着色器侧：每个分辨率一张 N×1 贴图（R = 左声道，G = 右声道），每帧刷新

final class WEAudioSpectrum {
    static let resolutions = [16, 32, 64]
    private(set) var frames: [Int: [[Float]]] = [:]       // 分辨率 → 每帧 [左 N, 右 N]（拼在一起 2N）
    private var textures: [Int: SKMutableTexture] = [:]
    let fps = 30.0
    /// 增益校准（复刻时和录屏的柱高对齐）
    var gain: Float = 1

    /// 当前帧的数值（脚本用）：分辨率 → (左, 右)
    private(set) var current: [Int: (left: [Float], right: [Float])] = [:]

    init() {
        for r in Self.resolutions { current[r] = (Array(repeating: 0, count: r), Array(repeating: 0, count: r)) }
    }

    func texture(resolution r: Int) -> SKTexture? {
        if let t = textures[r] { return t }
        let t = SKMutableTexture(size: CGSize(width: r, height: 1), pixelFormat: Int32(kCVPixelFormatType_32RGBA))
        t.filteringMode = .nearest
        textures[r] = t
        return t
    }

    /// 播放器每帧调用
    func update(time: Double) {
        for r in Self.resolutions {
            var left = [Float](repeating: 0, count: r), right = left
            if let seq = frames[r], !seq.isEmpty {
                let i = min(seq.count - 1, max(0, Int(time * fps)))
                left = Array(seq[i][0..<r]).map { min(1, $0 * gain) }
                right = Array(seq[i][r..<(2 * r)]).map { min(1, $0 * gain) }
            }
            current[r] = (left, right)
            guard let tex = textures[r] else { continue }
            tex.modifyPixelData { ptr, _ in
                guard let p = ptr?.assumingMemoryBound(to: UInt8.self) else { return }
                for k in 0..<r {
                    p[k * 4] = UInt8(max(0, min(255, left[k] * 255)))
                    p[k * 4 + 1] = UInt8(max(0, min(255, right[k] * 255)))
                    p[k * 4 + 2] = 0
                    p[k * 4 + 3] = 255
                }
            }
        }
    }

    // MARK: - 离线：音频文件 → 每帧频谱

    static func load(audioURL: URL, seconds: Double) -> WEAudioSpectrum? {
        guard let file = try? AVAudioFile(forReading: audioURL) else { return nil }
        let sr = file.processingFormat.sampleRate
        let channels = Int(file.processingFormat.channelCount)
        let total = AVAudioFrameCount(min(Double(file.length), seconds * sr))
        guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: total),
              (try? file.read(into: buf, frameCount: total)) != nil, let data = buf.floatChannelData else { return nil }
        let n = Int(buf.frameLength)
        let L = Array(UnsafeBufferPointer(start: data[0], count: n))
        let R = channels > 1 ? Array(UnsafeBufferPointer(start: data[1], count: n)) : L
        let s = WEAudioSpectrum()
        let fft = 2048, log2n = vDSP_Length(11)
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(setup) }
        var window = [Float](repeating: 0, count: fft)
        vDSP_hann_window(&window, vDSP_Length(fft), Int32(vDSP_HANN_NORM))
        let frameCount = Int(Double(n) / sr * s.fps)

        func magnitudes(_ x: [Float], at center: Int) -> [Float] {
            var seg = [Float](repeating: 0, count: fft)
            let start = center - fft / 2
            for i in 0..<fft { let j = start + i; seg[i] = (j >= 0 && j < x.count ? x[j] : 0) * window[i] }
            var re = [Float](repeating: 0, count: fft / 2), im = re
            var mags = [Float](repeating: 0, count: fft / 2)
            re.withUnsafeMutableBufferPointer { rp in
                im.withUnsafeMutableBufferPointer { ip in
                    var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    seg.withUnsafeBufferPointer { sp in
                        sp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fft / 2) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(fft / 2)) }
                    }
                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(fft / 2))
                }
            }
            return mags
        }
        func bands(_ mags: [Float], _ count: Int) -> [Float] {
            let lo = 30.0, hi = 16000.0
            return (0..<count).map { b in
                let f0 = lo * pow(hi / lo, Double(b) / Double(count)), f1 = lo * pow(hi / lo, Double(b + 1) / Double(count))
                let i0 = max(1, Int(f0 / sr * Double(fft))), i1 = max(i0 + 1, Int(f1 / sr * Double(fft)))
                var m: Float = 0
                for i in i0..<min(i1, mags.count) { m = max(m, mags[i]) }
                let db = 20 * log10(max(m / Float(fft / 4), 1e-6))
                return max(0, min(1, (db + 60) / 60))                 // −60dB → 0，0dB → 1
            }
        }
        var smooth: [Int: [Float]] = [:]
        for r in resolutions { s.frames[r] = []; smooth[r] = [Float](repeating: 0, count: 2 * r) }
        for k in 0..<frameCount {
            let center = Int(Double(k) / s.fps * sr)
            let ml = magnitudes(L, at: center), mr = magnitudes(R, at: center)
            for r in resolutions {
                let target = bands(ml, r) + bands(mr, r)
                var cur = smooth[r]!
                for i in 0..<cur.count { cur[i] = target[i] > cur[i] ? target[i] : cur[i] + (target[i] - cur[i]) * 0.35 }
                smooth[r] = cur
                s.frames[r]!.append(cur)
            }
        }
        return s
    }
}
