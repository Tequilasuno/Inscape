import Accelerate
import AppKit
import CoreML

// 端上超分（Real-ESRGAN anime_6B，4×）：保底机制，无界面。
// 模型加载顺序：.app 内预编译 mlmodelc（make-app.sh 用 coremlc 产出）→
//              Application Support 缓存的运行时编译产物 → 开发路径 .mlpackage 现场编译。
// 关闭开关：defaults write local.aiwallpaper.uishell autoUpscale -bool false
enum UpscaleService {

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: "autoUpscale") == nil
            || UserDefaults.standard.bool(forKey: "autoUpscale")
    }

    private static var cachedModel: MLModel?

    private static func loadModel() -> MLModel? {
        if let cachedModel { return cachedModel }
        let config = MLModelConfiguration()
        // 弹性输入尺寸 + ANE 会对每个新尺寸做特化编译（每张几十秒），GPU 对动态尺寸友好
        config.computeUnits = .cpuAndGPU
        guard let url = compiledModelURL() else { return nil }
        cachedModel = try? MLModel(contentsOf: url, configuration: config)
        return cachedModel
    }

    private static func compiledModelURL() -> URL? {
        if let bundled = Bundle.main.url(forResource: "RealESRGAN-anime6B", withExtension: "mlmodelc") {
            return bundled
        }
        let cache = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIWallpaper/RealESRGAN-anime6B.mlmodelc")
        if FileManager.default.fileExists(atPath: cache.path) { return cache }
        // 开发态（swift run）：从仓库 Models/ 现场编译并缓存
        let dev = URL(fileURLWithPath: #filePath)          // …/Sources/AIWallpaper/Services/UpscaleService.swift
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Models/RealESRGAN-anime6B.mlpackage")
        guard FileManager.default.fileExists(atPath: dev.path),
              let compiled = try? MLModel.compileModel(at: dev) else { return nil }
        try? FileManager.default.moveItem(at: compiled, to: cache)
        return FileManager.default.fileExists(atPath: cache.path) ? cache : compiled
    }

    static var isAvailable: Bool { loadModel() != nil }

    /// 4× 超分（同步重活，只在后台低优先级队列调用）
    static func upscale4x(_ image: CGImage) -> CGImage? {
        guard let model = loadModel() else { print("⤫ 超分：模型加载失败"); return nil }
        guard let input = try? multiArray(from: image) else { print("⤫ 超分：输入转换失败"); return nil }
        do {
            let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": input]))
            guard let name = out.featureNames.first,
                  let arr = out.featureValue(for: name)?.multiArrayValue else {
                print("⤫ 超分：输出为空"); return nil
            }
            return cgImage(from: arr)
        } catch {
            print("⤫ 超分推理失败: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - CGImage ↔ MLMultiArray（vDSP 转换，debug 构建也够快）

    private static func multiArray(from cg: CGImage) throws -> MLMultiArray {
        let w = cg.width, h = cg.height, n = w * h
        var rgba = [UInt8](repeating: 0, count: n * 4)
        let ctx = CGContext(data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        let arr = try MLMultiArray(shape: [1, 3, NSNumber(value: h), NSNumber(value: w)], dataType: .float32)
        let dst = arr.dataPointer.bindMemory(to: Float32.self, capacity: 3 * n)
        rgba.withUnsafeBufferPointer { src in
            for c in 0..<3 {
                vDSP_vfltu8(src.baseAddress! + c, 4, dst + c * n, 1, vDSP_Length(n))
            }
        }
        var scale = Float(1.0 / 255.0)
        vDSP_vsmul(dst, 1, &scale, dst, 1, vDSP_Length(3 * n))
        return arr
    }

    private static func cgImage(from arr: MLMultiArray) -> CGImage? {
        guard arr.shape.count == 4 else { print("⤫ 超分：输出形状异常 \(arr.shape)"); return nil }
        let h = arr.shape[2].intValue, w = arr.shape[3].intValue, n = w * h

        // 后段处理（clip → ×255 → 交织 RGBA → CGImage），src 需在调用期间有效
        func render(_ src: UnsafeMutablePointer<Float32>) -> CGImage? {
            var lo = Float(0), hi = Float(1)
            vDSP_vclip(src, 1, &lo, &hi, src, 1, vDSP_Length(3 * n))
            var scale = Float(255)
            vDSP_vsmul(src, 1, &scale, src, 1, vDSP_Length(3 * n))
            var rgba = [UInt8](repeating: 255, count: n * 4)
            rgba.withUnsafeMutableBufferPointer { dst in
                for c in 0..<3 {
                    vDSP_vfixru8(src + c * n, 1, dst.baseAddress! + c, 4, vDSP_Length(n))
                }
            }
            guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
            return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                           space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }

        // fp16 模型经 GPU 路径可能直接返回 float16，多数走 float32——两者都收
        switch arr.dataType {
        case .float32:
            return render(arr.dataPointer.bindMemory(to: Float32.self, capacity: 3 * n))
        case .float16:
            var f32 = [Float32](repeating: 0, count: 3 * n)
            var input = vImage_Buffer(data: arr.dataPointer, height: 1,
                                      width: vImagePixelCount(3 * n), rowBytes: 3 * n * 2)
            return f32.withUnsafeMutableBufferPointer { buf -> CGImage? in
                var output = vImage_Buffer(data: buf.baseAddress!, height: 1,
                                           width: vImagePixelCount(3 * n), rowBytes: 3 * n * 4)
                _ = vImageConvert_Planar16FtoPlanarF(&input, &output, 0)
                return render(buf.baseAddress!)
            }
        default:
            print("⤫ 超分：不支持的输出类型 \(arr.dataType.rawValue)")
            return nil
        }
    }
}
