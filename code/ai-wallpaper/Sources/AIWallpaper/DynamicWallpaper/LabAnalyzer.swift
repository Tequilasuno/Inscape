import AppKit
import CryptoKit
import Foundation
import Vision

// analyze 系统步骤（规格 §4.3）：标注 · 域路由 · 人物检测 · 背景亮度
// 每项独立降级，不阻塞流程；结果按图片内容哈希缓存（Application Support/AIWallpaper/LabAnalysis/<hash>.json）

struct LabAnalysis: Codable, Equatable {
    var imageHash: String
    var metadata: WallpaperMetadata?
    var domain: String                 // person / outdoor / object / indoor / abstract
    var hasPerson: Bool
    var personConfidence: Double
    var luma: Double
    var saturation: Double
    var isBrightFlat: Bool
    var aspect: Double                 // 宽 / 高
    var poseJoints: Int? = nil         // Vision 姿态里置信度 > 0.3 的关节数（M2 人物检测；旧缓存为 nil）

    /// 纯色背景：不需要分析
    static let solid = LabAnalysis(imageHash: "solid", metadata: nil, domain: "abstract", hasPerson: false,
                                   personConfidence: 0, luma: 0.2, saturation: 0.5, isBrightFlat: false, aspect: 16.0 / 9, poseJoints: 0)

    var keywords: String {
        guard let m = metadata else { return "" }
        return (m.scene + m.elements + m.theme + m.mood).joined(separator: " ")
    }
}

enum LabAnalyzer {

    private static var cacheDir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIWallpaper/LabAnalysis", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func hash(ofFile path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func cached(hash: String) -> LabAnalysis? {
        guard let data = try? Data(contentsOf: cacheDir.appendingPathComponent("\(hash).json")) else { return nil }
        return try? JSONDecoder().decode(LabAnalysis.self, from: data)
    }

    private static func save(_ analysis: LabAnalysis) {
        if let data = try? JSONEncoder().encode(analysis) {
            try? data.write(to: cacheDir.appendingPathComponent("\(analysis.imageHash).json"))
        }
    }

    /// 分析一张图。metadata 为已有标注（本地库进来的通常已标注）；缺失时调标注服务，失败用占位
    static func analyze(imagePath: String, metadata: WallpaperMetadata?, presets: LabPresets) async -> LabAnalysis {
        let hash = hash(ofFile: imagePath) ?? UUID().uuidString
        if var hit = cached(hash: hash) {
            var dirty = false
            if let m = metadata, !isPlaceholder(m), hit.metadata != m { hit.metadata = m; dirty = true }
            if hit.poseJoints == nil { hit.poseJoints = poseJoints(path: imagePath); dirty = true }
            if dirty { hit = route(hit); save(hit) }
            return hit
        }

        // 1) ensureAnnotation
        var meta = metadata
        if meta == nil || isPlaceholder(meta) {
            meta = await annotate(imagePath: imagePath, hash: hash)
        }

        // 2) measureBackground（失败退默认值）
        var luma = 0.25, saturation = 0.5, aspect = 16.0 / 9
        if let image = NSImage(contentsOfFile: imagePath),
           let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            aspect = Double(cg.width) / Double(max(cg.height, 1))
            if let px = RegionMask.rgbPixels(cg, width: 64, height: 36) {
                var l = 0.0, s = 0.0
                for i in stride(from: 0, to: px.count, by: 4) {
                    let r = Double(px[i]) / 255, g = Double(px[i + 1]) / 255, b = Double(px[i + 2]) / 255
                    let mx = max(r, g, b), mn = min(r, g, b)
                    l += 0.299 * r + 0.587 * g + 0.114 * b
                    s += mx > 0 ? (mx - mn) / mx : 0
                }
                luma = l / Double(64 * 36); saturation = s / Double(64 * 36)
            }
        }
        let bf = presets.atmosphere.brightFlat
        var result = LabAnalysis(imageHash: hash, metadata: isPlaceholder(meta) ? nil : meta, domain: "outdoor",
                                 hasPerson: false, personConfidence: 0, luma: luma, saturation: saturation,
                                 isBrightFlat: luma > bf.lumaAbove && saturation < bf.saturationBelow, aspect: aspect)
        // 3) detectPerson（Vision 姿态）+ routeDomain
        result.poseJoints = poseJoints(path: imagePath)
        result = route(result)
        save(result)
        return result
    }

    /// 五域路由（《模板体系规格》路由条件的关键词版）
    static func route(_ a: LabAnalysis) -> LabAnalysis {
        var a = a
        let byPose = (a.poseJoints ?? 0) >= 6          // 实测：动漫全身 15–17、半身 6–7、风景石头 0
        guard let m = a.metadata else {
            a.domain = byPose ? "person" : "outdoor"; a.hasPerson = byPose; a.personConfidence = byPose ? 0.6 : 0
            return a
        }
        let elements = m.elements.joined(separator: " ")
        let theme = m.theme.joined(separator: " ")
        let scene = m.scene.joined(separator: " ")
        let personWords = ["人物", "少女", "女孩", "男孩", "女性", "男性", "角色", "少年", "女子", "男子"]
        let byWords = personWords.contains(where: elements.contains)
        a.hasPerson = byWords || byPose
        a.personConfidence = byWords && byPose ? 0.9 : (a.hasPerson ? 0.6 : 0)
        if ["抽象", "极简"].contains(where: theme.contains) {
            a.domain = "abstract"
        } else if a.hasPerson {
            a.domain = "person"
        } else if ["室内", "房间", "卧室", "书房", "咖啡馆", "客厅"].contains(where: scene.contains) {
            a.domain = "indoor"
        } else {
            a.domain = "outdoor"
        }
        return a
    }

    /// Vision 姿态关节数（置信度 > 0.3）；失败返回 0
    static func poseJoints(path: String) -> Int {
        guard let cg = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return 0 }
        let request = VNDetectHumanBodyPoseRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        guard let points = try? request.results?.first?.recognizedPoints(.all) else { return 0 }
        return points.values.filter { $0.confidence > 0.3 }.count
    }

    private static func isPlaceholder(_ m: WallpaperMetadata?) -> Bool {
        guard let m else { return true }
        return m.scene == ["待标注"] || m.elements == ["待标注"]
    }

    /// 调标注服务；无 key / 失败返回 nil（默认规则走 fallback）
    private static func annotate(imagePath: String, hash: String) async -> WallpaperMetadata? {
        // 用内容哈希派生稳定 ID，标注缓存不会因每次进入而重复写
        let bytes = Array(hash.utf8.prefix(32))
        var raw = [UInt8](repeating: 0, count: 16)
        for (i, b) in bytes.enumerated() { raw[i % 16] ^= b }
        let id = UUID(uuid: (raw[0], raw[1], raw[2], raw[3], raw[4], raw[5], raw[6], raw[7],
                             raw[8], raw[9], raw[10], raw[11], raw[12], raw[13], raw[14], raw[15]))
        if let cached = AnnotationService.cached(for: id) { return cached }
        let wallpaper = Wallpaper(id: id, source: .generated, title: "实验室", imagePath: imagePath, metadata: .placeholder)
        return try? await AnnotationService.annotate(wallpaper)
    }
}
