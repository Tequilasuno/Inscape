import SpriteKit
import SwiftUI

// 工作室界面：顶栏（四步进度）+ 每一步的页面
// ① 画面准备：Mac 屏幕样机里「原图直接用」→ 拖动分割线看适配后；右侧诊断 + 一键适配 + 进度
// ② 拆分图层：说一句话 → 候选选区高亮（确认 / 微调 / 删除 / 手动圈）→ 拆分
// ③ 动效与图层：实时预览（跟鼠标有景深）+ 图层面板（上下顺序、显示、动效、强度速度、景深）+ 添加飘落 / 边框层
// ④ 应用：桌面样机 + 成品数据

struct StudioView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var studio: StudioController

    var body: some View {
        VStack(spacing: 0) {
            StudioTopBar(studio: studio)
            Divider().overlay(DS.theme.borderSubtle)
            Group {
                switch studio.step {
                case .prepare: PreparePage(studio: studio)
                case .layers: LayersPage(studio: studio)
                case .effects: EffectsPage(studio: studio)
                case .done: DonePage(studio: studio)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(DS.theme.bgBase)
        .overlay(alignment: .bottom) {
            if let toast = studio.toast {
                Text(toast).font(.system(size: 12.5)).foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .background(DS.theme.accentGradient, in: Capsule())
                    .padding(.bottom, 28)
            }
        }
    }
}

// MARK: - 顶栏：四步

private struct StudioTopBar: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var studio: StudioController

    var body: some View {
        HStack(spacing: 14) {
            Button { appState.isStudioPresented = false } label: { Image(systemName: "chevron.left").font(.system(size: 12, weight: .medium)) }
                .buttonStyle(.plain).foregroundStyle(DS.theme.textSecondary)
            Text(studio.project?.name ?? "").font(.system(size: 13, weight: .medium)).foregroundStyle(DS.theme.textPrimary).lineLimit(1)
                .frame(maxWidth: 160, alignment: .leading)
            Spacer(minLength: 10)
            HStack(spacing: 6) {
                ForEach(StudioController.Step.allCases, id: \.rawValue) { s in
                    let current = s == studio.step, passed = s.rawValue < studio.step.rawValue
                    if s.rawValue > 0 { Rectangle().fill(passed || current ? DS.theme.accentSolid : DS.theme.borderSubtle).frame(width: 22, height: 1.5) }
                    Button { if passed { studio.step = s } } label: {
                        HStack(spacing: 6) {
                            ZStack {
                                Circle().fill(current ? AnyShapeStyle(DS.theme.accentGradient) : passed ? AnyShapeStyle(DS.theme.accentSolid) : AnyShapeStyle(DS.theme.bgPanel))
                                    .frame(width: 20, height: 20)
                                    .overlay(Circle().strokeBorder(current || passed ? .clear : DS.theme.borderSubtle))
                                if passed { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white) }
                                else { Text("\(s.rawValue + 1)").font(.system(size: 10, weight: .semibold)).foregroundStyle(current ? .white : DS.theme.textSecondary) }
                            }
                            Text(s.title).font(.system(size: 12, weight: current ? .semibold : .regular))
                                .foregroundStyle(current ? DS.theme.textPrimary : DS.theme.textSecondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 10)
            if studio.step == .effects {
                Button { studio.apply(appState: appState) } label: { Label("设为壁纸", systemImage: "macwindow") }
                    .buttonStyle(PrimaryButtonStyle(compact: true))
            } else {
                Color.clear.frame(width: 90, height: 1)
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 54)
    }
}

// MARK: - Mac 屏幕样机

struct MacScreenMockup<Content: View>: View {
    let aspect: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { geo in
            let w = min(geo.size.width, (geo.size.height - 20) * aspect)
            let h = w / aspect
            VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    content.frame(width: w, height: h).clipped()
                    // 菜单栏
                    HStack(spacing: 10) {
                        Image(systemName: "applelogo").font(.system(size: 9))
                        Text("访达").font(.system(size: 9, weight: .semibold))
                        Text("文件").font(.system(size: 9)); Text("编辑").font(.system(size: 9)); Text("显示").font(.system(size: 9))
                        Spacer()
                        Image(systemName: "wifi").font(.system(size: 8)); Text("周五 21:30").font(.system(size: 9))
                    }
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 10).frame(height: 16)
                    .background(.black.opacity(0.18))
                }
                .overlay(alignment: .bottom) {
                    // 程序坞
                    HStack(spacing: 5) {
                        ForEach(0..<7, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 4).fill(Color(hue: Double(i) / 7, saturation: 0.45, brightness: 0.9)).frame(width: 16, height: 16)
                        }
                    }
                    .padding(5)
                    .background(.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.bottom, 6)
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .padding(7)
                .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color(white: 0.3), lineWidth: 1))
                // 底座
                Trapezoid().fill(LinearGradient(colors: [Color(white: 0.55), Color(white: 0.35)], startPoint: .top, endPoint: .bottom))
                    .frame(width: w * 0.22, height: 14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct Trapezoid: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + r.width * 0.12, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX - r.width * 0.12, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.closeSubpath()
        return p
    }
}

/// 卡片
struct StudioCard<Content: View>: View {
    let title: String
    var icon: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 12)).foregroundStyle(DS.theme.accentSolid) }
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(DS.theme.textPrimary)
            }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.theme.bgPanel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(DS.theme.borderSubtle))
    }
}

