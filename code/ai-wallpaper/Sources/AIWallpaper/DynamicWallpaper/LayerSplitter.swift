import AppKit
import CoreImage
import simd
import Vision

// AI 拆层助手：一张图 → 背景层 + 按人体部位切分的图层（带自动骨骼链）
// 流程：Vision 主体分割 → 姿态关键点 → 像素按最近骨骼段归属部位 → 遮罩膨胀留重叠（回避 inpaint）
// → 部位 PNG 导出（与原图同画布，天然对齐多图层假设）→ 每部位生成骨骼链初始标点

struct SplitPart {
    let name: String
    let imagePath: String
    let bones: [PuppetBone]
}

struct SplitOutcome {
    let baseImagePath: String   // 背景层 = 主体擦除 + pull-push 填充后的图（v1 端上算法，LaMa/云端留升级口）
    let parts: [SplitPart]
}

enum LayerSplitterError: LocalizedError {
    case imageLoadFailed
    case noSubject
    case noPose
    case renderFailed

    var errorDescription: String? {
        switch self {
        case .imageLoadFailed: return "图片加载失败"
        case .noSubject: return "未检测到前景主体"
        case .noPose: return "未检测到人体姿态（非人物图可先手动拆层）"
        case .renderFailed: return "图层渲染导出失败"
        }
    }
}

enum LayerSplitter {

    /// 后台执行整条拆层流水线
    static func split(imagePath: String) async throws -> SplitOutcome {
        try await Task.detached(priority: .userInitiated) {
            try splitSync(imagePath: imagePath)
        }.value
    }

    /// 无姿态两层模式（模板域3 单物品）：主体/背景两层，跳过姿态与骨骼
    static func splitTwoLayer(imagePath: String) async throws -> SplitOutcome {
        try await Task.detached(priority: .userInitiated) {
            try splitTwoLayerSync(imagePath: imagePath)
        }.value
    }

    private static func splitTwoLayerSync(imagePath: String) throws -> SplitOutcome {
        guard let nsImage = NSImage(contentsOfFile: imagePath) else { throw LayerSplitterError.imageLoadFailed }
        var rect = CGRect(origin: .zero, size: nsImage.size)
        guard let cgImage = nsImage.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
            throw LayerSplitterError.imageLoadFailed
        }
        let handler = VNImageRequestHandler(cgImage: cgImage)
        let foreground = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([foreground])
        guard let maskObservation = foreground.results?.first else { throw LayerSplitterError.noSubject }
        let maskBuffer = try maskObservation.generateScaledMaskForImage(
            forInstances: maskObservation.allInstances, from: handler)
        let subjectMask = CIImage(cvPixelBuffer: maskBuffer)

