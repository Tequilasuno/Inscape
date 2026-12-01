import SpriteKit
import SwiftUI

// 动效实验室 · 即梦式界面（2026-11-19 拍板，线框稿见规格「界面改版」节）
// 开始页（LabStartPage）：参考图 + 一句话 + 胶囊参数 + 风格模板 → 「开始」= AI 一键走完默认路径
// 工作台：顶栏（返回 / 撤销 / 先存着 / 设为壁纸）+ 左侧版本栏 + 中间画布（浮动工具条 + 教练小提示）+ 底部输入框 + 右侧栏（LabSidePanel）
// 步骤状态机仍在后台：右侧栏 / 输入框的每个操作都落到原步骤与引导任务上

struct LabView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var lab: LabController

    var body: some View {
        Group {
            if appState.isStudioPresented {
                StudioView(studio: appState.studio)
            } else if lab.onStartPage {
                LabStartPage(lab: lab)
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
            } else {
                VStack(spacing: 0) {
                    LabTopBar(lab: lab)
                    Divider().overlay(DS.theme.borderSubtle)
                    HStack(spacing: 0) {
                        VersionRail(lab: lab)
                            .frame(width: 92)
                            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
                        Divider().overlay(DS.theme.borderSubtle)
                        LabCanvasColumn(lab: lab)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        Divider().overlay(DS.theme.borderSubtle)
                        LabSidePanel(lab: lab)
                            .frame(width: 292)
                            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
                    }
                }
            }
        }
        .background(DS.theme.bgBase)
        .overlay(alignment: .bottom) {
            if let toast = lab.toast {
                Text(toast)
                    .font(.system(size: 12)).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(DS.theme.accentGradient, in: Capsule())
                    .padding(.bottom, 92)
                    .transition(.opacity)
            }
        }
        .onAppear { lab.startEmptyIfNeeded() }
        .sheet(isPresented: $lab.showLibraryPicker) {
            LibraryPicker(lab: lab)
        }
        .alert("AI 精细分层？", isPresented: $lab.pendingFineSplit) {
            Button("开始（约 ¥\(String(format: "%.2f", lab.fineSplitCost))）") { lab.confirmFineSplit() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("AI 会把人物拆成后发、身体、脸、几束前发，被挡住的地方自动补画，头发能更大幅度地飘。大约 20 秒；没成功不扣费。")
        }
        .alert("开启眨眼？", isPresented: Binding(get: { lab.pendingPaid != nil }, set: { if !$0 { lab.cancelPaid() } })) {
            Button("生成（约 ¥\(String(format: "%.2f", lab.behaviorCost(.blink) ?? 0.13))）") { lab.confirmPaid() }
            Button("取消", role: .cancel) { lab.cancelPaid() }
        } message: {
            Text("需要 AI 生成一张闭眼图，每张壁纸只收一次。生成失败不扣费。")
        }
    }
}

// MARK: - 顶栏

private struct LabTopBar: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var lab: LabController

    var body: some View {
        HStack(spacing: 10) {
            Button {
                appState.isLabPresented = false
            } label: {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(DS.theme.textSecondary)
            .help("返回")

            Text(lab.project.name.isEmpty ? "未命名" : lab.project.name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DS.theme.textPrimary)
                .lineLimit(1)
            if let t = lab.appliedTemplate {
                Text(t.label)
                    .font(.system(size: 10.5))
                    .foregroundStyle(DS.theme.textSecondary)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .overlay(Capsule().strokeBorder(DS.theme.borderSubtle))
            }

            Spacer(minLength: 8)

            Button { lab.undo() } label: { Label("撤销", systemImage: "arrow.uturn.backward").font(.system(size: 12)) }
                .buttonStyle(.plain)
                .foregroundStyle(lab.canUndo ? DS.theme.textPrimary : DS.theme.textSecondary.opacity(0.5))
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!lab.canUndo)
                .help("撤销（⌘Z）")
            Button { lab.previewPaused.toggle() } label: {
                Image(systemName: lab.previewPaused ? "play.fill" : "pause.fill").font(.system(size: 11))
            }
            .buttonStyle(.plain)
            .foregroundStyle(DS.theme.textSecondary)
            .help(lab.previewPaused ? "播放预览" : "暂停预览（省电）")
            Divider().frame(height: 16).overlay(DS.theme.borderSubtle)
            Button("先存着") { lab.saveOnly() }
                .buttonStyle(SecondaryButtonStyle(compact: true))
            Button("设为壁纸") { lab.applyToDesktop(appState: appState) }
                .buttonStyle(PrimaryButtonStyle(compact: true))
                .disabled(lab.isAutoRunning || lab.isAnalyzing)
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
    }
}

