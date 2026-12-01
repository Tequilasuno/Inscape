import SwiftUI

// 工作台右侧栏（即梦式：选中结果后右边一列工具）：风格 / 会动的地方 / 人物 / 氛围 / 画面
// 需要动手的操作都只是「开始任务」，具体工具出现在画布顶部的浮动工具条上

struct LabSidePanel: View {
    @ObservedObject var lab: LabController

    var body: some View {
        MaybeScroll {
            VStack(alignment: .leading, spacing: 20) {
                StyleSection(lab: lab)
                RegionsSection(lab: lab)
                if lab.project.person != nil || lab.imageHasPerson { PersonSection(lab: lab) }
                AtmosphereSection(lab: lab)
                PictureSection(lab: lab)
                if let spent = lab.project.person?.spentYuan, spent > 0 {
                    Text(String(format: "这张壁纸已花 ¥%.2f / 上限 ¥%.0f", spent, lab.budgetCap))
                        .font(.system(size: 10.5)).foregroundStyle(DS.theme.textSecondary)
                }
            }
            .padding(16)
        }
        .background(DS.theme.bgPanel)
    }

    static func toolName(_ t: LabController.RegionTool) -> String {
        switch t { case .wand: return "点选"; case .box: return "框选"; case .brush: return "画笔"; case .erase: return "橡皮" }
    }
    static func toolIcon(_ t: LabController.RegionTool) -> String {
        switch t { case .wand: return "wand.and.rays"; case .box: return "rectangle.dashed"; case .brush: return "paintbrush"; case .erase: return "eraser" }
    }
}

private struct SectionHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(DS.theme.textPrimary)
            Spacer()
            trailing
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(title: String) { self.init(title: title) { EmptyView() } }
}

/// 列表行：细描边
private struct PanelRow<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 8) { content }
            .font(.system(size: 12))
            .foregroundStyle(DS.theme.textPrimary)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DS.theme.borderSubtle))
    }
}

/// 胶囊下拉：「感觉 · 自然 ▾」
struct PillMenu: View {
    let title: String
    let value: String
    let options: [(id: String?, label: String)]
    let select: (String?) -> Void

    var body: some View {
        Menu {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                Button(o.label) { select(o.id) }
            }
        } label: {
            Text("\(title) · \(value)").font(.system(size: 11.5))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .fixedSize()
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(DS.theme.bgSelected.opacity(0.6), in: Capsule())
        .overlay(Capsule().strokeBorder(DS.theme.borderSubtle))
    }
}

// MARK: - 风格

private struct StyleSection: View {
    @ObservedObject var lab: LabController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "风格")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(lab.templates) { t in
                    let on = lab.appliedTemplateID == t.id
                    let dim = t.needsPerson && lab.project.person == nil
                    Button { lab.applyTemplate(t) } label: {
                        HStack(spacing: 7) {
                            Image(systemName: t.icon).font(.system(size: 11)).foregroundStyle(.white)
                                .frame(width: 22, height: 22)
                                .background(LinearGradient(colors: [Color(hex: t.tint[0]), Color(hex: t.tint[1])], startPoint: .top, endPoint: .bottom),
                                            in: RoundedRectangle(cornerRadius: 6))
                            Text(t.label).font(.system(size: 11.5)).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(5)
                        .background(on ? DS.theme.bgSelected : .clear, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? DS.theme.accentSolid : DS.theme.borderSubtle))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(DS.theme.textPrimary)
                    .opacity(dim ? 0.5 : 1)
                    .help(t.detail)
                }
            }
            FlowLayoutPills(lab: lab)
        }
    }
}

/// 感觉 / 风 / 景深：三个胶囊下拉（选项文案来自 lab-flow.json）
private struct FlowLayoutPills: View {
    @ObservedObject var lab: LabController

