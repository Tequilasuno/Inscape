import SwiftUI

// 实验室开始页（即梦式：大标题 + 分段切换 + 输入卡片 + 「选择风格快速开启」模板墙）
// 动起来：参考图槽 + 一句话（交给对话）+ 感觉 / 风 / 景深胶囊 + 「开始 · 免费」→ AI 一键走完默认路径进工作台
// 生成新图：描述 → 跳生成页直接出 2 张（按钮标价），选中后「做成动态」带图回来

struct LabStartPage: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var lab: LabController
    @State private var mode: Mode = .animate
    @State private var category: String?
    @State private var generatePrompt = ""
    @State private var showSlotMenu = false

    enum Mode { case animate, generate }

    @State private var recentStudio: [StudioProject] = []

    /// 最近做的动效壁纸：点开回到工作室，每一步的修改都还在
    private var recentRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("最近做的").font(.system(size: 13, weight: .semibold)).foregroundStyle(DS.theme.textPrimary)
            HStack(spacing: 12) {
                ForEach(recentStudio, id: \.id) { p in
                    Button { appState.openStudio(p) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            ThumbnailImage(path: p.preparedPath ?? p.sourcePath)
                                .aspectRatio(p.screenWidth / max(p.screenHeight, 1), contentMode: .fill)
                                .frame(width: 180, height: 117).clipShape(RoundedRectangle(cornerRadius: 10))
                            Text(p.name).font(.system(size: 12, weight: .medium)).foregroundStyle(DS.theme.textPrimary).lineLimit(1)
                            Text("\(p.layers.count) 层 · " + p.layers.flatMap(\.effects).map(\.kind.label).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.prefix(4).joined(separator: "、"))
                                .font(.system(size: 10.5)).foregroundStyle(DS.theme.textSecondary).lineLimit(1)
                        }
                        .frame(width: 180, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        MaybeScroll {
            VStack(spacing: 22) {
                HStack {
                    Button { appState.isLabPresented = false } label: {
                        Label("返回", systemImage: "chevron.left").font(.system(size: 12))
                    }
                    .buttonStyle(.plain).foregroundStyle(DS.theme.textSecondary)
                    Spacer()
                    if lab.canResume {
                        Button { lab.resume() } label: {
                            HStack(spacing: 8) {
                                ThumbnailImage(path: lab.project.originalImagePath ?? lab.project.background.imagePath)
                                    .frame(width: 34, height: 22).clipShape(RoundedRectangle(cornerRadius: 4))
                                Text("继续上次：\(lab.project.name.isEmpty ? "未命名" : lab.project.name)").font(.system(size: 11.5)).lineLimit(1)
                                Image(systemName: "arrow.right").font(.system(size: 10))
                            }
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .overlay(Capsule().strokeBorder(DS.theme.borderSubtle))
                        }
                        .buttonStyle(.plain).foregroundStyle(DS.theme.textPrimary)
                    }
                }

                Text(mode == .animate ? "想让哪张图动起来？" : "先生成一张图")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(DS.theme.textPrimary)
                    .padding(.top, 10)

                segmented

                if mode == .animate { animateCard } else { generateCard }

                if mode == .animate, !recentStudio.isEmpty { recentRow }

                templateWall
                    .padding(.top, 8)
            }
            .frame(maxWidth: 860)
            .padding(.horizontal, 32).padding(.vertical, 22)
            .frame(maxWidth: .infinity)
        }
        .onAppear { recentStudio = StudioStore.recent(limit: 4) }
    }

    // MARK: 分段

    private var segmented: some View {
        HStack(spacing: 2) {
            segment("动起来", .animate)
            segment("生成新图", .generate)
        }
        .padding(3)
        .background(DS.theme.bgPanel, in: Capsule())
        .overlay(Capsule().strokeBorder(DS.theme.borderSubtle))
    }

    private func segment(_ title: String, _ m: Mode) -> some View {
        Button { mode = m } label: {
            Text(title).font(.system(size: 12.5, weight: mode == m ? .semibold : .regular))
                .foregroundStyle(mode == m ? .white : DS.theme.textSecondary)
                .padding(.horizontal, 26).padding(.vertical, 6)
                .background(mode == m ? AnyShapeStyle(DS.theme.accentGradient) : AnyShapeStyle(Color.clear), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: 动起来

    private var animateCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                slot
                VStack(alignment: .leading, spacing: 6) {
                    TextField("说说想要的动感：湖水慢慢流、头发随风飘、加点花瓣…（可以不填）",
                              text: $lab.startOptions.prompt, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .lineLimit(3...5)
                    if lab.startImage == nil && lab.startSolid == nil {
                        Text("先在左边放一张图，或者用纯色背景只做氛围")
                            .font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary)
                    }
                }
                .padding(.top, 4)
            }
            HStack(spacing: 8) {
                startPills
                if let t = lab.startOptions.templateID.flatMap(lab.template(id:)) {
                    HStack(spacing: 4) {
                        Text("风格 · \(t.label)").font(.system(size: 11.5))
                        Button { lab.startOptions.templateID = nil } label: { Image(systemName: "xmark").font(.system(size: 9)) }
                            .buttonStyle(.plain)
                    }
                    .foregroundStyle(DS.theme.accentSolid)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .overlay(Capsule().strokeBorder(DS.theme.accentSolid.opacity(0.6)))
                }
                Spacer()
                Button {
                    // 有图 → 工作室两层流程（准备画面 → 拆层 → 动效 → 应用）；纯色背景 → 原实验室
                    if let w = lab.startImage {
                        appState.startStudio(imagePath: w.imagePath, title: w.title, templateID: lab.startOptions.templateID)
                    } else {
                        lab.startFromStartPage()
                    }
                } label: {
                    HStack(spacing: 6) { Image(systemName: "sparkles"); Text("开始 · 免费") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(lab.startImage == nil && lab.startSolid == nil)
            }
        }
        .padding(16)
        .background(DS.theme.bgPanel, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(DS.theme.borderSubtle))
    }

    /// 参考图槽：点开 → 从本地库选 / 纯色背景
    private var slot: some View {
        Button { showSlotMenu = true } label: {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let w = lab.startImage {
                        ThumbnailImage(path: w.imagePath)
                    } else if let s = lab.startSolid {
                        LinearGradient(colors: [Color(hex: s.top), Color(hex: s.bottom)], startPoint: .top, endPoint: .bottom)
                    } else {
                        VStack(spacing: 4) {
                            Image(systemName: "plus").font(.system(size: 18))
                            Text("放一张图").font(.system(size: 10))
                        }
                        .foregroundStyle(DS.theme.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(DS.theme.borderSubtle, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    }
                }
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                    guard let p = providers.first else { return false }
                    _ = p.loadObject(ofClass: URL.self) { url, _ in
                        guard let url else { return }
                        DispatchQueue.main.async { setUploaded(url) }
                    }
                    return true
                }
                if lab.startImage != nil || lab.startSolid != nil {
                    Button { lab.startImage = nil; lab.startSolid = nil } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.white, .black.opacity(0.6))
                    }
                    .buttonStyle(.plain).padding(4)
                }
            }
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showSlotMenu, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Button { showSlotMenu = false; pickFromDisk() } label: {
                    Label("从电脑上选一张…", systemImage: "folder")
                }
                .buttonStyle(.plain)
                Button { showSlotMenu = false; lab.showLibraryPicker = true } label: {
                    Label("从本地库选一张", systemImage: "photo.on.rectangle")
                }
                .buttonStyle(.plain)
                Divider()
                Text("纯色背景（只做氛围和人物）").font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary)
                BackgroundSwatches { top, bottom in
                    lab.startSolid = (top, bottom)
                    lab.startImage = nil
                    showSlotMenu = false
                }
            }
            .font(.system(size: 12.5))
            .padding(14)
        }
    }

    /// 上传：选电脑上的图（原文件只读，不复制不修改）
    private func pickFromDisk() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.prompt = "用这张"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setUploaded(url)
    }

    private func setUploaded(_ url: URL) {
        lab.startImage = Wallpaper(source: .generated, title: url.deletingPathExtension().lastPathComponent, imagePath: url.path, metadata: .placeholder)
        lab.startSolid = nil
    }

    /// 开始页的胶囊：默认「AI 推荐」（nil），选了就覆盖默认
    private var startPills: some View {
        let feel = FlowEngine.step("feel", lab.context)
        let tempo = feel?.questions?.first { $0.id == "tempo" }?.options ?? []
        let wind = feel?.questions?.first { $0.id == "wind" }?.options ?? []
        let depth = FlowEngine.step("depth", lab.context)?.options ?? []
        func opts(_ list: [FlowOption]) -> [(id: String?, label: String)] { [(nil, "AI 推荐")] + list.map { ($0.id, $0.label) } }
        func label(_ list: [FlowOption], _ id: String?) -> String { id.flatMap { i in list.first { $0.id == i }?.label } ?? "AI 推荐" }
        return HStack(spacing: 6) {
            PillMenu(title: "感觉", value: label(tempo, lab.startOptions.feel?.rawValue), options: opts(tempo)) {
                lab.startOptions.feel = $0.flatMap(Feel.init)
            }
            PillMenu(title: "风", value: label(wind, lab.startOptions.wind?.rawValue), options: opts(wind)) {
                lab.startOptions.wind = $0.flatMap(WindChoice.init)
            }
            PillMenu(title: "景深", value: label(depth, lab.startOptions.parallax?.rawValue), options: opts(depth)) {
                lab.startOptions.parallax = $0.flatMap(ParallaxChoice.init)
            }
        }
    }

    // MARK: 生成新图

    private var generateCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            TextField("描述你想要的画面：黄昏的湖边，一个女孩坐在木栈道上，远处有山…", text: $generatePrompt, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .lineLimit(3...6)
            HStack {
                Text("会生成 2 张，挑一张点「做成动态」就回到这里。画面会自动按「好做成动态」的要求来画")
                    .font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary)
                Spacer()
                Button {
                    appState.generateForLab(prompt: generatePrompt)
                } label: {
                    HStack(spacing: 6) { Image(systemName: "wand.and.stars"); Text("生成 · 约 ¥0.26") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(generatePrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .background(DS.theme.bgPanel, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(DS.theme.borderSubtle))
    }

    // MARK: 模板墙

    private var templateWall: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("选择风格快速开启").font(.system(size: 14, weight: .semibold)).foregroundStyle(DS.theme.textPrimary)
            HStack(spacing: 6) {
                tab("全部", nil)
                ForEach(lab.templateCategories, id: \.self) { tab($0, $0) }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 14)], spacing: 14) {
                ForEach(lab.templates.filter { category == nil || $0.category == category }) { t in
                    templateCard(t)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tab(_ title: String, _ value: String?) -> some View {
        Button { category = value } label: {
            Text(title).font(.system(size: 12, weight: category == value ? .semibold : .regular))
                .foregroundStyle(category == value ? DS.theme.textPrimary : DS.theme.textSecondary)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(category == value ? DS.theme.bgSelected : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func templateCard(_ t: LabController.LabTemplate) -> some View {
        let on = lab.startOptions.templateID == t.id
        return Button {
            if on {
                lab.startOptions.templateID = nil
            } else {
                lab.startOptions.templateID = t.id
                lab.startOptions.feel = t.feel
                lab.startOptions.wind = t.wind
                lab.startOptions.parallax = t.parallax
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomLeading) {
                    LinearGradient(colors: [Color(hex: t.tint[0]), Color(hex: t.tint[1])], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: t.icon).font(.system(size: 34, weight: .light)).foregroundStyle(.white.opacity(0.9))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if t.needsPerson {
                        Text("需要有人物").font(.system(size: 9.5)).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.black.opacity(0.35), in: Capsule())
                            .padding(8)
                    }
                }
                .frame(height: 104)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.label).font(.system(size: 13, weight: .medium)).foregroundStyle(DS.theme.textPrimary)
                    Text(t.detail).font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary).lineLimit(1)
                }
                .padding(.horizontal, 2)
            }
            .padding(8)
            .background(on ? DS.theme.bgSelected : DS.theme.bgPanel.opacity(0.4), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(on ? DS.theme.accentSolid : DS.theme.borderSubtle, lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
