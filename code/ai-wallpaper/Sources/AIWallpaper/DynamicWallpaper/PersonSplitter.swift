import AppKit
import CoreImage
import CryptoKit
import Vision

// 人物分层（引导流程 layers 步骤，规格 §4.4、§9.2）
// 原图 → 人物遮罩（Vision 前景实例；用户刷过则用用户的）→ 裁切透明人物 + 补洞背景 + 骨骼链（Vision 姿态，校验落在人物身上）
// 实测（2026-11-19，5 张动漫图）：前景实例分割在动漫人物上可靠（均只出 1 个实例）；人像分割（VNGeneratePersonSegmentation）
// 在动漫上基本失效（覆盖 0.0–0.5%）；姿态在全身图可用、半身图找不到 root，且可能落在背景里的其他人形上 → 必须校验
// 产物按「原图哈希 + 遮罩哈希」缓存到 Application Support/AIWallpaper/LabPerson/

enum PersonSplitter {

    enum SplitError: LocalizedError {
        case imageLoadFailed, noSubject, renderFailed
        var errorDescription: String? {
            switch self {
            case .imageLoadFailed: return "图片读取失败"
            case .noSubject: return "没找到可以单独拆出来的人物"
            case .renderFailed: return "人物图层导出失败"
            }
        }
    }

    private static let workWidth = 768

    /// - Parameter editedMask: 用户在「不太对，我刷一下」里改过的遮罩（RegionMask 网格）；nil = 用 Vision 自动分割
    static func split(imagePath: String, editedMask: RegionMask? = nil) async throws -> PersonLayer {
        try await Task.detached(priority: .userInitiated) {
            try splitSync(imagePath: imagePath, editedMask: editedMask)
        }.value
    }

    private static func splitSync(imagePath: String, editedMask: RegionMask?) throws -> PersonLayer {
        guard let ns = NSImage(contentsOfFile: imagePath),
              let cg = ns.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw SplitError.imageLoadFailed }
        let workHeight = max(Int(Double(workWidth) * Double(cg.height) / Double(cg.width)), 8)
        let ciContext = CIContext()
        let handler = VNImageRequestHandler(cgImage: cg)

        // 1) 遮罩（工作分辨率，行 0 = 顶）
        var work = [UInt8](repeating: 0, count: workWidth * workHeight)
        var confidence = 0.9
        if let edited = editedMask, let maskCG = edited.cgImage() {
            guard let ctx = CGContext(data: &work, width: workWidth, height: workHeight, bitsPerComponent: 8, bytesPerRow: workWidth,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
                throw SplitError.renderFailed
            }
            ctx.interpolationQuality = .high
            ctx.draw(maskCG, in: CGRect(x: 0, y: 0, width: workWidth, height: workHeight))
        } else {
            let request = VNGenerateForegroundInstanceMaskRequest()
            try handler.perform([request])
            guard let obs = request.results?.first, !obs.allInstances.isEmpty else { throw SplitError.noSubject }
            // 多个实例时取面积最大的那个
            var best: (IndexSet, Int)?
            for inst in obs.allInstances {
                let one = IndexSet(integer: inst)
                guard let buf = try? obs.generateScaledMaskForImage(forInstances: one, from: handler) else { continue }
                let pixels = render(buf, ciContext: ciContext, workHeight: workHeight)
                let area = pixels.reduce(0) { $0 + ($1 > 127 ? 1 : 0) }
                if area > (best?.1 ?? 0) { best = (one, area); work = pixels }
            }
            guard best != nil else { throw SplitError.noSubject }
            let coverage = Double(best!.1) / Double(workWidth * workHeight)
            confidence = (coverage > 0.003 && coverage < 0.6) ? 0.75 : 0.45
        }
        let coverage = Double(work.reduce(0) { $0 + ($1 > 127 ? 1 : 0) }) / Double(workWidth * workHeight)
        guard coverage > 0.002 else { throw SplitError.noSubject }

        // 2) 遮罩存为 RegionMask 网格（选区检查 / 再编辑用）
        let grid = RegionMask(aspect: CGFloat(cg.width) / CGFloat(cg.height))
        if let workCG = RegionMask.grayImage(work, width: workWidth, height: workHeight),
           let gridPixels = RegionMask.grayPixels(workCG, width: grid.width, height: grid.height) {
            grid.setPixels(gridPixels.map { $0 > 127 ? 255 : 0 })
        }
        guard let box = grid.boundingBox(), let maskPNG = grid.pngData() else { throw SplitError.noSubject }

        // 3) 输出目录（原图哈希 + 遮罩哈希，同输入不重复计算）
        let imageHash = LabAnalyzer.hash(ofFile: imagePath) ?? UUID().uuidString
        let maskHash = SHA256.hash(data: Data(work)).prefix(6).map { String(format: "%02x", $0) }.joined()
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIWallpaper/LabPerson/\(imageHash.prefix(16))-\(maskHash)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let cutoutURL = dir.appendingPathComponent("person.png")
        let backgroundURL = dir.appendingPathComponent("background.png")