// MARK: - 版本栏

private struct VersionRail: View {
    @ObservedObject var lab: LabController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("版本").font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary)
                .padding(.horizontal, 10).padding(.top, 12)
            MaybeScroll {
                VStack(spacing: 8) {
                    ForEach(lab.versions.reversed()) { v in
                        let active = v.id == lab.activeVersionID
                        Button { lab.restoreVersion(v) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                ThumbnailImage(path: v.project.originalImagePath ?? v.project.background.imagePath)
                                    .frame(height: 42)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                Text(v.name)
                                    .font(.system(size: 10))
                                    .foregroundStyle(active ? DS.theme.textPrimary : DS.theme.textSecondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            .padding(4)
                            .background(active ? DS.theme.bgSelected : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(active ? DS.theme.accentSolid : DS.theme.borderSubtle,
                                                                                  lineWidth: active ? 1.5 : 1))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(v.date.formatted(date: .omitted, time: .shortened))
                    }
                }
                .padding(.horizontal, 8)
            }
            Spacer(minLength: 0)
            Button { lab.saveVersion() } label: {
                Label("存为版本", systemImage: "plus").font(.system(size: 10.5))
            }
            .buttonStyle(.plain)
            .foregroundStyle(DS.theme.accentSolid)
            .disabled(lab.activeVersionID != nil || lab.isAutoRunning)
            .padding(.horizontal, 10).padding(.bottom, 12)
        }
        .background(DS.theme.bgPanel.opacity(0.5))
    }
}

// MARK: - 画布列（画布 + 浮动工具条 + 教练小提示 + 底部输入框）

private struct LabCanvasColumn: View {
    @ObservedObject var lab: LabController
    @State private var comparing = false

    var body: some View {
        VStack(spacing: 12) {
            GeometryReader { geo in
                let size = fitted(geo.size)
                VStack {
                    Spacer(minLength: 0)
                    HStack {
                        Spacer(minLength: 0)
                        Group {
                            if lab.project.flow.currentStep == "framing", lab.hasImageBackground {
                                FramingCanvas(lab: lab, size: size)
                            } else {
                                LabCanvas(lab: lab, size: size, comparing: comparing)
                            }
                        }
                        .frame(width: size.width, height: size.height)
                        .overlay(alignment: .top) { GuideToolbar(lab: lab).padding(.top, 10) }
                        .overlay(alignment: .bottomLeading) { CoachHint(lab: lab) }
                        .overlay(alignment: .bottomTrailing) {
                            if lab.hasImageBackground, lab.guide == nil {
                                Text("按住对比原图")
                                    .font(.system(size: 10.5)).foregroundStyle(.white)
                                    .padding(.horizontal, 9).padding(.vertical, 4)
                                    .background(.black.opacity(0.45), in: Capsule())
                                    .onLongPressGesture(minimumDuration: 0.05, pressing: { comparing = $0 }, perform: {})
                                    .padding(10)
                            }
                        }
                        .overlay { BusyOverlay(lab: lab) }
                        Spacer(minLength: 0)
                    }
                    Spacer(minLength: 0)
                }
            }
            LabComposer(lab: lab)
                .frame(maxWidth: 760)
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
    }

    private func fitted(_ available: CGSize) -> CGSize {
        let w = min(available.width, available.height * 16 / 9)
        return CGSize(width: max(w, 10), height: max(w * 9 / 16, 10))
    }
}

/// 生成中：即梦式的进度卡（看图 / 拆人物 / 套推荐效果）
private struct BusyOverlay: View {
    @ObservedObject var lab: LabController

