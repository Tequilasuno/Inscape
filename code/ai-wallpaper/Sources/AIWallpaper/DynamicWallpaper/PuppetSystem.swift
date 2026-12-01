import SpriteKit
import simd

// Puppet Warp 运行时：骨骼链 → 顶点权重 → 每帧生成 SKWarpGeometryGrid
// 对标 WE 五步流的 2-5 步（网格生成 / 骨架 / 权重 / 角度动画）
final class PuppetSystem {
    private var config: PuppetConfig
    private let aspect: Double                  // 图层宽高比（旋转需在等比空间计算）
    private let cols: Int
    private let rows: Int
    private let sourcePositions: [SIMD2<Float>]
    /// 每个顶点对每个"段骨骼"的权重（已归一化，含静态锚权重）
    private var weights: [[Double]] = []        // [vertex][segmentBone]
    private var segmentBones: [PuppetBone] = [] // 有 parent 的骨骼（可旋转段）
    private var bonesByID: [UUID: PuppetBone] = [:]

    /// 无有效骨骼段时为 false，调用方可跳过
    let isActive: Bool

    init(config: PuppetConfig, aspect: Double) {
        self.config = config
        self.aspect = max(aspect, 0.01)
        self.cols = max(config.gridSize, 4)
        self.rows = max(config.gridSize, 4)

        var sources: [SIMD2<Float>] = []
        for r in 0...rows {
            for c in 0...cols {
                sources.append(SIMD2<Float>(Float(c) / Float(cols), Float(r) / Float(rows)))
            }
        }
        self.sourcePositions = sources

        let byID = Dictionary(uniqueKeysWithValues: config.bones.map { ($0.id, $0) })
        let segments = config.bones.filter { bone in
            guard let parent = bone.parent else { return false }
            return byID[parent] != nil
        }
        self.bonesByID = byID
        self.segmentBones = segments
        self.isActive = !segments.isEmpty
        if isActive { computeWeights() }
    }

    /// 摇摆参数原地更新（权重不受影响，无需重建）
    func updateSway(amplitudeDegrees: Double, speed: Double) {
        config.swayAmplitudeDegrees = amplitudeDegrees
        config.swaySpeed = speed
    }

    // MARK: - 时间轴接管

    /// 被时间轴轨道接管的骨骼角度（度）。有轨道的骨骼用轨道值，其余走摇摆生成器
    private var trackAngles: [UUID: Double] = [:]

    func setTrackAngle(boneID: UUID, degrees: Double) {
        trackAngles[boneID] = degrees * .pi / 180
    }

    // MARK: - 权重（段距离反比 + 影响半径外静态锚）

    private func toWorld(_ p: SIMD2<Double>) -> SIMD2<Double> {
        SIMD2<Double>(p.x * aspect, p.y)
    }

    private func computeWeights() {
        let radius = max(config.influenceRadius, 0.02)
        let anchorWeight = 1.0 / (radius * radius + 0.001)   // 隐式静态锚：距离骨骼超过半径的顶点基本不动

        weights = sourcePositions.map { v in
            let vw = toWorld(SIMD2<Double>(Double(v.x), Double(v.y)))
            var ws: [Double] = []
            for bone in segmentBones {
                guard let parent = bonesByID[bone.parent!] else { ws.append(0); continue }
                let a = toWorld(SIMD2<Double>(parent.x, parent.y))
                let b = toWorld(SIMD2<Double>(bone.x, bone.y))
                let d = Self.distanceToSegment(vw, a, b)
                ws.append(1.0 / (d * d + 0.001))
            }
            let total = ws.reduce(0, +) + anchorWeight
            return ws.map { $0 / total }   // 权重和 <1，剩余部分即"保持原位"
        }
    }

    private static func distanceToSegment(_ p: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let ab = b - a
        let lengthSquared = simd_length_squared(ab)
        if lengthSquared < 1e-8 { return simd_distance(p, a) }
        let t = max(0, min(1, simd_dot(p - a, ab) / lengthSquared))
        return simd_distance(p, a + ab * t)
    }

    // MARK: - 每帧求解

    /// 采样 t 时刻所有段骨骼的角度：时间轴轨道优先，其余骨骼走摇摆生成器
    private func angles(at t: Double) -> [UUID: Double] {
        var result: [UUID: Double] = [:]
        let amp = config.swayAmplitudeDegrees * .pi / 180
        for (index, bone) in segmentBones.enumerated() {
            if let tracked = trackAngles[bone.id] {
                result[bone.id] = tracked
            } else {
                result[bone.id] = amp * sin(t * config.swaySpeed + Double(index) * 0.6)
            }
        }
        return result
    }

    /// 骨骼世界变换（绕父骨骼头旋转，沿链传播），等比空间
    private func boneTransforms(at t: Double) -> [UUID: simd_double3x3] {
        let currentAngles = angles(at: t)
        var cache: [UUID: simd_double3x3] = [:]

        func transform(of boneID: UUID) -> simd_double3x3 {
            if let hit = cache[boneID] { return hit }
            guard let bone = bonesByID[boneID] else { return matrix_identity_double3x3 }
            guard let parentID = bone.parent, let parent = bonesByID[parentID] else {
                cache[boneID] = matrix_identity_double3x3   // 根骨骼：锚点
                return matrix_identity_double3x3
            }
            let parentTransform = transform(of: parentID)
            let pivot = toWorld(SIMD2<Double>(parent.x, parent.y))
            let angle = currentAngles[boneID] ?? 0
            let local = Self.rotation(around: pivot, angle: angle)
            let world = parentTransform * local
            cache[boneID] = world
            return world
        }

        for bone in segmentBones { _ = transform(of: bone.id) }
        return cache
    }

    private static func rotation(around pivot: SIMD2<Double>, angle: Double) -> simd_double3x3 {
        let c = cos(angle), s = sin(angle)
        // T(pivot) * R * T(-pivot)，列主序
        return simd_double3x3(columns: (
            SIMD3<Double>(c, s, 0),
            SIMD3<Double>(-s, c, 0),
            SIMD3<Double>(pivot.x - c * pivot.x + s * pivot.y,
                          pivot.y - s * pivot.x - c * pivot.y, 1)
        ))
    }

    /// 生成 t 时刻的变形网格
    func warpGrid(at t: Double) -> SKWarpGeometryGrid {
        let transforms = boneTransforms(at: t)
        var destinations: [SIMD2<Float>] = []
        destinations.reserveCapacity(sourcePositions.count)

        for (vi, v) in sourcePositions.enumerated() {
            let vw = toWorld(SIMD2<Double>(Double(v.x), Double(v.y)))
            var out = SIMD2<Double>(0, 0)
            var used = 0.0
            for (bi, bone) in segmentBones.enumerated() {
                let w = weights[vi][bi]
                guard w > 0.0001, let m = transforms[bone.id] else { continue }
                let p = m * SIMD3<Double>(vw.x, vw.y, 1)
                out += SIMD2<Double>(p.x, p.y) * w
                used += w
            }
            out += vw * (1 - used)   // 静态锚部分保持原位
            destinations.append(SIMD2<Float>(Float(out.x / aspect), Float(out.y)))
        }

        return SKWarpGeometryGrid(columns: cols, rows: rows,
                                  sourcePositions: sourcePositions,
                                  destinationPositions: destinations)
    }
}