        // 4) 裁切范围：包围盒外扩（留给呼吸摆动与投影的边距）
        let pad = 0.03
        let rect = CGRect(x: max(0, box.minX - pad), y: max(0, box.minY - pad),
                          width: min(1, box.maxX + pad) - max(0, box.minX - pad),
                          height: min(1, box.maxY + pad) - max(0, box.minY - pad))

        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        if !FileManager.default.fileExists(atPath: cutoutURL.path) {
            let original = CIImage(cgImage: cg)
            let W = original.extent.width, H = original.extent.height
            let workCI = LayerSplitter.grayImage(from: work, width: workWidth, height: workHeight)
            let maskFull = workCI
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 0.6])
                .cropped(to: workCI.extent)
                .transformed(by: CGAffineTransform(scaleX: W / CGFloat(workWidth), y: H / CGFloat(workHeight)))
            guard let blended = CIFilter(name: "CIBlendWithMask", parameters: [
                kCIInputImageKey: original,
                kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: original.extent),
                kCIInputMaskImageKey: maskFull,
            ])?.outputImage else { throw SplitError.renderFailed }
            // CI 坐标原点在左下：裁切框 y 要翻转
            let ciCrop = CGRect(x: rect.minX * W, y: (1 - rect.maxY) * H, width: rect.width * W, height: rect.height * H).integral
            let cropped = blended.cropped(to: ciCrop).transformed(by: CGAffineTransform(translationX: -ciCrop.minX, y: -ciCrop.minY))
            try ciContext.writePNGRepresentation(of: cropped, to: cutoutURL, format: .RGBA8, colorSpace: srgb)
            // 只补「人物 + 运动余量」：人物层盖在原位，补出来的部分只在视差错位 / 呼吸摆动时露出（最大约画面宽 0.55%）
            // 外扩 1.5%（LayerSplitter 默认）会在人物周围留一圈平滑的「光晕」（2026-11-19 自测截图）
            try LayerSplitter.renderInpaintedBackground(original: original, subjectWork: workCI, workWidth: workWidth,
                                                        workHeight: workHeight, ciContext: ciContext, to: backgroundURL,
                                                        holeDilation: 0.005)
        }

        var layer = PersonLayer(cutoutPath: cutoutURL.path, rect: NormRect(rect), maskPNG: maskPNG,
                                filledBackgroundPath: backgroundURL.path, maskConfidence: confidence)
        if let chain = visionRig(handler: handler, mask: grid) {
            layer.rig = chain
            layer.rigSource = .vision
        }
        return layer
    }

    private static func render(_ buffer: CVPixelBuffer, ciContext: CIContext, workHeight: Int) -> [UInt8] {
        let ci = CIImage(cvPixelBuffer: buffer)
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: CGFloat(workWidth) / ci.extent.width,
                                                          y: CGFloat(workHeight) / ci.extent.height))
        var out = [UInt8](repeating: 0, count: workWidth * workHeight)
        ciContext.render(scaled, toBitmap: &out, rowBytes: workWidth, bounds: CGRect(x: 0, y: 0, width: workWidth, height: workHeight),
                         format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
        return out
    }

    /// Vision 姿态 → 骨骼链（腰 → 胸口 → 下巴 → 头顶）。root / neck / nose 都要可信且落在人物遮罩上，否则返回 nil（走用户点 4 个点）
    static func visionRig(handler: VNImageRequestHandler, mask: RegionMask) -> [NormPoint]? {
        let request = VNDetectHumanBodyPoseRequest()
        try? handler.perform([request])
        guard let obs = request.results?.first,
              let points = try? obs.recognizedPoints(.all),
              let root = points[.root], let neck = points[.neck], let nose = points[.nose],
              [root, neck, nose].allSatisfy({ $0.confidence > 0.3 }) else { return nil }
        func p(_ r: VNRecognizedPoint) -> CGPoint { CGPoint(x: r.location.x, y: 1 - r.location.y) }   // Vision 原点左下
        let waist = p(root), chin = p(neck), face = p(nose)
        for pt in [waist, chin, face] where mask.distanceToRegion(from: pt) > 0.02 { return nil }       // 落在别的人形上
        let chest = CGPoint(x: waist.x + (chin.x - waist.x) * 0.55, y: waist.y + (chin.y - waist.y) * 0.55)
        let top = CGPoint(x: face.x + (face.x - chin.x) * 0.9, y: face.y + (face.y - chin.y) * 0.9)
        return [waist, chest, chin, top].map { NormPoint(x: $0.x, y: $0.y) }
    }
}