// MARK: - ① 画面准备

private struct PreparePage: View {
    @ObservedObject var studio: StudioController
    @State private var split: CGFloat = 0.5

    var body: some View {
        HStack(spacing: 0) {
            MacScreenMockup(aspect: aspect) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        // 原图直接用：按原比例放进屏幕，黑边 + 放大发糊
                        Color.black
                        if let src = studio.sourceImage {
                            Image(nsImage: src).resizable().interpolation(.low).aspectRatio(contentMode: .fit)
                                .frame(width: g.size.width, height: g.size.height)
                                .overlay { if studio.removeOverlays { overlayBoxes(src.size, in: g.size) } }
                        }
                        if let done = studio.preparedImage {
                            Image(nsImage: done).resizable().interpolation(.high)
                                .frame(width: g.size.width, height: g.size.height)
                                .mask(alignment: .leading) { Rectangle().frame(width: g.size.width * split) }
                            // 分割线
                            Rectangle().fill(.white).frame(width: 2, height: g.size.height).offset(x: g.size.width * split - 1)
                                .shadow(color: .black.opacity(0.4), radius: 3)
                            Circle().fill(.white).frame(width: 26, height: 26)
                                .overlay(Image(systemName: "arrow.left.and.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.black))
                                .offset(x: g.size.width * split - 13)
                                .gesture(DragGesture().onChanged { v in split = min(max(v.location.x / g.size.width, 0.02), 0.98) })
                            HStack {
                                tag("适配后", .white)
                                Spacer()
                                tag("原图直接用", .white.opacity(0.85))
                            }
                            .padding(.horizontal, 12).padding(.top, 26)
                            .frame(maxHeight: .infinity, alignment: .top)
                        }
                        if studio.preparing {
                            ZStack {
                                Color.black.opacity(0.35)
                                VStack(spacing: 10) {
                                    ProgressView().controlSize(.large).tint(.white)
                                    Text("AI 正在处理画面…").font(.system(size: 13)).foregroundStyle(.white)
                                }
                            }
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                        if studio.preparedImage != nil { split = min(max(v.location.x / g.size.width, 0.02), 0.98) }
                    })
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity)

            MaybeScroll {
                VStack(alignment: .leading, spacing: 14) {
                    Text("先让这张图配得上你的屏幕").font(.system(size: 18, weight: .semibold)).foregroundStyle(DS.theme.textPrimary)
                    if let d = studio.diagnosis {
                        StudioCard(title: "清晰度", icon: "sparkle.magnifyingglass") {
                            diagRow("原图", "\(Int(d.source.width)) × \(Int(d.source.height))")
                            diagRow("你的屏幕", "\(Int(d.screen.width)) × \(Int(d.screen.height))")
                            Label(d.resolutionText, systemImage: d.needsUpscale ? "exclamationmark.triangle" : "checkmark.circle")
                                .font(.system(size: 11.5)).foregroundStyle(d.needsUpscale ? DS.theme.keyframe : DS.theme.accentSolid)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if studio.scanningOverlays || !studio.overlays.isEmpty {
                            StudioCard(title: "画面干净度", icon: "text.badge.xmark") {
                                if studio.scanningOverlays {
                                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text("AI 在检查有没有乱入的文字、水印…").font(.system(size: 11.5)) }
                                        .foregroundStyle(DS.theme.textSecondary)
                                } else {
                                    Label("发现 \(studio.overlays.count) 处不属于画面的东西：" + studio.overlays.map(\.name).joined(separator: "、"),
                                          systemImage: "exclamationmark.triangle")
                                        .font(.system(size: 11.5)).foregroundStyle(DS.theme.keyframe).fixedSize(horizontal: false, vertical: true)
                                    Toggle(isOn: $studio.removeOverlays) {
                                        HStack(spacing: 6) { Text("AI 去掉（画面上红框处）").font(.system(size: 12.5, weight: .medium)); CostBadge(yuan: 0.13) }
                                    }
                                    .toggleStyle(.switch).controlSize(.small).disabled(studio.preparing)
                                }
                            }
                        }
                        StudioCard(title: "屏幕比例", icon: "aspectratio") {
                            Label(d.aspectText, systemImage: d.aspectMismatch ? "exclamationmark.triangle" : "checkmark.circle")
                                .font(.system(size: 11.5)).foregroundStyle(d.aspectMismatch ? DS.theme.keyframe : DS.theme.accentSolid)
                                .fixedSize(horizontal: false, vertical: true)
                            if d.aspectMismatch {
                                optionRow(.aiExtend, "AI 补全两侧", "延续原画把空出来的地方画满，原画部分不动", cost: 0.13)
                                optionRow(.crop, "裁切", "只保留和屏幕一样比例的一块，免费", cost: nil)
                            }
                        }
                    }
                    if !studio.prepStages.isEmpty {
                        StudioCard(title: "处理进度", icon: "gearshape.2") {
                            ForEach(Array(studio.prepStages.enumerated()), id: \.offset) { _, s in
                                HStack(spacing: 8) {
                                    if s.1 { Image(systemName: "checkmark.circle.fill").foregroundStyle(DS.theme.accentSolid) }
                                    else if studio.preparing { ProgressView().controlSize(.small) }
                                    else { Image(systemName: "circle").foregroundStyle(DS.theme.textSecondary) }
                                    Text(s.0).font(.system(size: 12)).foregroundStyle(DS.theme.textPrimary)
                                }
                            }
                            if let note = studio.project?.prepNote, !studio.preparing {
                                Text(note).font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary)
                            }
                        }
                    }
                    if let e = studio.prepError {
                        Text(e).font(.system(size: 11.5)).foregroundStyle(DS.theme.danger)
                    }
                    if studio.preparedImage == nil {
                        Button { studio.prepare() } label: {
                            HStack { Image(systemName: "wand.and.stars"); Text(studio.preparing ? "处理中…" : "一键适配") }.frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PrimaryButtonStyle()).disabled(studio.preparing)
                    } else {
                        Text("拖动画面上的分割线，对比「原图直接用」和「适配后」").font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary)
                        HStack {
                            Button("重新适配") { studio.prepare() }.buttonStyle(SecondaryButtonStyle(compact: true)).disabled(studio.preparing)
                            Spacer()
                            Button { studio.goToLayers() } label: { HStack { Text("下一步：拆分图层"); Image(systemName: "arrow.right") } }
                                .buttonStyle(PrimaryButtonStyle())
                        }
                    }
                }
                .padding(20)
            }
            .frame(width: 340)
            .background(DS.theme.bgPanel.opacity(0.45))
        }
    }

    /// 原图按 fit 摆进屏幕时，乱入框的位置
    private func overlayBoxes(_ img: CGSize, in box: CGSize) -> some View {
        let k = min(box.width / img.width, box.height / img.height)
        let w = img.width * k, h = img.height * k
        let ox = (box.width - w) / 2, oy = (box.height - h) / 2
        return ZStack(alignment: .topLeading) {
            ForEach(studio.overlays) { o in
                RoundedRectangle(cornerRadius: 3)
                    .stroke(Color.red, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                    .background(Color.red.opacity(0.12))
                    .frame(width: o.box.width * w, height: o.box.height * h)
                    .offset(x: ox + o.box.minX * w, y: oy + o.box.minY * h)
            }
        }
        .frame(width: box.width, height: box.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private var aspect: CGFloat {
        guard let p = studio.project else { return 1.6 }
        return p.screenWidth / p.screenHeight
    }

    private func tag(_ t: String, _ c: Color) -> some View {
        Text(t).font(.system(size: 11, weight: .semibold)).foregroundStyle(c)
            .padding(.horizontal, 8).padding(.vertical, 3).background(.black.opacity(0.45), in: Capsule())
    }

    private func diagRow(_ a: String, _ b: String) -> some View {
        HStack { Text(a).foregroundStyle(DS.theme.textSecondary); Spacer(); Text(b).foregroundStyle(DS.theme.textPrimary).monospacedDigit() }
            .font(.system(size: 12))
    }

    private func optionRow(_ mode: StudioController.FitMode, _ title: String, _ detail: String, cost: Double?) -> some View {
        Button { studio.fitMode = mode } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: studio.fitMode == mode ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(studio.fitMode == mode ? DS.theme.accentSolid : DS.theme.textSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack { Text(title).font(.system(size: 12.5, weight: .medium)); if let cost { CostBadge(yuan: cost) } }
                    Text(detail).font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(DS.theme.textPrimary)
            .padding(8)
            .background(studio.fitMode == mode ? DS.theme.bgSelected : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(studio.preparing)
    }
}