    var body: some View {
        let feel = FlowEngine.step("feel", lab.context)
        let tempo = feel?.questions?.first { $0.id == "tempo" }?.options ?? []
        let wind = feel?.questions?.first { $0.id == "wind" }?.options ?? []
        let depth = FlowEngine.step("depth", lab.context)?.options ?? []
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if !tempo.isEmpty {
                    PillMenu(title: "感觉", value: label(tempo, lab.project.feel.rawValue), options: tempo.map { ($0.id, $0.label) }) { id in
                        if let o = tempo.first(where: { $0.id == id }) { lab.choose(step: "feel", question: "tempo", option: o) }
                    }
                }
                if !wind.isEmpty {
                    PillMenu(title: "风", value: label(wind, lab.project.wind.rawValue), options: wind.map { ($0.id, $0.label) }) { id in
                        if let o = wind.first(where: { $0.id == id }) { lab.choose(step: "feel", question: "wind", option: o) }
                    }
                }
            }
            if !depth.isEmpty {
                PillMenu(title: "景深", value: label(depth, lab.project.parallaxChoice.rawValue), options: depth.map { ($0.id, $0.label) }) { id in
                    if let o = depth.first(where: { $0.id == id }) { lab.choose(step: "depth", option: o) }
                }
            }
        }
    }

    private func label(_ options: [FlowOption], _ id: String) -> String { options.first { $0.id == id }?.label ?? id }
}

// MARK: - 会动的地方

private struct RegionsSection: View {
    @ObservedObject var lab: LabController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "会动的地方") {
                Button { lab.startGuide("markMaterial") } label: { Label("再选一处", systemImage: "plus").font(.system(size: 11)) }
                    .buttonStyle(.plain).foregroundStyle(DS.theme.accentSolid)
                    .disabled(lab.guide != nil)
            }
            if lab.project.materials.isEmpty {
                Text("在画面上点一下水面、树叶、云或旗子，它就会动起来。免费。")
                    .font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(lab.project.materials) { effect in
                PanelRow {
                    Label(lab.presets.materials[effect.material.rawValue]?.label ?? effect.material.rawValue,
                          systemImage: MaterialCatalog.spec(effect.material).icon)
                    Text("\(Int((effect.regionCoverage * 100).rounded()))%")
                        .font(.system(size: 10.5)).foregroundStyle(DS.theme.textSecondary)
                    Spacer()
                    Button("改") { lab.editMaterial(effect.id) }.buttonStyle(.plain).foregroundStyle(DS.theme.accentSolid)
                    Button { lab.removeMaterial(effect.id) } label: { Image(systemName: "xmark").font(.system(size: 10)) }.buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - 人物

private struct PersonSection: View {
    @ObservedObject var lab: LabController

    var body: some View {
        let person = lab.project.person
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "人物") {
                Menu {
                    Button("看看分得对不对") { lab.goTo("layers") }
                    Button("我刷一下人物范围") { lab.startGuide("fixPersonMask") }
                    if person != nil {
                        Button("不分开，整张一起动") {
                            if let o = FlowEngine.step("layers", lab.context)?.options?.first(where: { $0.id == "whole" }) {
                                lab.choose(step: "layers", option: o)
                            }
                        }
                    }
                } label: {
                    Text("人物范围").font(.system(size: 11))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            if person == nil {
                PanelRow {
                    Text("人物没有单独分层，和背景一起动").foregroundStyle(DS.theme.textSecondary)
                    Spacer()
                    Button("分出人物") { lab.goTo("layers") }.buttonStyle(.plain).foregroundStyle(DS.theme.accentSolid)
                }
            } else {
                ForEach(LabController.availableBehaviors, id: \.self) { b in
                    behaviorRow(b)
                }
                hairAndAccessory
            }
        }
    }

    private func behaviorRow(_ b: PersonBehavior) -> some View {
        let on = lab.project.person?.behaviors.contains(b) ?? false
        let cost = lab.behaviorCost(b)
        let paidPending = cost != nil && b == .blink && lab.project.person?.blinkLayerPath == nil
        let blocked = paidPending && !lab.withinBudget(b)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Toggle("", isOn: Binding(get: { on }, set: { _ in lab.toggleBehavior(b) }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    .disabled(blocked || lab.paidInProgress != nil)
                Text(lab.behaviorLabel(b)).font(.system(size: 12))
                Spacer()
                if lab.paidInProgress == b {
                    ProgressView().controlSize(.small)
                } else if paidPending, let cost {
                    CostBadge(yuan: cost)
                } else if b == .eyes, (lab.project.person?.eyeCenters.count ?? 0) < 2 {
                    Text("点两下").font(.system(size: 10)).foregroundStyle(DS.theme.textSecondary)
                }
            }
            if b == .breathe, on, lab.needsRigHelp, lab.guide?.id != "markRig" {
                Button("想更自然？点 4 下标出身体 →") { lab.beginRigGuide() }
                    .buttonStyle(.plain).font(.system(size: 10.5)).foregroundStyle(DS.theme.accentSolid)
                    .padding(.leading, 38)
            }
        }
        .foregroundStyle(DS.theme.textPrimary)
        .opacity(blocked ? 0.5 : 1)
    }

    @ViewBuilder
    private var hairAndAccessory: some View {
        let person = lab.project.person
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button { lab.startGuide("brushHair") } label: { Label("刷一缕头发", systemImage: "paintbrush") }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    .disabled((person?.hairZones.count ?? 0) >= lab.maxHairZones || lab.guide != nil)
                Button { lab.startGuide("markAccessory") } label: { Label("点饰品", systemImage: "hand.point.up.left") }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    .disabled(lab.guide != nil)
            }
            ForEach(Array((person?.hairZones ?? []).enumerated()), id: \.element.id) { i, zone in
                PanelRow {
                    Label("头发 \(i + 1)", systemImage: "wind")
                    Spacer()
                    Button { lab.removeHairZone(zone.id) } label: { Image(systemName: "xmark").font(.system(size: 10)) }.buttonStyle(.plain)
                }
            }
            ForEach(Array((person?.accessories ?? []).enumerated()), id: \.element.id) { i, pin in
                PanelRow {
                    Label("饰品 \(i + 1)", systemImage: "link")
                    Spacer()
                    Button { lab.removeAccessory(pin.id) } label: { Image(systemName: "xmark").font(.system(size: 10)) }.buttonStyle(.plain)
                }
            }
            // AI 精细分层（付费升级）
            if lab.fineSplitInProgress {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("AI 正在拆分人物（约 20 秒）…").font(.system(size: 11.5)) }
                    .foregroundStyle(DS.theme.textSecondary)
            } else if let n = person?.fineParts.count, n > 0 {
                PanelRow {
                    Label("已精细分层 · \(n) 层", systemImage: "square.3.layers.3d")
                    Spacer()
                    Button("恢复单层") { lab.revertFineSplit() }.buttonStyle(.plain).foregroundStyle(DS.theme.accentSolid).font(.system(size: 11))
                }
            } else {
                Button { lab.requestFineSplit() } label: {
                    HStack {
                        Label("AI 精细分层（头发飘得更明显）", systemImage: "square.3.layers.3d").font(.system(size: 11.5))
                        Spacer()
                        CostBadge(yuan: lab.fineSplitCost)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DS.theme.borderSubtle))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(DS.theme.textPrimary)
                .disabled(!lab.fineSplitWithinBudget || lab.guide != nil)
                .opacity(lab.fineSplitWithinBudget ? 1 : 0.5)
            }
        }
        .padding(.top, 4)
    }
}