        let workWidth = 768
        let workHeight = max(Int(Double(workWidth) * Double(cgImage.height) / Double(cgImage.width)), 8)
        let ciContext = CIContext()
        var subjectPixels = [UInt8](repeating: 0, count: workWidth * workHeight)
        let scaled = subjectMask.transformed(by: CGAffineTransform(
            scaleX: CGFloat(workWidth) / subjectMask.extent.width,
            y: CGFloat(workHeight) / subjectMask.extent.height))
        ciContext.render(scaled, toBitmap: &subjectPixels, rowBytes: workWidth,
                         bounds: CGRect(x: 0, y: 0, width: workWidth, height: workHeight),
                         format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
        guard subjectPixels.contains(where: { $0 > 127 }) else { throw LayerSplitterError.noSubject }

        let exportDir = exportDirectory()
        let originalCI = CIImage(cgImage: cgImage)
        let clearBackground = CIImage(color: .clear).cropped(to: originalCI.extent)
        let subjectWorkCI = grayImage(from: subjectPixels, width: workWidth, height: workHeight)
        let maskFull = subjectWorkCI.transformed(by: CGAffineTransform(
            scaleX: originalCI.extent.width / CGFloat(workWidth),
            y: originalCI.extent.height / CGFloat(workHeight)))
        guard let blend = CIFilter(name: "CIBlendWithMask", parameters: [
            kCIInputImageKey: originalCI,
            kCIInputBackgroundImageKey: clearBackground,
            kCIInputMaskImageKey: maskFull,
        ])?.outputImage?.cropped(to: originalCI.extent) else { throw LayerSplitterError.renderFailed }

        let subjectURL = exportDir.appendingPathComponent("主体.png")
        try ciContext.writePNGRepresentation(of: blend, to: subjectURL, format: .RGBA8,
                                             colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        let backgroundURL = exportDir.appendingPathComponent("背景.png")
        try renderInpaintedBackground(original: originalCI, subjectWork: subjectWorkCI,
                                      workWidth: workWidth, workHeight: workHeight,
                                      ciContext: ciContext, to: backgroundURL)
        return SplitOutcome(baseImagePath: backgroundURL.path,
                            parts: [SplitPart(name: "主体", imagePath: subjectURL.path, bones: [])])
    }

    // MARK: - 流水线

    private static func splitSync(imagePath: String) throws -> SplitOutcome {
        guard let nsImage = NSImage(contentsOfFile: imagePath) else { throw LayerSplitterError.imageLoadFailed }
        var rect = CGRect(origin: .zero, size: nsImage.size)
        guard let cgImage = nsImage.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
            throw LayerSplitterError.imageLoadFailed
        }
        let handler = VNImageRequestHandler(cgImage: cgImage)

        // 1) 主体分割
        let foreground = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([foreground])
        guard let maskObservation = foreground.results?.first else { throw LayerSplitterError.noSubject }
        let maskBuffer = try maskObservation.generateScaledMaskForImage(
            forInstances: maskObservation.allInstances, from: handler)
        let subjectMask = CIImage(cvPixelBuffer: maskBuffer)

        // 2) 姿态关键点
        let poseRequest = VNDetectHumanBodyPoseRequest()
        try handler.perform([poseRequest])
        guard let pose = poseRequest.results?.first else { throw LayerSplitterError.noPose }
        let parts = partDefinitions(from: pose)
        guard !parts.isEmpty else { throw LayerSplitterError.noPose }

        // 3) 工作分辨率下做像素归属
        let fullWidth = cgImage.width, fullHeight = cgImage.height
        let workWidth = 768
        let workHeight = max(Int(Double(workWidth) * Double(fullHeight) / Double(fullWidth)), 8)
        let aspect = Double(fullWidth) / Double(fullHeight)

        let ciContext = CIContext()
        let grayColorSpace = CGColorSpaceCreateDeviceGray()
        var subjectPixels = [UInt8](repeating: 0, count: workWidth * workHeight)
        let scaleX = CGFloat(workWidth) / subjectMask.extent.width
        let scaleY = CGFloat(workHeight) / subjectMask.extent.height
        let scaledMask = subjectMask.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
        ciContext.render(scaledMask, toBitmap: &subjectPixels, rowBytes: workWidth,
                         bounds: CGRect(x: 0, y: 0, width: workWidth, height: workHeight),
                         format: .L8, colorSpace: grayColorSpace)

        var partPixels = parts.map { _ in [UInt8](repeating: 0, count: workWidth * workHeight) }
        var subjectCount = 0

        for y in 0..<workHeight {
            // CIContext render(toBitmap:) 行序为图像自下而上（CI 坐标系），归一化 y 直接对应
            let normalizedY = (Double(y) + 0.5) / Double(workHeight)
            for x in 0..<workWidth {
                guard subjectPixels[y * workWidth + x] > 127 else { continue }
                subjectCount += 1
                let normalizedX = (Double(x) + 0.5) / Double(workWidth)
                let point = SIMD2<Double>(normalizedX * aspect, normalizedY)
                var best = 0
                var bestDistance = Double.greatestFiniteMagnitude
                for (index, part) in parts.enumerated() {
                    for segment in part.segments {
                        let a = SIMD2<Double>(segment.0.x * aspect, segment.0.y)
                        let b = SIMD2<Double>(segment.1.x * aspect, segment.1.y)
                        let d = distanceToSegment(point, a, b)
                        if d < bestDistance { bestDistance = d; best = index }
                    }
                }
                partPixels[best][y * workWidth + x] = 255
            }
        }
        guard subjectCount > 0 else { throw LayerSplitterError.noSubject }

        // 4) 导出：膨胀留重叠 → 限制在主体内 → 放大回原分辨率 → 按遮罩合成部位图层
        let exportDir = exportDirectory()
        let originalCI = CIImage(cgImage: cgImage)
        let clearBackground = CIImage(color: .clear).cropped(to: originalCI.extent)
        let subjectWorkCI = grayImage(from: subjectPixels, width: workWidth, height: workHeight)
        let overlapRadius = Double(workWidth) * 0.02   // 拆缝重叠 ~2%（回避 inpaint 的关键）

        var results: [SplitPart] = []
        for (index, part) in parts.enumerated() {
            // 过小的部位（被遮挡/未检出）跳过
            let count = partPixels[index].lazy.filter { $0 > 0 }.count
            guard Double(count) > Double(subjectCount) * 0.01 else { continue }

            guard let partWorkCI = dilate(grayImage(from: partPixels[index], width: workWidth, height: workHeight),
                                          radius: overlapRadius, clampTo: subjectWorkCI) else { continue }
            let upscale = CGAffineTransform(scaleX: originalCI.extent.width / CGFloat(workWidth),
                                            y: originalCI.extent.height / CGFloat(workHeight))
            let maskFull = partWorkCI.transformed(by: upscale)

            guard let blend = CIFilter(name: "CIBlendWithMask", parameters: [
                kCIInputImageKey: originalCI,
                kCIInputBackgroundImageKey: clearBackground,
                kCIInputMaskImageKey: maskFull,
            ])?.outputImage?.cropped(to: originalCI.extent) else { throw LayerSplitterError.renderFailed }

            let url = exportDir.appendingPathComponent("\(part.name).png")
            try ciContext.writePNGRepresentation(of: blend, to: url, format: .RGBA8,
                                                 colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            results.append(SplitPart(name: part.name, imagePath: url.path, bones: part.bones))
        }

        // 5) 背景层：擦除主体 + pull-push 多尺度填充（inpainting v1）
        let backgroundURL = exportDir.appendingPathComponent("背景.png")
        try renderInpaintedBackground(original: originalCI, subjectWork: subjectWorkCI,
                                      workWidth: workWidth, workHeight: workHeight,
                                      ciContext: ciContext, to: backgroundURL)

        return SplitOutcome(baseImagePath: backgroundURL.path, parts: results)
    }

    // MARK: - 背景补全（pull-push 多尺度填充）

    /// 人物分层（PersonSplitter）复用：主体擦除 + pull-push 补洞
    /// - Parameter holeDilation: 洞相对主体外扩（占工作宽度比例）。外扩越大，填充区越大、越容易露出「光晕」
    static func renderInpaintedBackground(original: CIImage, subjectWork: CIImage,
                                                  workWidth: Int, workHeight: Int,
                                                  ciContext: CIContext, to url: URL, holeDilation: Double = 0.015) throws {
        let workRect = CGRect(x: 0, y: 0, width: workWidth, height: workHeight)
        let grayColorSpace = CGColorSpaceCreateDeviceGray()
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

        // 洞 = 主体遮罩略膨胀（避免主体边缘颜色渗进填充）
        guard let holeCI = CIFilter(name: "CIMorphologyMaximum", parameters: [
            kCIInputImageKey: subjectWork,
            kCIInputRadiusKey: Double(workWidth) * holeDilation,
        ])?.outputImage?.cropped(to: workRect) else { throw LayerSplitterError.renderFailed }

        var holeBytes = [UInt8](repeating: 0, count: workWidth * workHeight)
        ciContext.render(holeCI, toBitmap: &holeBytes, rowBytes: workWidth,
                         bounds: workRect, format: .L8, colorSpace: grayColorSpace)

        // 工作分辨率原图像素
        let scaleDown = CGAffineTransform(scaleX: CGFloat(workWidth) / original.extent.width,
                                          y: CGFloat(workHeight) / original.extent.height)
        var rgba = [UInt8](repeating: 0, count: workWidth * workHeight * 4)
        ciContext.render(original.transformed(by: scaleDown), toBitmap: &rgba, rowBytes: workWidth * 4,
                         bounds: workRect, format: .RGBA8, colorSpace: srgb)

        // pull-push 填洞
        var colors = [SIMD3<Float>](repeating: .zero, count: workWidth * workHeight)
        var weights = [Float](repeating: 0, count: workWidth * workHeight)
        for i in 0..<(workWidth * workHeight) {
            colors[i] = SIMD3<Float>(Float(rgba[i * 4]), Float(rgba[i * 4 + 1]), Float(rgba[i * 4 + 2])) / 255
            weights[i] = holeBytes[i] > 127 ? 0 : 1
        }
        let filled = pullPush(colors: colors, weights: weights, width: workWidth, height: workHeight)
        for i in 0..<(workWidth * workHeight) where weights[i] < 0.5 {
            rgba[i * 4] = UInt8(max(0, min(255, filled[i].x * 255)))
            rgba[i * 4 + 1] = UInt8(max(0, min(255, filled[i].y * 255)))
            rgba[i * 4 + 2] = UInt8(max(0, min(255, filled[i].z * 255)))
            rgba[i * 4 + 3] = 255
        }

        guard let fillContext = CGContext(data: &rgba, width: workWidth, height: workHeight,
                                          bitsPerComponent: 8, bytesPerRow: workWidth * 4,
                                          space: srgb,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let fillCG = fillContext.makeImage() else { throw LayerSplitterError.renderFailed }

        // 合成回原分辨率：洞内用填充（软边过渡），洞外保留原图原始锐度
        let scaleUp = CGAffineTransform(scaleX: original.extent.width / CGFloat(workWidth),
                                        y: original.extent.height / CGFloat(workHeight))
        let fillFull = CIImage(cgImage: fillCG).transformed(by: scaleUp)
        let softMask = holeCI
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 3.0])
            .cropped(to: workRect)
            .transformed(by: scaleUp)
        guard let background = CIFilter(name: "CIBlendWithMask", parameters: [
            kCIInputImageKey: fillFull,
            kCIInputBackgroundImageKey: original,
            kCIInputMaskImageKey: softMask,
        ])?.outputImage?.cropped(to: original.extent) else { throw LayerSplitterError.renderFailed }

        try ciContext.writePNGRepresentation(of: background, to: url, format: .RGBA8, colorSpace: srgb)
    }