    var body: some View {
        if let text {
            ZStack {
                Color.black.opacity(0.35)
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small).tint(.white)
                    Text(text).font(.system(size: 12.5)).foregroundStyle(.white)
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.black.opacity(0.6), in: Capsule())
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    private var text: String? {
        if lab.isAnalyzing { return "AI 正在看图：找人物、天空、水面…" }
        if lab.isSplitting { return "正在把人物和背景分开…" }
        if lab.fineSplitInProgress { return "AI 正在拆分人物（约 20 秒）…" }
        if lab.isAutoRunning { return "正在套用推荐效果…" }
        return nil
    }
}

/// 教练小提示：画布左下角的一行字（不再是大气泡）
private struct CoachHint: View {
    @ObservedObject var lab: LabController

    var body: some View {
        if let line = lab.coach, !line.minor {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: icon(line.tone)).font(.system(size: 11))
                Text(line.text).font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(maxWidth: 380, alignment: .leading)
            .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 9))
            .padding(10)
            .allowsHitTesting(false)
            .id(line.text)
            .transition(.opacity)
        }
    }

    private func icon(_ t: LabController.CoachLine.Tone) -> String {
        switch t { case .info: return "hand.point.up.left"; case .warn: return "exclamationmark.circle"; case .done: return "checkmark.circle" }
    }
}

// MARK: - 浮动工具条（动手任务时出现在画布顶部；即梦的消除笔 / 局部重绘同款位置）

private struct GuideToolbar: View {
    @ObservedObject var lab: LabController

    var body: some View {
        if lab.project.flow.currentStep == "framing", lab.hasImageBackground {
            bar {
                hint("拖动取景框，框里就是桌面显示的部分")
                Button("恢复自动") {
                    lab.updateDraftFrame(FlowDefaults.framing(analysis: lab.analysis, presets: lab.presets))
                    lab.commitDraftFrame()
                }
                .buttonStyle(SecondaryButtonStyle(compact: true))
                Button("完成") { lab.goTo("finish") }.buttonStyle(PrimaryButtonStyle(compact: true))
            }
        } else if let g = lab.guide {
            guideBar(g)
        } else if lab.project.flow.currentStep == "layers" {
            layersBar
        }
    }

