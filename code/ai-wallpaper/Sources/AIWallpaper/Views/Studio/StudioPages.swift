import SpriteKit
import SwiftUI

// MARK: - ② 拆分图层

struct LayersPage: View {
    @ObservedObject var studio: StudioController
    private let examples = ["人物", "头发", "天空", "前景的花", "招牌和灯", "树"]

    var body: some View {
        HStack(spacing: 0) {
            GeometryReader { geo in
                let aspect = (studio.project.map { $0.screenWidth / $0.screenHeight }) ?? 1.6
                let w = min(geo.size.width, geo.size.height * aspect), h = w / aspect
                ZStack(alignment: .topLeading) {
                    if let img = studio.preparedImage { Image(nsImage: img).resizable().frame(width: w, height: h) }
                    if let o = studio.overlay { Image(decorative: o, scale: 1).resizable().frame(width: w, height: h).allowsHitTesting(false) }
                    ForEach(studio.candidates) { c in
                        if let b = c.mask.boundingBox() {
                            Text(c.name + (c.confirmed ? " ✓" : ""))
                                .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(Color(nsColor: c.color).opacity(0.9), in: Capsule())
                                .offset(x: b.minX * w, y: max(0, b.minY * h - 22))
                                .allowsHitTesting(false)
                        }
                    }
                    if studio.editingID != nil {
                        Color.clear.contentShape(Rectangle()).frame(width: w, height: h)
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged { v in studio.canvasInput(CGPoint(x: v.location.x / w, y: v.location.y / h), ended: false) }
                                .onEnded { v in studio.canvasInput(CGPoint(x: v.location.x / w, y: v.location.y / h), ended: true) })
                    }
                    if studio.detecting || studio.splitting {
                        ZStack {
                            Color.black.opacity(0.35)
                            VStack(spacing: 10) {
                                ProgressView().controlSize(.large).tint(.white)
                                Text(studio.splitting ? (studio.splitStage ?? "正在拆分图层…") : "AI 正在找「\(studio.describe)」…")
                                    .font(.system(size: 13)).foregroundStyle(.white)
                            }
                        }
                        .frame(width: w, height: h)
                    }
                }
                .frame(width: w, height: h)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DS.theme.borderSubtle))
                .overlay(alignment: .top) {
                    if let id = studio.editingID, let c = studio.candidates.first(where: { $0.id == id }) {
                        HStack(spacing: 8) {
                            Text("正在改「\(c.name)」").font(.system(size: 12)).foregroundStyle(DS.theme.textPrimary)
                            ForEach(StudioController.Tool.allCases, id: \.self) { t in
                                ToolChip(title: t.label, icon: t.icon, isOn: studio.tool == t) { studio.tool = t }
                            }
                            Button("完成") { studio.editingID = nil }.buttonStyle(PrimaryButtonStyle(compact: true))
                        }
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(DS.theme.bgPanelElevated, in: Capsule())
                        .overlay(Capsule().strokeBorder(DS.theme.borderSubtle))
                        .padding(.top, 10)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(24)

            MaybeScroll {
                VStack(alignment: .leading, spacing: 14) {
                    Text("哪些东西要单独动？").font(.system(size: 18, weight: .semibold)).foregroundStyle(DS.theme.textPrimary)
                    Text("用一句话说就行，AI 会把它们找出来。认不准可以用画笔改，或者自己圈。")
                        .font(.system(size: 11.5)).foregroundStyle(DS.theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        TextField("比如：女孩、她的头发、霓虹招牌", text: $studio.describe)
                            .textFieldStyle(.plain).font(.system(size: 13))
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .background(DS.theme.bgPanel, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DS.theme.borderSubtle))
                            .onSubmit { studio.detect() }
                        Button { studio.detect() } label: { Image(systemName: "sparkles") }
                            .buttonStyle(PrimaryButtonStyle(compact: true)).disabled(studio.detecting)
                    }
                    FlowChips(items: examples) { studio.describe = studio.describe.isEmpty ? $0 : studio.describe + "、" + $0 }
                    if let e = studio.detectError { Text(e).font(.system(size: 11.5)).foregroundStyle(DS.theme.keyframe) }
                    if !studio.candidates.isEmpty {
                        StudioCard(title: "认出来的（\(studio.candidates.count)）", icon: "square.3.layers.3d") {
                            ForEach(studio.candidates) { c in candidateRow(c) }
                        }
                    }
                    Button { studio.addManual() } label: { Label("没认对？自己圈一个", systemImage: "lasso") }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                    if !studio.occluderNames.isEmpty {
                        StudioCard(title: "挡在前面的东西", icon: "square.2.layers.3d.top.filled") {
                            Text("「\(studio.occluderNames.joined(separator: "、"))」挡在主体前面、和它粘在一起。直接拆的话，主体一动，前面的东西就会被切断、露馅。")
                                .font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                            Toggle(isOn: $studio.peelOccluders) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) { Text("单独做成最前面一层").font(.system(size: 12.5, weight: .medium)); CostBadge(yuan: 0.13) }
                                    Text("AI 先把它拿掉、补全被挡住的手指和背景，再把它完整地放回最前面").font(.system(size: 10.5))
                                        .foregroundStyle(DS.theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .toggleStyle(.switch).controlSize(.small)
                        }
                    }
                    Toggle(isOn: $studio.aiInpaint) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) { Text("AI 补底").font(.system(size: 12.5, weight: .medium)); CostBadge(yuan: 0.13) }
                            Text("被挡住的地方用 AI 补画，前面的东西动起来露出的背景更真实（多等约 20 秒）")
                                .font(.system(size: 10.5)).foregroundStyle(DS.theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .toggleStyle(.switch).controlSize(.small)
                    Button { studio.split() } label: {
                        HStack { Image(systemName: "square.3.layers.3d.down.right"); Text(studio.splitting ? "拆分中…" : "拆分图层") }.frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButtonStyle()).disabled(!studio.canSplit)
                    Text("拆分后，被前面挡住的背景会自动补全，前面的东西动起来也不会露出空洞。")
                        .font(.system(size: 10.5)).foregroundStyle(DS.theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(20)
            }
            .frame(width: 340)
            .background(DS.theme.bgPanel.opacity(0.45))
        }
    }

    private func candidateRow(_ c: StudioController.Candidate) -> some View {
        HStack(spacing: 8) {
            Circle().fill(Color(nsColor: c.color)).frame(width: 10, height: 10)
            TextField("", text: Binding(get: { c.name }, set: { studio.rename(c.id, $0) }))
                .textFieldStyle(.plain).font(.system(size: 12.5))
            Text(c.source).font(.system(size: 9.5)).foregroundStyle(DS.theme.textSecondary)
            Spacer(minLength: 4)
            Button { studio.confirm(c.id) } label: {
                Image(systemName: c.confirmed ? "checkmark.circle.fill" : "checkmark.circle").font(.system(size: 14))
                    .foregroundStyle(c.confirmed ? DS.theme.accentSolid : DS.theme.textSecondary)
            }.buttonStyle(.plain).help("认对了")
            Button { studio.beginEdit(c.id) } label: {
                Image(systemName: "paintbrush.pointed").font(.system(size: 12))
                    .foregroundStyle(studio.editingID == c.id ? DS.theme.accentSolid : DS.theme.textSecondary)
            }.buttonStyle(.plain).help("微调")
            Button { studio.remove(c.id) } label: { Image(systemName: "xmark").font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary) }
                .buttonStyle(.plain).help("不要这个")
        }
        .padding(.vertical, 3)
    }
}

