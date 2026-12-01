import SwiftUI

// 自创建壁纸：描述 → 扩写 A/B → Seedream 2 张候选 → 选中保存入库（无 key 回退 mock）
struct CreateView: View {
    @EnvironmentObject private var appState: AppState

    @State private var prompt = ""
    @State private var selectedCandidate: Wallpaper?
    @State private var savedToast = false

    var body: some View {
        // 自创建 = 创作入口：主区自然语言生成（大众深度），实验室为页内二级视图（进阶深度）
        // （曾有 SceneKit 旋转魔方背景，2026-07-10 评估必要性后移除：装饰性持续渲染
        //   违反电源纪律且与将来的风格卡/候选网格抢注意力；原型资产归档见
        //   设计稿-AI壁纸应用/魔方原型/，留作官网 hero 素材）
        if appState.isLabPresented {
            LabView(lab: appState.lab)
        } else {
            // 文生图区进磨砂玻璃容器（与本地库/社区库的资源框同语言）；
            // 玻璃框四边收紧多露高清背景，输入区沉到面板中间偏上（2026-07-13 调整）
            GeometryReader { geo in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        inputSection
                        if let error = appState.generationError {
                            Text(error)
                                .font(.callout)
                                .foregroundStyle(DS.theme.textSecondary)
                                .frame(maxWidth: .infinity)
                        }
                        if appState.isGenerating {
                            generatingSection
                        } else if !appState.generatedCandidates.isEmpty {
                            resultSection
                        }
                        labEntry
                    }
                    .padding(24)
                    .padding(.top, geo.size.height * 0.22)   // 输入框位于中间偏上
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear(perform: takeLabPrompt)
                .onChange(of: appState.labGeneratePrompt) { _, _ in takeLabPrompt() }
                .glassPanel()
                .padding(.horizontal, 48)
                .padding(.top, 36)
                .padding(.bottom, 32)
            }
        }
    }

    /// 实验室三入口之一：自创建页内直达（不带图，从空工程开始）
    private var labEntry: some View {
        HStack {
            Spacer()
            Button {
                // 进实验室先到开始页：「继续上次」「最近做的」都在这里（上次的工程保留）
                appState.isStudioPresented = false
                if !appState.lab.onStartPage { appState.lab.backToStartPage() }
                appState.isLabPresented = true
            } label: {
                Label("打开动效实验室（进阶创作）", systemImage: "wand.and.stars")
                    .font(.system(size: 11.5))
                    .foregroundStyle(DS.theme.accentSolid)
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .padding(.top, 8)
    }

    // MARK: - 输入

    private var inputSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("输入描述")
                .font(.headline)

            ZStack(alignment: .topLeading) {
                TextEditor(text: $prompt)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(height: 100)
                    .background(DS.theme.bgPanel, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(DS.theme.borderSubtle))
                if prompt.isEmpty {
                    Text("描述你想要的壁纸，如：\n安静的夜晚星空，深蓝色调")
                        .foregroundStyle(DS.theme.textSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 16)
                        .allowsHitTesting(false)
                }
            }

            HStack {
                Spacer()
                Button {
                    generate()
                } label: {
                    if appState.isGenerating {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("生成中…")
                        }
                    } else {
                        Label("生成壁纸", systemImage: "wand.and.stars")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || appState.isGenerating)
                Spacer()
            }
        }
    }

    private var generatingSection: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text("正在生成壁纸…（约 15 秒）")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: - 结果

    private var resultSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack { Divider() }
                Text("生成结果").font(.callout).foregroundStyle(.secondary).fixedSize()
                VStack { Divider() }
            }

            HStack(spacing: 16) {
                ForEach(appState.generatedCandidates) { candidate in
                    candidateCard(candidate)
                }
            }

            if !appState.generatedDescriptions.isEmpty {
                // 扩写默认收起、可展开（规格拍板点 3）
                DisclosureGroup("AI 扩写的画面描述") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(appState.generatedDescriptions.enumerated()), id: \.offset) { i, text in
                            Text("\(i == 0 ? "A" : "B")：\(text.components(separatedBy: "\n").first ?? text)")
                                .font(.caption)
                                .foregroundStyle(DS.theme.textSecondary)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.top, 4)
                }
                .font(.caption)
            }

            HStack(spacing: 12) {
                Spacer()
                Button {
                    save()
                } label: {
                    Label("保存到本地库", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(selectedCandidate == nil)
                .opacity(selectedCandidate == nil ? 0.5 : 1)

                Button {
                    generate()
                } label: {
                    Label("换一批", systemImage: "arrow.clockwise")
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(appState.generationBudgetExhausted)
                .opacity(appState.generationBudgetExhausted ? 0.5 : 1)

                Button {
                    if let candidate = selectedCandidate { appState.makeDynamic(candidate) }
                } label: {
                    Label("做成动态", systemImage: "sparkles")
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(selectedCandidate == nil)
                .opacity(selectedCandidate == nil ? 0.5 : 1)
                Spacer()
            }

            if savedToast {
                Text("✓ 已保存到本地库")
                    .font(.callout)
                    .foregroundStyle(.green)
                    .frame(maxWidth: .infinity)
                    .transition(.opacity)
            }
        }
    }

    private func candidateCard(_ candidate: Wallpaper) -> some View {
        let isSelected = selectedCandidate?.id == candidate.id
        return WallpaperThumbnail(path: candidate.imagePath)
            .aspectRatio(16 / 10, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: DS.radiusCard))
            .overlay {
                RoundedRectangle(cornerRadius: DS.radiusCard)
                    .strokeBorder(isSelected ? DS.theme.borderActive : DS.theme.borderSubtle,
                                  lineWidth: isSelected ? 2.5 : 1)
            }
            .shadow(color: isSelected ? DS.theme.glow : .clear, radius: 14)
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.white, DS.theme.accentStart)
                        .padding(8)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                selectedCandidate = isSelected ? nil : candidate
            }
    }

    // MARK: - 动作

    /// 实验室开始页「生成新图」带来的描述：填进输入框并直接生成（按钮上已标价）
    private func takeLabPrompt() {
        guard let p = appState.labGeneratePrompt, !appState.isLabPresented else { return }
        appState.labGeneratePrompt = nil
        prompt = p
        generate()
    }

    private func generate() {
        selectedCandidate = nil
        savedToast = false
        appState.generateWallpapers(prompt: prompt)
    }

    private func save() {
        guard let candidate = selectedCandidate else { return }
        appState.saveGenerated(candidate, prompt: prompt)
        withAnimation { savedToast = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation { savedToast = false }
        }
    }
}