    /// 多尺度 pull-push 填充：向下按有效权重聚合，向上只填无效像素（经典空洞填充，全 CPU 秒级）
    private static func pullPush(colors: [SIMD3<Float>], weights: [Float], width: Int, height: Int) -> [SIMD3<Float>] {
        if width <= 1 && height <= 1 { return colors }
        if !weights.contains(where: { $0 < 0.5 }) { return colors }

        let coarseWidth = max((width + 1) / 2, 1)
        let coarseHeight = max((height + 1) / 2, 1)
        var coarseColors = [SIMD3<Float>](repeating: .zero, count: coarseWidth * coarseHeight)
        var coarseWeights = [Float](repeating: 0, count: coarseWidth * coarseHeight)

        for cy in 0..<coarseHeight {
            for cx in 0..<coarseWidth {
                var acc = SIMD3<Float>.zero
                var wsum: Float = 0
                for dy in 0..<2 {
                    for dx in 0..<2 {
                        let x = cx * 2 + dx, y = cy * 2 + dy
                        guard x < width, y < height else { continue }
                        let i = y * width + x
                        acc += colors[i] * weights[i]
                        wsum += weights[i]
                    }
                }
                if wsum > 0 {
                    coarseColors[cy * coarseWidth + cx] = acc / wsum
                    coarseWeights[cy * coarseWidth + cx] = min(wsum, 1)
                }
            }
        }

        let filledCoarse = pullPush(colors: coarseColors, weights: coarseWeights,
                                    width: coarseWidth, height: coarseHeight)

        var output = colors
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width + x
                guard weights[i] < 0.999 else { continue }
                // 双线性采样粗层
                let fx = min(max((Float(x) + 0.5) / 2 - 0.5, 0), Float(coarseWidth - 1))
                let fy = min(max((Float(y) + 0.5) / 2 - 0.5, 0), Float(coarseHeight - 1))
                let x0 = Int(fx), y0 = Int(fy)
                let x1 = min(x0 + 1, coarseWidth - 1), y1 = min(y0 + 1, coarseHeight - 1)
                let tx = fx - Float(x0), ty = fy - Float(y0)
                let top = filledCoarse[y0 * coarseWidth + x0] * (1 - tx) + filledCoarse[y0 * coarseWidth + x1] * tx
                let bottom = filledCoarse[y1 * coarseWidth + x0] * (1 - tx) + filledCoarse[y1 * coarseWidth + x1] * tx
                let sample = top * (1 - ty) + bottom * ty
                output[i] = colors[i] * weights[i] + sample * (1 - weights[i])
            }
        }
        return output
    }

    // MARK: - 部位定义（骨骼段 + 自动骨骼链）

    private struct PartDefinition {
        let name: String
        let segments: [(CGPoint, CGPoint)]   // 归一化坐标（原点左下，与 Vision/PuppetBone 一致）
        let bones: [PuppetBone]
    }

    private static func partDefinitions(from pose: VNHumanBodyPoseObservation) -> [PartDefinition] {
        func joint(_ name: VNHumanBodyPoseObservation.JointName) -> CGPoint? {
            guard let point = try? pose.recognizedPoint(name), point.confidence > 0.25 else { return nil }
            return CGPoint(x: point.location.x, y: point.location.y)
        }
        /// 沿 q→p 方向延长（盖住头发/手/脚等末端）
        func extended(_ p: CGPoint, from q: CGPoint, by factor: CGFloat) -> CGPoint {
            CGPoint(x: p.x + (p.x - q.x) * factor, y: p.y + (p.y - q.y) * factor)
        }
        /// 关节链 → 部位定义（首点=根锚点）
        func makePart(_ name: String, _ chain: [CGPoint?]) -> PartDefinition? {
            let points = chain.prefix { $0 != nil }.compactMap { $0 }
            guard points.count >= 2 else { return nil }
            var segments: [(CGPoint, CGPoint)] = []
            for i in 1..<points.count { segments.append((points[i - 1], points[i])) }
            var bones: [PuppetBone] = []
            for (index, point) in points.enumerated() {
                bones.append(PuppetBone(parent: index == 0 ? nil : bones[index - 1].id,
                                        x: point.x, y: point.y))
            }
            return PartDefinition(name: name, segments: segments, bones: bones)
        }

        let neck = joint(.neck), root = joint(.root), nose = joint(.nose)
        let headTop: CGPoint? = (nose != nil && neck != nil) ? extended(nose!, from: neck!, by: 0.9) : nose

        var parts: [PartDefinition?] = []
        parts.append(makePart("躯干", [root, neck]))
        parts.append(makePart("头部", [neck, nose, headTop]))
        for (side, shoulder, elbow, wrist) in [("左臂", joint(.leftShoulder), joint(.leftElbow), joint(.leftWrist)),
                                               ("右臂", joint(.rightShoulder), joint(.rightElbow), joint(.rightWrist))] {
            let hand: CGPoint? = (wrist != nil && elbow != nil) ? extended(wrist!, from: elbow!, by: 0.35) : nil
            parts.append(makePart(side, [shoulder, elbow, wrist, hand]))
        }
        for (side, hip, knee, ankle) in [("左腿", joint(.leftHip), joint(.leftKnee), joint(.leftAnkle)),
                                         ("右腿", joint(.rightHip), joint(.rightKnee), joint(.rightAnkle))] {
            let foot: CGPoint? = (ankle != nil && knee != nil) ? extended(ankle!, from: knee!, by: 0.2) : nil
            parts.append(makePart(side, [hip, knee, ankle, foot]))
        }
        return parts.compactMap { $0 }
    }

    // MARK: - 工具

    private static func distanceToSegment(_ p: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let ab = b - a
        let lengthSquared = simd_length_squared(ab)
        if lengthSquared < 1e-9 { return simd_distance(p, a) }
        let t = max(0, min(1, simd_dot(p - a, ab) / lengthSquared))
        return simd_distance(p, a + ab * t)
    }

    static func grayImage(from pixels: [UInt8], width: Int, height: Int) -> CIImage {
        var data = pixels
        let cgContext = CGContext(data: &data, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: width,
                                  space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue)
        guard let cg = cgContext?.makeImage() else { return CIImage(color: .black) }
        return CIImage(cgImage: cg)
    }

    /// 形态学膨胀（留拆缝重叠），再与主体遮罩相乘（不越出主体）
    private static func dilate(_ mask: CIImage, radius: Double, clampTo subject: CIImage) -> CIImage? {
        guard let dilateFilter = CIFilter(name: "CIMorphologyMaximum", parameters: [
            kCIInputImageKey: mask,
            kCIInputRadiusKey: radius,
        ])?.outputImage?.cropped(to: mask.extent) else { return nil }
        return CIFilter(name: "CIMultiplyCompositing", parameters: [
            kCIInputImageKey: dilateFilter,
            kCIInputBackgroundImageKey: subject,
        ])?.outputImage?.cropped(to: mask.extent)
    }

    private static func exportDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let dir = appSupport.appendingPathComponent("AIWallpaper/AutoSplit/\(formatter.string(from: Date()))",
                                                    isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