/// 换行排列的小胶囊
struct FlowChips: View {
    let items: [String]
    let tap: (String) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(items, id: \.self) { s in
                Button { tap(s) } label: {
                    Text(s).font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .overlay(Capsule().strokeBorder(DS.theme.borderSubtle))
                }.buttonStyle(.plain)
            }
        }
    }
}

// MARK: - ③ 动效与图层

struct EffectsPage: View {
    @ObservedObject var studio: StudioController

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                MacScreenMockup(aspect: aspect) {
                    ZStack {
                        Color.black
                        if let scene = studio.scene {
                            SpriteView(scene: scene, preferredFramesPerSecond: 30).id(studio.sceneToken)
                        }
                        // 拆完：在「屏幕」里把图层炸开（屏幕尺寸确定，天然居中、裁切）
                        if studio.justSplit { ExplodedLayers(studio: studio).transition(.opacity) }
                    }
                }
                .padding(28)
            }
            .overlay(alignment: .bottom) {
                Label("移动鼠标试试：前后图层会错开，有景深", systemImage: "cursorarrow.motionlines")
                    .font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary).padding(.bottom, 8)
            }
            .frame(maxWidth: .infinity)

            MaybeScroll {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("图层").font(.system(size: 18, weight: .semibold)).foregroundStyle(DS.theme.textPrimary)
                        Spacer()
                        addMenu
                    }
                    Text("越靠上越在前面，会挡住下面的。").font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary)
                    VStack(spacing: 6) {
                        ForEach((studio.project?.layers ?? []).reversed()) { l in layerRow(l) }
                    }
                    if let l = studio.selectedLayer { inspector(l) }
                }
                .padding(20)
            }
            .frame(width: 350)
            .background(DS.theme.bgPanel.opacity(0.45))
        }
    }

    private var aspect: CGFloat { (studio.project.map { $0.screenWidth / $0.screenHeight }) ?? 1.6 }

    private var addMenu: some View {
        Menu {
            Section("飘落特效") {
                ForEach([AtmosphereKind.petals, .leaves, .bamboo, .clouds, .fog], id: \.self) { k in
                    Button(LabController.atmosphereName(k)) { studio.addParticles(k) }
                }
                Button("流星（素材待提供）") {}.disabled(true)
                Button("雪花（素材待提供）") {}.disabled(true)
                Button("萤火虫（素材待提供）") {}.disabled(true)
            }
            Section("边框") {
                Button("导入边框图片…") { studio.importBorder(scroll: false) }
                Button("导入滚动花边…") { studio.importBorder(scroll: true) }
            }
        } label: {
            Label("添加图层", systemImage: "plus").font(.system(size: 12))
        }
        .menuStyle(.borderlessButton).fixedSize()
    }

    private func layerRow(_ l: StudioLayer) -> some View {
        let selected = studio.selectedLayerID == l.id
        return HStack(spacing: 8) {
            ZStack {
                if l.kind == .particles {
                    Image(systemName: l.particle.map(LabController.atmosphereIcon) ?? "sparkles").font(.system(size: 14)).foregroundStyle(DS.theme.accentSolid)
                } else {
                    ThumbnailImage(path: l.imagePath)
                }
            }
            .frame(width: 44, height: 30).background(Color.black.opacity(0.4)).clipShape(RoundedRectangle(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 2) {
                Text(l.name).font(.system(size: 12.5, weight: selected ? .semibold : .regular)).foregroundStyle(DS.theme.textPrimary).lineLimit(1)
                Text(summary(l)).font(.system(size: 10)).foregroundStyle(DS.theme.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if l.kind != .background {
                VStack(spacing: 0) {
                    Button { studio.move(l.id, up: true) } label: { Image(systemName: "chevron.up").font(.system(size: 9, weight: .bold)) }.buttonStyle(.plain)
                    Button { studio.move(l.id, up: false) } label: { Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)) }.buttonStyle(.plain)
                }
                .foregroundStyle(DS.theme.textSecondary)
            }
            Button { studio.update(l.id) { $0.visible.toggle() } } label: {
                Image(systemName: l.visible ? "eye" : "eye.slash").font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary)
            }.buttonStyle(.plain)
        }
        .padding(7)
        .background(selected ? DS.theme.bgSelected : .clear, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? DS.theme.accentSolid : DS.theme.borderSubtle))
        .contentShape(Rectangle())
        .onTapGesture { studio.selectedLayerID = l.id }
    }

    private func summary(_ l: StudioLayer) -> String {
        if l.kind == .particles { return "飘落特效" }
        let e = l.effects.map(\.kind.label)
        return (l.kind == .background ? "背景 · " : l.kind == .border ? "边框 · " : "") + (e.isEmpty ? "不动" : e.joined(separator: "、"))
    }

    @ViewBuilder
    private func inspector(_ l: StudioLayer) -> some View {
        StudioCard(title: "「\(l.name)」怎么动", icon: "slider.horizontal.3") {
            if l.kind == .particles {
                slider("密度", l.particleDensity) { v in studio.update(l.id) { $0.particleDensity = v } }
                slider("速度", l.particleSpeed) { v in studio.update(l.id) { $0.particleSpeed = v } }
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(StudioEffect.Kind.allCases.filter { $0.fits(l.kind) }, id: \.self) { k in
                        let on = l.effects.contains { $0.kind == k }
                        Button { studio.toggleEffect(k, on: l.id) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: k.icon).font(.system(size: 11))
                                Text(k.label).font(.system(size: 12))
                                Spacer(minLength: 0)
                                if on { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)) }
                            }
                            .foregroundStyle(on ? DS.theme.accentSolid : DS.theme.textPrimary)
                            .padding(.horizontal, 9).padding(.vertical, 7)
                            .background(on ? DS.theme.bgSelected : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? DS.theme.accentSolid.opacity(0.7) : DS.theme.borderSubtle))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).help(k.detail)
                    }
                }
                if studio.blinkingLayer == l.id {
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text("AI 正在画闭眼…（约 20 秒）").font(.system(size: 11)) }
                        .foregroundStyle(DS.theme.textSecondary)
                }
                ForEach(l.effects) { e in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(e.kind.label).font(.system(size: 11, weight: .medium)).foregroundStyle(DS.theme.textSecondary)
                        if e.kind == .blink {
                            slider("频率", e.speed) { v in studio.setEffect(e.kind, on: l.id, speed: v) }
                        } else {
                            slider("幅度", e.strength) { v in studio.setEffect(e.kind, on: l.id, strength: v) }
                            slider("速度", e.speed) { v in studio.setEffect(e.kind, on: l.id, speed: v) }
                        }
                    }
                    .padding(.top, 4)
                }
            }
            if l.kind == .background, l.localFillPath != nil {
                backgroundFill(l)
            }
            if l.kind != .border {
                slider("景深（跟鼠标错开的程度）", l.depth) { v in studio.update(l.id) { $0.depth = v } }
            }
            if l.kind != .background {
                Button(role: .destructive) { studio.removeLayer(l.id) } label: { Label("删除这一层", systemImage: "trash").font(.system(size: 11)) }
                    .buttonStyle(.plain).foregroundStyle(DS.theme.danger)
            }
        }
    }

    /// 背景：本机补 / AI 补 切换 + 用 AI 重新补
    @ViewBuilder private func backgroundFill(_ l: StudioLayer) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("被挡住的地方怎么补").font(.system(size: 11, weight: .medium)).foregroundStyle(DS.theme.textSecondary)
            if l.aiFillPath != nil {
                Picker("", selection: Binding(get: { l.imagePath == l.aiFillPath }, set: { studio.useBackgroundFill(ai: $0) })) {
                    Text("本机补").tag(false)
                    Text("AI 补").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            Button { studio.fillBackgroundWithAI() } label: {
                HStack(spacing: 6) {
                    if studio.inpainting { ProgressView().controlSize(.small) } else { Image(systemName: "wand.and.stars") }
                    Text(studio.inpainting ? "AI 正在补画…" : (l.aiFillPath == nil ? "用 AI 补底" : "让 AI 重新补一次"))
                    CostBadge(yuan: 0.13)
                }
            }
            .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(studio.inpainting)
        }
        .padding(.top, 4)
    }

    private func slider(_ title: String, _ value: Double, _ set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary).frame(width: title.count > 4 ? 150 : 34, alignment: .leading)
            Slider(value: Binding(get: { value }, set: set), in: 0...1).controlSize(.small)
        }
    }
}