// MARK: - 氛围

private struct AtmosphereSection: View {
    @ObservedObject var lab: LabController

    var body: some View {
        let recs = lab.atmosphereRecommendations
        let kinds = recs + AtmosphereKind.allCases.filter { !recs.contains($0) }
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "氛围")
            ForEach(kinds) { kind in
                let effect = lab.project.atmosphere.first { $0.kind == kind }
                let editing = lab.editingAtmosphere && effect != nil && lab.selectedAtmosphereID == effect?.id
                HStack(spacing: 8) {
                    Toggle("", isOn: Binding(get: { effect != nil }, set: { _ in
                        lab.toggleAtmosphere(kind)
                        if effect != nil, editing { lab.editingAtmosphere = false }
                    }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    Label(LabController.atmosphereName(kind), systemImage: LabController.atmosphereIcon(kind)).font(.system(size: 12))
                    if recs.contains(kind) {
                        Text("推荐").font(.system(size: 9.5)).foregroundStyle(DS.theme.keyframe)
                    }
                    Spacer()
                    if let effect {
                        Button(editing ? "好了" : "调位置") {
                            lab.selectedAtmosphereID = effect.id
                            lab.editingAtmosphere = !editing
                        }
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(DS.theme.accentSolid)
                    }
                }
                .foregroundStyle(DS.theme.textPrimary)
            }
        }
    }
}

// MARK: - 画面

private struct PictureSection: View {
    @ObservedObject var lab: LabController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "画面")
            HStack(spacing: 6) {
                if lab.hasImageBackground, FlowEngine.visibleSteps(lab.context).contains(where: { $0.id == "framing" }) {
                    Button { lab.goTo("framing") } label: { Label("调整取景", systemImage: "crop") }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                }
                Button { lab.backToStartPage() } label: { Label("换一张图", systemImage: "photo.on.rectangle") }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
            }
            if !lab.hasImageBackground {
                BackgroundSwatches { top, bottom in lab.chooseSolidBackground(top: top, bottom: bottom) }
            }
        }
    }
}