    @ViewBuilder
    private func guideBar(_ g: LabController.GuideSession) -> some View {
        switch g.id {
        case "markMaterial":
            if g.phase == .flow {
                bar {
                    hint("顺着水流方向拖一下（已画 \(g.strokes.count) 笔）")
                    Button("撤一笔") { lab.undoLastStroke() }.buttonStyle(SecondaryButtonStyle(compact: true)).disabled(g.strokes.isEmpty)
                    Button(g.strokes.isEmpty ? "按风向流" : "完成") { lab.finishFlow() }.buttonStyle(PrimaryButtonStyle(compact: true))
                }
            } else if g.phase == .anchor {
                bar {
                    hint("在布料固定的那一头点一下")
                    Button("跳过") { lab.finishMaterialGuideSkippingAnchor() }.buttonStyle(SecondaryButtonStyle(compact: true))
                }
            } else {
                VStack(spacing: 8) {
                    bar {
                        tools(LabController.RegionTool.allCases)
                        divider
                        Button("取消") { lab.cancelGuideKeepingList() }.buttonStyle(SecondaryButtonStyle(compact: true))
                        Button("完成这一处") { lab.finishMaterialGuide() }
                            .buttonStyle(PrimaryButtonStyle(compact: true))
                            .disabled(lab.regionCoverage <= 0 || (g.material ?? g.guessed) == nil)
                    }
                    if lab.regionCoverage > 0 {
                        let chosen = g.material ?? g.guessed
                        bar {
                            let pct = lab.regionCoverage * 100
                            hint("已选 \(pct < 1 ? "不到 1" : "\(Int(pct.rounded()))")%，这是：")
                            ForEach(Material.allCases) { m in
                                ToolChip(title: (lab.presets.materials[m.rawValue]?.label ?? m.rawValue)
                                         + (g.material == nil && g.guessed == m ? " · 猜" : ""),
                                         icon: MaterialCatalog.spec(m).icon, isOn: chosen == m) { lab.pickMaterial(m) }
                            }
                        }
                    }
                }
            }
        case "fixPersonMask":
            bar {
                tools([.brush, .erase])
                divider
                Button("取消") { lab.cancelGuideKeepingList() }.buttonStyle(SecondaryButtonStyle(compact: true))
                Button("改好了") { lab.finishPersonMaskGuide() }.buttonStyle(PrimaryButtonStyle(compact: true))
            }
        case "brushHair":
            bar {
                if g.phase == .anchor {
                    hint("在这缕头发的根部点一下（靠头的那头）")
                } else {
                    tools([.brush, .erase])
                    divider
                }
                Button("取消") { lab.cancelGuideKeepingList() }.buttonStyle(SecondaryButtonStyle(compact: true))
                if g.phase != .anchor {
                    Button("刷好了") { lab.finishHairStroke() }.buttonStyle(PrimaryButtonStyle(compact: true)).disabled(lab.regionCoverage <= 0)
                }
            }
        case "markEyes", "markRig", "markAccessory":
            let names: [String] = g.id == "markEyes" ? ["左眼中心", "右眼中心"]
                : g.id == "markRig" ? ["头顶", "下巴", "胸口", "腰"] : ["饰品", "它挂着的点"]
            bar {
                hint(g.taps.count < names.count ? "点一下：\(names[g.taps.count])（\(g.taps.count)/\(names.count)）" : "好了")
                Button("撤一个点") { lab.undoLastTap() }.buttonStyle(SecondaryButtonStyle(compact: true)).disabled(g.taps.isEmpty)
                Button("取消") { lab.cancelGuideKeepingList() }.buttonStyle(SecondaryButtonStyle(compact: true))
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var layersBar: some View {
        if lab.isSplitting {
            bar { hint("正在把人物分出来…") }
        } else {
            bar {
                hint(lab.splitError.map { "\($0)，先整张一起动" } ?? "人物和背景这样分对吗？")
                ForEach(FlowEngine.step("layers", lab.context)?.options ?? []) { o in
                    Button(o.id == "ok" ? "对" : o.id == "fix" ? "我刷一下" : "整张一起动") {
                        lab.choose(step: "layers", option: o)
                        if o.id != "fix" { lab.goTo("finish") }
                    }
                    .buttonStyle(o.id == "ok" ? AnyButtonStyle(PrimaryButtonStyle(compact: true)) : AnyButtonStyle(SecondaryButtonStyle(compact: true)))
                }
            }
        }
    }

    private func tools(_ list: [LabController.RegionTool]) -> some View {
        ForEach(list, id: \.self) { tool in
            ToolChip(title: LabSidePanel.toolName(tool), icon: LabSidePanel.toolIcon(tool), isOn: lab.regionTool == tool) {
                lab.regionTool = tool
            }
        }
    }

    private var divider: some View { Divider().frame(height: 18).overlay(DS.theme.borderSubtle) }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(DS.theme.textPrimary).lineLimit(1)
    }

    private func bar<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 8) { content() }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(DS.theme.bgPanelElevated, in: Capsule())
            .overlay(Capsule().strokeBorder(DS.theme.borderSubtle))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
    }
}

/// 两种按钮样式三目选一时用
struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: ButtonStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

