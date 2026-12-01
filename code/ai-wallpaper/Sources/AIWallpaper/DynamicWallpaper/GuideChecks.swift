import AppKit
import Foundation

// 引导任务的即时检查（lab-flow.json checks，规格 §5.1）。全部本地计算、不调模型；阈值来自 lab-presets.json。

struct GuideCheckInput {
    var region: RegionMask?
    var material: Material?
    var point: NormPoint?
    var frame: NormRect?
    var imagePixelSize: CGSize = .zero
    var personMask: RegionMask? = nil
    var previousPoint: NormPoint? = nil      // tapSequence 的上一个点（eyesTooFar 用）

    init(region: RegionMask? = nil, material: Material? = nil, point: NormPoint? = nil, frame: NormRect? = nil,
         imagePixelSize: CGSize = .zero, personMask: RegionMask? = nil, previousPoint: NormPoint? = nil) {
        self.region = region; self.material = material; self.point = point
        self.frame = frame; self.imagePixelSize = imagePixelSize; self.personMask = personMask
        self.previousPoint = previousPoint
    }
}

enum GuideChecks {

    static func run(_ name: String, _ input: GuideCheckInput, presets: LabPresets) -> Bool {
        switch name {
        case "coverageTooBig":
            guard let r = input.region, let m = input.material, let p = presets.materials[m.rawValue] else { return false }
            return r.coverage > p.coverageMax
        case "coverageTooSmall":
            guard let r = input.region, let m = input.material, let p = presets.materials[m.rawValue] else { return false }
            let c = r.coverage
            return c > 0 && c < p.coverageMin
        case "touchesEdgeOnly":
            guard let r = input.region, let box = r.boundingBox() else { return false }
            let touches = box.minX <= 0.005 || box.minY <= 0.005 || box.maxX >= 0.995 || box.maxY >= 0.995
            return touches && min(box.width, box.height) < 0.03
        case "pointOutsideRegion":
            guard let r = input.region, let pt = input.point, let box = r.boundingBox() else { return false }
            let diag = hypot(box.width, box.height)
            return r.distanceToRegion(from: CGPoint(x: pt.x, y: pt.y)) > 0.15 * diag
        case "frameTooSmall":
            // 只在「框还能再拉大」时提示；图本身就小（框已最大）不提示——低分辨率由超分管线兜底
            guard let f = input.frame, input.imagePixelSize.width > 0, input.imagePixelSize.height > 0 else { return false }
            let screen = (NSScreen.main ?? NSScreen.screens.first).map { $0.frame.width * $0.backingScaleFactor } ?? 2560
            let aspect = input.imagePixelSize.width / input.imagePixelSize.height
            let maxWidth = aspect > 16.0 / 9 ? (16.0 / 9) / aspect : 1
            return f.width * input.imagePixelSize.width < screen * 0.6 && f.width < maxWidth * 0.95
        case "overlapsPerson":
            guard let r = input.region, let person = input.personMask else { return false }
            return r.overlapRatio(with: person) > 0.02
        case "pointsOutsidePerson":
            guard let person = input.personMask else { return false }
            if let pt = input.point { return person.distanceToRegion(from: CGPoint(x: pt.x, y: pt.y)) > 0.01 }
            // 没有点、只有选区（刷头发）：选区有 5% 以上落在人物外
            guard let r = input.region, !r.isEmpty else { return false }
            return r.overlapRatio(with: person) < 0.95
        case "eyesTooFar":
            // 两只眼睛的距离 > 人物包围盒宽度的 40%
            guard let a = input.previousPoint, let b = input.point, let box = input.personMask?.boundingBox() else { return false }
            return hypot(a.x - b.x, a.y - b.y) > box.width * 0.4
        default:
            return false
        }
    }
}

// MARK: - 区域几何辅助

extension RegionMask {

    /// 选区包围盒（归一化，原点左上）；空选区返回 nil
    func boundingBox() -> CGRect? {
        var x0 = width, y0 = height, x1 = -1, y1 = -1
        for y in 0..<height {
            let row = y * width
            for x in 0..<width where pixels[row + x] > 0 {
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            }
        }
        guard x1 >= x0 else { return nil }
        return CGRect(x: Double(x0) / Double(width), y: Double(y0) / Double(height),
                      width: Double(x1 - x0 + 1) / Double(width), height: Double(y1 - y0 + 1) / Double(height))
    }

    /// 点到最近选中像素的距离（归一化宽度单位；点在选区内为 0）
    func distanceToRegion(from point: CGPoint) -> Double {
        let px = point.x * CGFloat(width), py = point.y * CGFloat(height)
        var best = Double.greatestFiniteMagnitude
        for y in stride(from: 0, to: height, by: 2) {
            let row = y * width
            for x in stride(from: 0, to: width, by: 2) where pixels[row + x] > 0 {
                let d = Double(hypot(CGFloat(x) - px, CGFloat(y) - py))
                if d < best { best = d }
            }
        }
        return best == .greatestFiniteMagnitude ? 1 : best / Double(width)
    }
}