/// 拆完的「图层炸开」：各层按原位置叠着 → 以中间为轴前后错开、倾斜展开（每层一块玻璃底板 + 层名）
private struct ExplodedLayers: View {
    @ObservedObject var studio: StudioController
    @State private var spread = false

    var body: some View {
        GeometryReader { geo in
            let layers = (studio.project?.layers ?? []).filter { $0.imagePath != nil }
            let n = layers.count
            let aspect = (studio.project.map { $0.screenWidth / $0.screenHeight }) ?? 1.6
            let w = spreadSize(geo.size, aspect).width, h = spreadSize(geo.size, aspect).height
            ZStack {
                Color.black.opacity(0.82)
                ZStack {
                    ForEach(Array(layers.enumerated()), id: \.element.id) { i, l in
                        let r = l.rect.cgRect
                        let k = CGFloat(i) - CGFloat(n - 1) / 2
                        ZStack(alignment: .topLeading) {
                            RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(l.kind == .background ? 0 : 0.05))
                            ThumbnailImage(path: l.imagePath)
                                .frame(width: r.width * w, height: r.height * h)
                                .position(x: r.midX * w, y: r.midY * h)
                            RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(spread ? 0.55 : 0), lineWidth: 1)
                            Text(l.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(DS.theme.accentGradient, in: Capsule())
                                .offset(x: 8, y: -26)
                                .opacity(spread ? 1 : 0)
                        }
                        .frame(width: w, height: h)
                        .offset(x: spread ? k * 70 : 0, y: spread ? -k * 52 : 0)
                        .zIndex(Double(i))
                    }
                }
                .frame(width: w, height: h)
                .rotation3DEffect(.degrees(spread ? 22 : 0), axis: (x: 0.2, y: -1, z: 0), perspective: 0.8)
                .scaleEffect(spread ? 0.86 : 1)
                .offset(x: spread ? w * 0.06 : 0, y: spread ? -geo.size.height * 0.03 : 0)     // 透视会把投影推向左侧，补回来
                VStack {
                    Spacer()
                    Text("拆成了 \(n) 层，被挡住的地方已经补好").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    Button { withAnimation(.easeInOut(duration: 0.6)) { studio.dismissExplode() } } label: {
                        HStack { Text("开始加动效"); Image(systemName: "arrow.right") }
                    }
                    .buttonStyle(PrimaryButtonStyle()).padding(.top, 6).padding(.bottom, 36)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .onAppear { withAnimation(.spring(response: 1.3, dampingFraction: 0.78).delay(0.35)) { spread = true } }
        }
    }

    /// 合拢时铺满屏幕（和下面的预览重合），展开时缩小
    private func spreadSize(_ s: CGSize, _ aspect: CGFloat) -> CGSize {
        let w = min(s.width, s.height * aspect) * (spread ? 0.62 : 1)
        return CGSize(width: w, height: w / aspect)
    }
}

// MARK: - ④ 应用

struct DonePage: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var studio: StudioController