/// 工具条里的小胶囊
struct ToolChip: View {
    let title: String
    let icon: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10.5))
                Text(title).font(.system(size: 11.5, weight: isOn ? .semibold : .regular))
            }
            .padding(.horizontal, 9).padding(.vertical, 4)
            .foregroundStyle(isOn ? DS.theme.accentSolid : DS.theme.textSecondary)
            .background(isOn ? DS.theme.bgSelected : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 底部输入框（即梦「继续说」；后台是原对话操作表）

private struct LabComposer: View {
    @ObservedObject var lab: LabController
    @State private var input = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            let shown = lab.chatOpen ? Array(lab.chatMessages.suffix(6)) : Array(lab.chatMessages.filter { $0.role == .assistant }.suffix(1))   // 教练提示已在画布左下角，收起时不重复
            if !shown.isEmpty || lab.isChatting {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(shown) { ChatLine(message: $0) }
                        if lab.isChatting {
                            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("想一下…").font(.system(size: 11)) }
                                .foregroundStyle(DS.theme.textSecondary)
                        }
                    }
                    Spacer(minLength: 8)
                    if lab.chatMessages.count > 1 {
                        Button(lab.chatOpen ? "收起" : "展开对话") { lab.chatOpen.toggle() }
                            .buttonStyle(.plain).font(.system(size: 10.5)).foregroundStyle(DS.theme.textSecondary)
                    }
                }
                .padding(.horizontal, 6)
            }
            HStack(spacing: 10) {
                Image(systemName: "sparkles").font(.system(size: 13)).foregroundStyle(DS.theme.accentSolid)
                TextField("继续说：水再慢一点、加点花瓣、让她眨眼、点哪里？", text: $input)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .onSubmit(send)
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(canSend ? AnyShapeStyle(DS.theme.accentGradient) : AnyShapeStyle(DS.theme.borderSubtle), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(DS.theme.bgPanel, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(DS.theme.borderSubtle))
        }
    }

    private var canSend: Bool { !input.trimmingCharacters(in: .whitespaces).isEmpty && !lab.isChatting }

    private func send() {
        guard canSend else { return }
        let text = input
        input = ""
        lab.sendChat(text)
    }
}

struct ChatLine: View {
    let message: LabChatMessage

    var body: some View {
        switch message.role {
        case .user:
            HStack { Spacer(minLength: 60)
                Text(message.text).font(.system(size: 12)).foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(DS.theme.accentGradient, in: RoundedRectangle(cornerRadius: 10))
            }
        case .assistant:
            Text(message.text).font(.system(size: 12)).foregroundStyle(DS.theme.textPrimary)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(DS.theme.bgSelected, in: RoundedRectangle(cornerRadius: 10))
        case .coach:
            Label(message.text, systemImage: "hand.point.up.left")
                .font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary)
        }
    }
}

// MARK: - 画布

/// 预览画布：所有叠加物与手势在同一坐标系（左上原点、像素=点），手势先于定位绑定（避免 bad case #4）
private struct LabCanvas: View {
    @ObservedObject var lab: LabController
    let size: CGSize
    let comparing: Bool
    @State private var boxStart: CGPoint?
    @State private var boxCurrent: CGPoint?

    var body: some View {
        let canvas = CGRect(origin: .zero, size: size)
        let imageFrame = lab.imageFrame(in: canvas)
        ZStack(alignment: .topLeading) {
            Color.black.frame(width: size.width, height: size.height)
            if let scene = lab.scene {
                SpriteView(scene: scene, preferredFramesPerSecond: 30)
                    .id(lab.sceneToken)
                    .frame(width: size.width, height: size.height)
            }
            if comparing, let image = lab.sourceNSImage {
                Image(nsImage: image).resizable()
                    .frame(width: imageFrame.width, height: imageFrame.height)
                    .offset(x: imageFrame.minX, y: imageFrame.minY)
            }
            if let overlay = lab.regionOverlay {
                Image(decorative: overlay, scale: 1).resizable()
                    .frame(width: imageFrame.width, height: imageFrame.height)
                    .offset(x: imageFrame.minX, y: imageFrame.minY)
                    .allowsHitTesting(false)
            }
            if let personOverlay = lab.personOverlay {
                Image(decorative: personOverlay, scale: 1).resizable()
                    .frame(width: imageFrame.width, height: imageFrame.height)
                    .offset(x: imageFrame.minX, y: imageFrame.minY)
                    .opacity(0.55)
                    .allowsHitTesting(false)
            }
            if let taps = lab.guide?.taps {
                ForEach(Array(taps.enumerated()), id: \.offset) { i, p in
                    Text("\(i + 1)").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(DS.theme.accentGradient, in: Circle())
                        .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                        .offset(x: imageFrame.minX + p.x * imageFrame.width - 9, y: imageFrame.minY + p.y * imageFrame.height - 9)
                        .allowsHitTesting(false)
                }
            }
            if let g = lab.guide, g.phase == .flow {
                FlowStrokes(strokes: g.strokes + (g.currentStroke.isEmpty ? [] : [g.currentStroke]), frame: imageFrame)
                    .allowsHitTesting(false)
            }
            if let pin = lab.guide?.anchor {
                Circle().fill(DS.theme.keyframe).frame(width: 12, height: 12)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                    .offset(x: imageFrame.minX + pin.x * imageFrame.width - 6, y: imageFrame.minY + pin.y * imageFrame.height - 6)
                    .allowsHitTesting(false)
            }
            if let start = boxStart, let current = boxCurrent {
                let r = CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                               width: abs(current.x - start.x), height: abs(current.y - start.y))
                Rectangle().strokeBorder(DS.theme.keyframe, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                    .allowsHitTesting(false)
            }
            if lab.guide != nil {
                regionHitLayer(imageFrame: imageFrame)
            } else if lab.editingAtmosphere, let id = lab.selectedAtmosphereID,
                      let effect = lab.project.atmosphere.first(where: { $0.id == id }) {
                AtmosphereRegionBox(lab: lab, effect: effect, canvasSize: size)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DS.theme.borderSubtle))
    }

