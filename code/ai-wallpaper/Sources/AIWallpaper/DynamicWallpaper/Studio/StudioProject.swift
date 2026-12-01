import Foundation

// 工作室（两层流程，2026-11-20 用户定）：
//   第一层 = 准备画面（分辨率 / 比例适配）+ 拆分图层（说一句 → AI 认 → 确认 / 微调 / 手动圈 → 拆层 + 补底图）
//   第二层 = 给各层加动效 + 边框层 / 飘落特效层 + 上下顺序（谁挡谁）
// 渲染：转成内存里的 WEScene，交给验证过的 WE 播放器（WEPlayerScene + WEEffectStack）
// 工程存 Application Support/AIWallpaper/Studio/<id>/（project.json + 各层 PNG）

struct StudioProject: Codable {
    var id = UUID()
    var name: String
    var sourcePath: String                  // 用户上传的原图（只读）
    var preparedPath: String?               // 适配后（屏幕原生分辨率、屏幕比例）
    var prepNote: String?                   // 「600×800（0.75:1）→ 2940×1912（1.54:1）」
    var screenWidth: Double
    var screenHeight: Double
    var layers: [StudioLayer] = []          // 0 = 最底层
    var templateID: String?
    var splitSourcePath: String?            // 拆层实际用的整图（去掉前景遮挡后的干净图；没去就是 preparedPath）
    // 以下只为「重新打开时每页都还原得出来」（演示 / 继续改）
    var overlays: [OverlayCleanService.Overlay]?   // 上传时找到的乱入文字 / 界面
    var cleanedPath: String?                // 去掉乱入后的原图
    var occluderNames: [String]?            // 单独成层的前景遮挡物
    var isTest: Bool?                       // 自测产生的工程（不进「最近做的」）

    var dir: URL { StudioStore.directory(for: id) }
}

struct StudioLayer: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case background, cutout, border, particles }
    var id = UUID()
    var name: String
    var kind: Kind
    var imagePath: String?                  // 背景 / 抠出来的层 / 边框
    var rect = NormRect(x: 0, y: 0, width: 1, height: 1)   // 在屏幕上的位置（归一化，原点左上）
    var visible = true
    var effects: [StudioEffect] = []
    var depth: Double = 0.5                 // 鼠标景深（0 = 不动，1 = 最近）
    var particle: AtmosphereKind?           // 飘落特效层
    var particleDensity: Double = 0.6
    var particleSpeed: Double = 0.4
    var borderScroll = false                // 动态滚动花边
    var maskPNG: Data?                      // 拆层用的选区（640 宽网格），微调 / 重拆用
    var localFillPath: String?              // 背景：本机补底版本
    var aiFillPath: String?                 // 背景：AI 补底版本（有就可以来回切）
    var blinkPath: String?                  // 眨眼：闭眼时的眼皮层（与本层同一裁切范围，AI 生成一次）
}

struct StudioEffect: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case breathe        // 整体呼吸：整层极轻的上下浮动（精灵壁纸效果 1）
        case sway           // 微风摆动：按位置错相的横向摆动（树叶、草、花）
        case flutter        // 飘动：上端固定、越往下摆得越多（头发、衣摆、旗子）
        case float          // 漂浮：整层缓慢上下漂（物件、气泡、灯笼）
        case spin           // 旋转：绕中心转（星轨、法阵、风车）
        case glow           // 光影：亮处投出光线、跟着云影慢慢闪（体积光）
        case scroll         // 滚动：横向无缝循环（花边、云带）
        case blink          // 眨眼：AI 画一张闭眼的，只取眼睛那块做眼皮层，定时淡入淡出
    }
    var id = UUID()
    var kind: Kind
    var strength: Double = 0.5              // 0–1
    var speed: Double = 0.5                 // 0–1
}

extension StudioEffect.Kind {
    var label: String {
        switch self {
        case .breathe: return "呼吸"
        case .sway: return "微风摆动"
        case .flutter: return "飘动"
        case .float: return "漂浮"
        case .spin: return "旋转"
        case .glow: return "光影"
        case .scroll: return "滚动"
        case .blink: return "眨眼"
        }
    }
    var icon: String {
        switch self {
        case .breathe: return "lungs"
        case .sway: return "leaf"
        case .flutter: return "wind"
        case .float: return "arrow.up.and.down"
        case .spin: return "arrow.triangle.2.circlepath"
        case .glow: return "sun.max"
        case .scroll: return "arrow.left.and.right"
        case .blink: return "eye"
        }
    }
    var detail: String {
        switch self {
        case .breathe: return "整层极轻地起伏，画面像在呼吸"
        case .sway: return "像被风吹，各处错开节拍"
        case .flutter: return "上端固定，越往下摆得越多"
        case .float: return "整层缓慢上下漂"
        case .spin: return "绕中心慢慢转"
        case .glow: return "亮处投出光线，随云影明暗"
        case .scroll: return "横向无缝循环滚动"
        case .blink: return "人物每隔几秒眨一下眼（第一次打开时 AI 画闭眼，约 ¥0.13）"
        }
    }
    /// 适用的层
    func fits(_ kind: StudioLayer.Kind) -> Bool {
        switch self {
        case .breathe, .sway, .glow: return kind == .background || kind == .cutout
        case .flutter, .float, .spin, .blink: return kind == .cutout
        case .scroll: return kind == .border
        }
    }
}

enum StudioStore {
    static var root: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIWallpaper/Studio", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func directory(for id: UUID) -> URL {
        let d = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func save(_ p: StudioProject) {
        if let data = try? JSONEncoder().encode(p) { try? data.write(to: p.dir.appendingPathComponent("project.json")) }
        try? p.id.uuidString.write(to: root.appendingPathComponent("_current.txt"), atomically: true, encoding: .utf8)
    }
    static func loadCurrent() -> StudioProject? {
        guard let id = try? String(contentsOf: root.appendingPathComponent("_current.txt"), encoding: .utf8),
              let data = try? Data(contentsOf: root.appendingPathComponent(id).appendingPathComponent("project.json")) else { return nil }
        return try? JSONDecoder().decode(StudioProject.self, from: data)
    }
    /// 设为桌面的工程（重启恢复）
    static func saveDesktop(_ p: StudioProject) {
        if let data = try? JSONEncoder().encode(p) { try? data.write(to: root.appendingPathComponent("_desktop.json")) }
    }
    static func loadDesktop() -> StudioProject? {
        (try? Data(contentsOf: root.appendingPathComponent("_desktop.json"))).flatMap { try? JSONDecoder().decode(StudioProject.self, from: $0) }
    }
    /// 最近做的（拆过层的、非自测），按 project.json 修改时间新→旧
    static func recent(limit: Int = 4) -> [StudioProject] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        let items: [(StudioProject, Date)] = dirs.compactMap { d in
            let f = d.appendingPathComponent("project.json")
            guard let data = try? Data(contentsOf: f), let p = try? JSONDecoder().decode(StudioProject.self, from: data),
                  !p.layers.isEmpty, p.isTest != true else { return nil }
            let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return (p, date)
        }
        return items.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }
    static func clearDesktop() { try? FileManager.default.removeItem(at: root.appendingPathComponent("_desktop.json")) }
}
