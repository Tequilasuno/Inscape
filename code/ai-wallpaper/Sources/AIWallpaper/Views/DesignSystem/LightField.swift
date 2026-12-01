import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

// 静态光场 UI 语言（S2 黑丝绒，2026-07-10 拍板）：
// 炫酷不靠"一直在动"，靠"光的设计"——全部为静态层，合成一次后 GPU 闲置；
// 动效只在事件瞬间（入场/hover）。规格与演示：设计稿-AI壁纸应用/静态光场-演示.html。

// MARK: - 烘焙光场背景（主窗口底层）

/// 三层静态光 + 噪点颗粒 + 壁纸氛围底。仅 S2 启用；S1 退化为纯 bgBase。
struct LightFieldBackground: View {
    /// 当前壁纸路径（氛围底的来源；nil = 无氛围层）
    var ambientSource: String?

    var body: some View {
        ZStack {
            DS.theme.bgBase
            AmbientBackdrop(path: ambientSource)
            // 左上太阳光晕（全局光源方向的锚点）
            RadialGradient(colors: [.primary.opacity(0.055), .clear],
                           center: UnitPoint(x: 0.12, y: -0.08),
                           startRadius: 0, endRadius: 620)
            // 斜向光带（Resend 页面下方那道光的零成本等价物）
            LinearGradient(stops: [
                .init(color: .clear, location: 0.40),
                .init(color: .primary.opacity(0.022), location: 0.50),
                .init(color: .clear, location: 0.60),
            ], startPoint: UnitPoint(x: 0, y: 0), endPoint: UnitPoint(x: 1, y: 0.75))
            // 右下鸢尾紫微晕（唯一彩色，压得极低）
            RadialGradient(colors: [Color(hex: 0x9281F7).opacity(0.045), .clear],
                           center: UnitPoint(x: 0.88, y: 1.05),
                           startRadius: 0, endRadius: 480)
            GrainOverlay()
        }
        .ignoresSafeArea()
    }
}

// MARK: - 噪点颗粒（"黑丝绒"的丝绒本体）

/// 静态噪点平铺层：一张 160px 纹理，明暗各一版，生成一次全局缓存
struct GrainOverlay: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(nsImage: colorScheme == .dark ? Self.darkGrain : Self.lightGrain)
            .resizable(resizingMode: .tile)
            .allowsHitTesting(false)
    }

    private static let darkGrain = makeGrain(white: 1, maxAlpha: 0.05)
    private static let lightGrain = makeGrain(white: 0, maxAlpha: 0.04)

    private static func makeGrain(white: CGFloat, maxAlpha: CGFloat) -> NSImage {
        let side = 160
        let image = NSImage(size: NSSize(width: side, height: side))
        image.lockFocus()
        var seed: UInt64 = 0x2545F4914F6CDD1D
        for y in 0..<side {
            for x in 0..<side {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                guard seed % 5 == 0 else { continue }   // ~20% 像素带噪
                let alpha = CGFloat(seed % 100) / 100 * maxAlpha
                NSColor(white: white, alpha: alpha).setFill()
                NSRect(x: x, y: y, width: 1, height: 1).fill()
            }
        }
        image.unlockFocus()
        return image
    }
}

// MARK: - 氛围底（固定背景图优先，2026-07-10 拍板：绿植温室系）