    var body: some View {
        HStack(spacing: 0) {
            MacScreenMockup(aspect: (studio.project.map { $0.screenWidth / $0.screenHeight }) ?? 1.6) {
                ZStack { Color.black; if let scene = studio.scene { SpriteView(scene: scene, preferredFramesPerSecond: 30).id(studio.sceneToken) } }
            }
            .padding(28)
            .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 14) {
                Label("已经是你的桌面了", systemImage: "checkmark.seal.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(DS.theme.accentSolid)
                if let p = studio.project {
                    StudioCard(title: "这张壁纸", icon: "info.circle") {
                        row("分辨率", "\(Int(p.screenWidth)) × \(Int(p.screenHeight))（屏幕原生）")
                        row("图层", "\(p.layers.count) 层")
                        row("动效", "\(p.layers.reduce(0) { $0 + $1.effects.count + ($1.kind == .particles ? 1 : 0) }) 个")
                        row("帧率", "30 fps，有窗口挡住时自动暂停")
                        row("显存", String(format: "约 %.0f MB", studio.memoryEstimateMB))
                    }
                }
                HStack {
                    Button("回去再改") { studio.step = .effects }.buttonStyle(SecondaryButtonStyle(compact: true))
                    Spacer()
                    Button("完成") { appState.isStudioPresented = false }.buttonStyle(PrimaryButtonStyle(compact: true))
                }
                Spacer()
            }
            .padding(20)
            .frame(width: 340)
            .background(DS.theme.bgPanel.opacity(0.45))
        }
    }

    private func row(_ a: String, _ b: String) -> some View {
        HStack { Text(a).foregroundStyle(DS.theme.textSecondary); Spacer(); Text(b).foregroundStyle(DS.theme.textPrimary) }.font(.system(size: 12))
    }
}