    private func regionHitLayer(imageFrame: CGRect) -> some View {
        let anchorPhase = lab.guide?.phase == .anchor
        return Color.clear
            .contentShape(Rectangle())
            .frame(width: size.width, height: size.height)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard !anchorPhase else { return }
                        switch lab.regionTool {
                        case .box:
                            if boxStart == nil { boxStart = value.startLocation }
                            boxCurrent = value.location
                        case .brush, .erase:
                            lab.regionInput(normalized(value.location, in: imageFrame), ended: false)
                        case .wand:
                            break
                        }
                    }
                    .onEnded { value in
                        if !anchorPhase, lab.regionTool == .box {
                            let a = normalized(value.startLocation, in: imageFrame), b = normalized(value.location, in: imageFrame)
                            lab.regionBox(CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)))
                            boxStart = nil; boxCurrent = nil
                        } else {
                            lab.regionInput(normalized(value.location, in: imageFrame), ended: true)
                        }
                    }
            )
    }

    private func normalized(_ p: CGPoint, in frame: CGRect) -> CGPoint {
        CGPoint(x: min(max((p.x - frame.minX) / frame.width, 0), 1),
                y: min(max((p.y - frame.minY) / frame.height, 0), 1))
    }
}

/// 流向笔画：折线 + 末端箭头（图片归一化坐标 → 画布）
private struct FlowStrokes: View {
    let strokes: [[NormPoint]]
    let frame: CGRect