/// 应用背景图目录：`壁纸库/应用背景/`。有图则用作全局氛围底（模糊一层，清新养眼）；
/// 多张图时按明度自动配外观——暗色外观取最暗的一张（温室雨夜），浅色取最亮的（晴空绿窗）。
/// 目录为空时回退到"当前壁纸做氛围"。
@MainActor
enum AppBackgroundStore {
    /// 来源目录（用户维护，可能因 TCC 不可读）与托管目录（Application Support，永远可读）。
    /// pick 时先尽力从来源同步新图到托管目录，再只扫托管目录——桌面授权失效也不影响背景。
    static let sourceFolder = LibraryStore.sourceFolder + "/应用背景"
    static let managedFolder: String = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIWallpaper/AppBackground")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.path
    }()
    private static var luminanceCache: [String: Double] = [:]

    private static let exts = ["jpg", "jpeg", "png", "heic"]

    private static func imageNames(in folder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
            .filter { exts.contains(($0 as NSString).pathExtension.lowercased()) }
    }

    /// 来源→托管 单向同步（best-effort：来源读不到就跳过；同名文件不重复拷）
    private static func syncFromSource() {
        let managed = Set(imageNames(in: managedFolder))
        for name in imageNames(in: sourceFolder) where !managed.contains(name) {
            try? FileManager.default.copyItem(atPath: sourceFolder + "/" + name,
                                              toPath: managedFolder + "/" + name)
        }
        // 来源可读时以来源为准：托管里已不在来源的文件清掉（用户删图=换背景）
        let sourceNames = imageNames(in: sourceFolder)
        if !sourceNames.isEmpty {
            for name in managed.subtracting(sourceNames) {
                try? FileManager.default.removeItem(atPath: managedFolder + "/" + name)
            }
        }
    }

    static func pick(dark: Bool) async -> String? {
        syncFromSource()
        let paths = imageNames(in: managedFolder).sorted().map { managedFolder + "/" + $0 }
        guard paths.count > 1 else { return paths.first }
        var ranked: [(String, Double)] = []
        for path in paths {
            ranked.append((path, await luminance(path)))
        }
        ranked.sort { $0.1 < $1.1 }
        let chosen = dark ? ranked.first?.0 : ranked.last?.0
        print("氛围底[\(dark ? "深色" : "浅色")] → \((chosen as NSString?)?.lastPathComponent ?? "无")")
        return chosen
    }

    /// 平均明度（64px 缩略图 CIAreaAverage，算一次缓存）
    private static func luminance(_ path: String) async -> Double {
        if let hit = luminanceCache[path] { return hit }
        guard let thumb = await ThumbnailLoader.load(path: path, maxPixel: 64),
              let cg = thumb.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return 0.5 }
        let input = CIImage(cgImage: cg)
        let filter = CIFilter.areaAverage()
        filter.inputImage = input
        filter.extent = input.extent
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let output = filter.outputImage else { return 0.5 }
        CIContext().render(output, toBitmap: &pixel, rowBytes: 4,
                           bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBA8, colorSpace: nil)
        let value = (0.299 * Double(pixel[0]) + 0.587 * Double(pixel[1]) + 0.114 * Double(pixel[2])) / 255
        luminanceCache[path] = value
        return value
    }
}

/// 窗口背景 = 高清原图（2026-07-10 拍板：框外一圈露高清原图，"模糊"由框内玻璃板实时完成）
struct AmbientBackdrop: View {
    /// 回退源（应用背景目录为空时用当前壁纸）
    let path: String?
    @Environment(\.colorScheme) private var colorScheme
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            }
        }
        .overlay(DS.theme.bgBase.opacity(0.12))   // 极轻一层压对比，保证框外文字可读
        .animation(.easeInOut(duration: 0.8), value: image)
        .task(id: "\(colorScheme)-\(path ?? "")") {
            let source = await AppBackgroundStore.pick(dark: colorScheme == .dark) ?? path
            guard let source else { image = nil; return }
            image = await ThumbnailLoader.load(path: source, maxPixel: 2880)   // Retina 2x 全宽（背景图已超分到 4800px）
        }
    }
}

// MARK: - 玻璃容器（资源框）

extension View {
    /// 资源框：磨砂玻璃底 + 大圆角 + 承光描边（三 tab 的内容容器）。
    /// 材质用 .ultraThinMaterial（原生窗口内实时模糊里最透的一档，随明暗外观自适应），
    /// 模糊的正是身后那块高清背景——框内磨砂与框外高清天然对齐，缩放实时正确。
    func glassPanel(radius: CGFloat = 22) -> some View {
        self.background(DS.theme.bgBase.opacity(0.09))   // 极轻压色，保文字对比
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius))
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(DS.theme.litBorderGradient))
    }
}

// MARK: - hover 光泽扫过（事件驱动动效）

/// 一条高光带在悬停进入时扫过内容，0.55s 后静止。用法：.sheenOnHover(isHovering)
struct SheenModifier: ViewModifier {
    let isHovering: Bool
    @State private var swept = false

    func body(content: Content) -> some View {
        content.overlay {
            GeometryReader { geo in
                LinearGradient(colors: [.clear, .white.opacity(0.09), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: geo.size.width * 0.45)
                    .rotationEffect(.degrees(14))
                    .offset(x: swept ? geo.size.width * 1.3 : -geo.size.width * 0.7)
            }
            .allowsHitTesting(false)
        }
        .onChange(of: isHovering) {
            guard isHovering else { return }
            swept = false
            withAnimation(.easeOut(duration: 0.55)) { swept = true }
        }
    }
}

extension View {
    func sheenOnHover(_ isHovering: Bool) -> some View {
        modifier(SheenModifier(isHovering: isHovering))
    }
}
