import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

// 分辨率三档管线（原图只读，产物为优化副本）：
//   压缩档 >3840 长边 → 降采样 3840 + HEIC 副本（显存/加载收益）
//   原样档 2560–3840 → 不处理
//   超分档 <2560 → 待 Real-ESRGAN 端上模型接入（第二步），当前原样显示
// 阈值依据：2021–2026 MacBook 原生分辨率带 2560–3456 × 视差过扫描 1.12 ≈ 3870
enum ResolutionOptimizer {

    static let compressThreshold: CGFloat = 3840
    static let upscaleThreshold: CGFloat = 2560

    enum Tier { case compress, asIs, upscale }

    private static var dir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIWallpaper/Optimized")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func copyURL(for id: UUID) -> URL {
        dir.appendingPathComponent("\(id.uuidString).heic")
    }

    /// 只读文件头拿像素尺寸，不解码整图
    static func pixelSize(of path: String) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? CGFloat,
              let h = props[kCGImagePropertyPixelHeight] as? CGFloat else { return nil }
        return CGSize(width: w, height: h)
    }

    static func tier(of path: String) -> Tier {
        guard let size = pixelSize(of: path) else { return .asIs }
        let longEdge = max(size.width, size.height)
        if longEdge > compressThreshold { return .compress }
        if longEdge < upscaleThreshold { return .upscale }
        return .asIs
    }

    /// 显示路径：有优化副本用副本，否则原图
    static func displayPath(id: UUID, originalPath: String) -> String {
        let copy = copyURL(for: id)
        return FileManager.default.fileExists(atPath: copy.path) ? copy.path : originalPath
    }

    /// 压缩档处理：降采样到 3840 长边并写 HEIC 副本；已有副本直接返回
    static func compressIfNeeded(id: UUID, originalPath: String) -> String? {
        let copy = copyURL(for: id)
        if FileManager.default.fileExists(atPath: copy.path) { return copy.path }
        guard tier(of: originalPath) == .compress,
              let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: originalPath) as CFURL, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: compressThreshold,
        ]
        guard let scaled = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              writeHEIC(scaled, to: copy) else { return nil }
        return copy.path
    }

    /// 超分档处理（同步重活，后台低优先级调用）：Real-ESRGAN 4× → 超出 3840 再降 → HEIC 副本 + 知情 note。
    /// 电池避让由调用方把关。
    static func upscaleIfNeeded(id: UUID, originalPath: String) -> String? {
        let copy = copyURL(for: id)
        if FileManager.default.fileExists(atPath: copy.path) { return copy.path }
        guard tier(of: originalPath) == .upscale, UpscaleService.isEnabled else {
            print("⤫ 超分跳过（档位/开关）: \((originalPath as NSString).lastPathComponent)")
            return nil
        }
        guard let image = NSImage(contentsOfFile: originalPath),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            print("⤫ 超分图片读取失败: \((originalPath as NSString).lastPathComponent)")
            return nil
        }
        print("▶ 超分开始 \(cg.width)×\(cg.height): \((originalPath as NSString).lastPathComponent)")
        guard let upscaled = UpscaleService.upscale4x(cg) else { return nil }

        // 串联压缩档：4× 输出超过 3840 长边则降回上限
        var final = upscaled
        let longEdge = CGFloat(max(upscaled.width, upscaled.height))
        if longEdge > compressThreshold, let down = downscale(upscaled, maxSide: compressThreshold) {
            final = down
        }
        guard writeHEIC(final, to: copy) else { return nil }
        let note = "\(cg.width)×\(cg.height) → \(final.width)×\(final.height)"
        try? note.write(to: noteURL(for: id), atomically: true, encoding: .utf8)
        return copy.path
    }

    /// 知情文字（"686×386 → 2744×1544"），仅超分过的图有
    static func upscaleNote(for id: UUID) -> String? {
        try? String(contentsOf: noteURL(for: id), encoding: .utf8)
    }

    private static func noteURL(for id: UUID) -> URL {
        dir.appendingPathComponent("\(id.uuidString).note.txt")
    }

    private static func writeHEIC(_ image: CGImage, to url: URL) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }

    private static func downscale(_ image: CGImage, maxSide: CGFloat) -> CGImage? {
        let scale = maxSide / CGFloat(max(image.width, image.height))
        let w = Int(CGFloat(image.width) * scale), h = Int(CGFloat(image.height) * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    /// 清理孤儿副本（原图已从库中删除的）
    static func prune(validIDs: Set<UUID>) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for file in files {
            let name = file.deletingPathExtension().lastPathComponent
            if let id = UUID(uuidString: name), !validIDs.contains(id) {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}
