import Foundation

// 木偶变形模型（从旧 DynamicScene.swift 抽出保留：人物工作台阶段复用 PuppetSystem）

struct PuppetBone: Codable, Identifiable, Hashable {
    var id: UUID
    var parent: UUID?            // nil = 根骨骼（锚点，不产生形变段）
    var x: Double                // 头部位置，图层归一化坐标 (0-1)，原点左下
    var y: Double

    init(id: UUID = UUID(), parent: UUID?, x: Double, y: Double) {
        self.id = id
        self.parent = parent
        self.x = x
        self.y = y
    }
}

struct PuppetConfig: Codable {
    var bones: [PuppetBone]
    var swayAmplitudeDegrees: Double // 摇摆生成器：振幅（无时间轴轨道的骨骼用它）
    var swaySpeed: Double            // 摇摆生成器：速度
    var influenceRadius: Double      // 骨骼影响半径（归一化），越小离骨骼远的像素越不动
    var gridSize: Int                // 变形网格密度（每边格数）

    init(bones: [PuppetBone] = [],
         swayAmplitudeDegrees: Double = 6, swaySpeed: Double = 1.0,
         influenceRadius: Double = 0.25, gridSize: Int = 24) {
        self.bones = bones
        self.swayAmplitudeDegrees = swayAmplitudeDegrees
        self.swaySpeed = swaySpeed
        self.influenceRadius = influenceRadius
        self.gridSize = gridSize
    }
}