    var body: some View {
        Canvas { ctx, _ in
            for stroke in strokes where stroke.count >= 2 {
                let pts = stroke.map { CGPoint(x: frame.minX + $0.x * frame.width, y: frame.minY + $0.y * frame.height) }
                var path = Path()
                path.addLines(pts)
                ctx.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                ctx.stroke(path, with: .color(DS.theme.accentStart), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                guard let tip = pts.last else { continue }
                let from = pts[max(0, pts.count - 4)]
                let ang = atan2(tip.y - from.y, tip.x - from.x)
                var head = Path()
                head.move(to: CGPoint(x: tip.x - 12 * cos(ang - 0.45), y: tip.y - 12 * sin(ang - 0.45)))
                head.addLine(to: tip)
                head.addLine(to: CGPoint(x: tip.x - 12 * cos(ang + 0.45), y: tip.y - 12 * sin(ang + 0.45)))
                ctx.stroke(head, with: .color(DS.theme.accentStart), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

/// 取景：整图（适应画布）+ 可拖动 / 缩放的 16:9 取景框（规格 §4.2）
private struct FramingCanvas: View {
    @ObservedObject var lab: LabController
    let size: CGSize
    @State private var dragOrigin: NormRect?

    var body: some View {
        let img = imageRect
        let f = lab.draftFrame ?? NormRect(x: 0, y: 0, width: 1, height: 1)
        let frame = CGRect(x: img.minX + f.x * img.width, y: img.minY + f.y * img.height,
                           width: f.width * img.width, height: f.height * img.height)
        ZStack(alignment: .topLeading) {
            Color.black.frame(width: size.width, height: size.height)
            if let image = lab.sourceNSImage {
                Image(nsImage: image).resizable()
                    .frame(width: img.width, height: img.height)
                    .offset(x: img.minX, y: img.minY)
                    .opacity(0.45)
                // 遮罩必须在 offset 之前：offset 只移动绘制、不移动布局，之后再 mask 会按未偏移的坐标裁
                Image(nsImage: image).resizable()
                    .frame(width: img.width, height: img.height)
                    .mask(Rectangle().frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX - img.minX, y: frame.minY - img.minY)
                        .frame(width: img.width, height: img.height, alignment: .topLeading))
                    .offset(x: img.minX, y: img.minY)
            }
            Rectangle()
                .strokeBorder(.white, lineWidth: 2)
                .contentShape(Rectangle())
                .frame(width: frame.width, height: frame.height)
                .gesture(DragGesture().onChanged { v in move(v.translation, resize: false, img: img) }.onEnded { _ in end() })
                .offset(x: frame.minX, y: frame.minY)
            RoundedRectangle(cornerRadius: 3).fill(.white)
                .frame(width: 14, height: 14)
                .gesture(DragGesture().onChanged { v in move(v.translation, resize: true, img: img) }.onEnded { _ in end() })
                .offset(x: frame.maxX - 7, y: frame.maxY - 7)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DS.theme.borderSubtle))
    }

    /// 整图在画布中的适应位置
    private var imageRect: CGRect {
        let a = lab.imageAspect
        let w = min(size.width, size.height * a), h = w / a
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    private func move(_ t: CGSize, resize: Bool, img: CGRect) {
        let origin = dragOrigin ?? lab.draftFrame ?? NormRect(x: 0, y: 0, width: 1, height: 1)
        if dragOrigin == nil { dragOrigin = origin }
        var r = origin
        if resize {
            // 保持 16:9：高度（归一化）= 宽度 × 图宽高比 × 9/16
            let k = Double(lab.imageAspect) * 9 / 16
            var w = origin.width + t.width / img.width
            w = min(max(w, 0.2), 1 - origin.x, (1 - origin.y) / k)
            r.width = w
            r.height = w * k
        } else {
            r.x = min(max(origin.x + t.width / img.width, 0), 1 - origin.width)
            r.y = min(max(origin.y + t.height / img.height, 0), 1 - origin.height)
        }
        lab.updateDraftFrame(r)
    }

    private func end() {
        dragOrigin = nil
        lab.commitDraftFrame()
    }
}

/// 氛围区域框：拖框身移动、拖右下角缩放（坐标 = 画布归一化，原点左上）；松手才入撤销栈
private struct AtmosphereRegionBox: View {
    @ObservedObject var lab: LabController
    let effect: AtmosphereEffect
    let canvasSize: CGSize
    @State private var dragOrigin: NormRect?

    var body: some View {
        let r = effect.region
        let frame = CGRect(x: r.x * canvasSize.width, y: r.y * canvasSize.height,
                           width: r.width * canvasSize.width, height: r.height * canvasSize.height)
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(DS.theme.accentStart.opacity(0.08))
                .overlay(Rectangle().strokeBorder(DS.theme.keyframe, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                .contentShape(Rectangle())
                .gesture(DragGesture().onChanged { v in move(v.translation, resize: false) }.onEnded { _ in end() })
            Text("\(LabController.atmosphereName(effect.kind)) · 拖动调整位置")
                .font(.system(size: 10)).foregroundStyle(.white)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(DS.theme.accentStart, in: RoundedRectangle(cornerRadius: 5))
                .offset(y: frame.minY > 22 ? -20 : 4)
                .allowsHitTesting(false)
            RoundedRectangle(cornerRadius: 2).fill(.white)
                .frame(width: 10, height: 10)
                .offset(x: frame.width - 5, y: frame.height - 5)
                .gesture(DragGesture().onChanged { v in move(v.translation, resize: true) }.onEnded { _ in end() })
        }
        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .offset(x: frame.minX, y: frame.minY)
    }

    private func move(_ t: CGSize, resize: Bool) {
        let origin = dragOrigin ?? effect.region
        if dragOrigin == nil { dragOrigin = origin }
        let dx = t.width / canvasSize.width, dy = t.height / canvasSize.height
        var e = origin
        if resize {
            e.width = min(max(origin.width + dx, 0.08), 1 - origin.x)
            e.height = min(max(origin.height + dy, 0.06), 1 - origin.y)
        } else {
            e.x = min(max(origin.x + dx, 0), 1 - origin.width)
            e.y = min(max(origin.y + dy, 0), 1 - origin.height)
        }
        lab.liveMoveAtmosphere(effect.id, region: e)
    }

    private func end() {
        dragOrigin = nil
        lab.endAtmosphereDrag(effect.id)
    }
}

// MARK: - 共用小组件

/// 离屏截图（自测）时不用 ScrollView：ImageRenderer 不画滚动视图的内容
private struct LabStaticLayoutKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var labStaticLayout: Bool {
        get { self[LabStaticLayoutKey.self] }
        set { self[LabStaticLayoutKey.self] = newValue }
    }
}

struct MaybeScroll<Content: View>: View {
    @Environment(\.labStaticLayout) private var isStatic
    @ViewBuilder let content: Content
    var body: some View {
        if isStatic { VStack(alignment: .leading, spacing: 0) { content; Spacer(minLength: 0) } } else { ScrollView { content } }
    }
}

/// 图库选择：开始页里 = 填参考图槽；工作台里 = 换图重开
struct LibraryPicker: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var lab: LabController
    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("选一张图").font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("导入新图…") { appState.presentImportPanel() }.buttonStyle(SecondaryButtonStyle(compact: true))
                Button("取消") { lab.showLibraryPicker = false }.buttonStyle(SecondaryButtonStyle(compact: true))
            }
            ScrollView {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(appState.localWallpapers) { w in
                        Button {
                            lab.showLibraryPicker = false
                            if lab.onStartPage {
                                lab.startImage = w
                                lab.startSolid = nil
                            } else {
                                appState.makeDynamic(w)
                            }
                        } label: {
                            ThumbnailImage(path: w.imagePath)
                                .frame(height: 90)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DS.theme.borderSubtle))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 640, height: 480)
        .background(DS.theme.bgBase)
    }
}

struct ThumbnailImage: View {
    let path: String?
    var body: some View {
        if let path, let image = NSImage(contentsOfFile: path) {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).frame(maxWidth: .infinity).clipped()
        } else {
            LinearGradient(colors: [Color(hex: 0x1A1430), Color(hex: 0x3A2552)], startPoint: .top, endPoint: .bottom)
        }
    }
}

/// 纯色 / 渐变背景预设：暗色、饱和为主（最衬氛围，v3 规格 §四）
struct BackgroundSwatches: View {
    static let presets: [(UInt32, UInt32)] = [(0x000000, 0x000000), (0x1A1430, 0x3A2552), (0x0B1E3A, 0x1F4E79),
                                              (0x2A0F1E, 0x6B1E3C), (0x0F2A22, 0x1E5A48), (0x2B1A0E, 0x7A4A1E)]
    let pick: (UInt32, UInt32) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(Self.presets.enumerated()), id: \.offset) { _, p in
                Button { pick(p.0, p.1) } label: {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(LinearGradient(colors: [Color(hex: p.0), Color(hex: p.1)], startPoint: .top, endPoint: .bottom))
                        .frame(width: 30, height: 22)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DS.theme.borderSubtle))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct CostBadge: View {
    let yuan: Double
    var body: some View {
        Text(String(format: "¥%.2f", yuan))
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(DS.theme.keyframe)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(DS.theme.keyframe.opacity(0.5)))
    }
}
