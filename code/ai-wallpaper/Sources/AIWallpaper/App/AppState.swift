import SwiftUI

enum MainTab: String, CaseIterable, Identifiable {
    case local = "本地库"
    case community = "社区库"
    case create = "自创建"
    var id: String { rawValue }
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    // MARK: - 壁纸数据（本阶段内存态，不做持久化）

    @Published var localWallpapers: [Wallpaper] = []
    @Published var communityWallpapers: [Wallpaper] = []
    @Published var currentWallpaper: Wallpaper?

    // MARK: - UI 状态

    @Published var selectedTab: MainTab = .local {
        // 切 tab 一律收回小栏状态；展开只由用户点击触发（对话抽屉不跨 tab 存续）
        didSet {
            if selectedTab != oldValue { isChatExpanded = false }
            // 点自创建一律回文生图界面，实验室不驻留（2026-07-10 拍板）；
            // openLab/openInLab 在赋值之后才置 isLabPresented=true，不受影响
            if selectedTab == .create { isLabPresented = false }
        }
    }
    @Published var detailWallpaper: Wallpaper?     // 非 nil 时弹出详情 sheet
    @Published var isChatExpanded = false

    // MARK: - 动效实验室 v3（自创建页内二级视图；控制器挂这里保活，进出不丢工程）
    // 规格 docs/工作流规格/动效实验室v3规格.md：统一入口「做成动态」；旧「进入实验室 / 添加到实验室 / 动效模板」已合并

    let lab = LabController()
    @Published var isLabPresented = false
    /// 工作室（两层流程：准备画面 + 拆层 → 动效与图层 → 应用），在实验室开始页点「开始」进入
    let studio = StudioController()
    @Published var isStudioPresented = false

    func startStudio(imagePath: String, title: String, templateID: String?) {
        studio.start(imagePath: imagePath, title: title, templateID: templateID)
        selectedTab = .create
        isLabPresented = true
        isStudioPresented = true
    }

    /// 打开做过的工作室作品（实验室开始页「最近做的」）
    func openStudio(_ project: StudioProject) {
        studio.open(project)
        selectedTab = .create
        isLabPresented = true
        isStudioPresented = true
    }

    func setStudioWallpaper(_ project: StudioProject) {
        manager.setStudioWallpaper(project)
        StudioStore.saveDesktop(project)
        LabStore.clearDesktop()
    }
    /// 从实验室「现在生成一张」跳来：生成时追加「动态预备」约束，做成动态后复位
    @Published var generatingForLab = false
    /// 实验室开始页「生成新图」：带着这句描述跳到生成页并直接开始生成
    @Published var labGeneratePrompt: String?

    func generateForLab(prompt: String) {
        generatingForLab = true
        labGeneratePrompt = prompt
        isLabPresented = false
    }

    /// 「做成动态」：本地库 / 社区库右键、自创建选中结果
    func makeDynamic(_ wallpaper: Wallpaper) {
        generatingForLab = false
        selectedTab = .create
        isLabPresented = true
        lab.start(imagePath: wallpaper.imagePath, title: wallpaper.title, metadata: wallpaper.metadata)
    }

    /// 菜单栏直达：有当前工程则继续，没有则纯色背景空工程
    func openLab() {
        openMainWindow()
        selectedTab = .create
        isLabPresented = true
        lab.startEmptyIfNeeded()
    }

    // MARK: - 对话

    @Published var chatMessages: [ChatMessage] = []
    @Published var isAwaitingReply = false

    // MARK: - 社区库搜索甄选（banner 检索本地相关性不高时的兜底展示态）

    @Published var communitySearchResults: [Wallpaper]?
    @Published var communitySearchLabel: String?

    func clearCommunitySearch() {
        communitySearchResults = nil
        communitySearchLabel = nil
    }

    // MARK: - 桌面渲染 / 信号

    let manager = WallpaperManager()
    private let signalReader = SignalReader()
    @Published var signalSummary = ""
    @Published var isPaused = false {
        didSet { manager.setUserPaused(isPaused) }
    }

    // MARK: - 外观（主题 = 风格 × 外观；默认跟随系统，与推荐信号的深浅色读取天然对齐）

    @Published var appearanceMode: AppearanceMode = .stored {
        didSet {
            appearanceMode.apply()
            appearanceMode.store()
        }
    }

    // MARK: - 引导页（UserDefaults 存偏好）

    @Published var hasCompletedOnboarding: Bool

    init() {
        ImageGenService.purgeCandidates()   // 上次会话未保存的候选图（已保存的在托管库）
        hasCompletedOnboarding = UserDefaults.standard.bool(forKey: "hasCompletedOnboarding")
        appearanceMode.apply()   // 手动外观覆盖需在建窗前生效
        // 本地库 v2 = 显式导入制（托管目录，内容哈希 ID）；社区库仍为 mock
        localWallpapers = Self.applyingOptimizedPaths(Self.applyingCachedAnnotations(LibraryStore.scan()))
        communityWallpapers = MockDataService.communityWallpapers()
        // 用户偏好：电池供电时是否保持动效（默认关=省电，spike 既有开关）
        manager.setAllowOnBattery(UserDefaults.standard.bool(forKey: "allowMotionOnBattery"))
        // 注意：桌面动效恢复不能在这里做——init 时机创建渲染窗口会干扰 SwiftUI
        // Window 场景的实例化（主窗口不出现）。恢复在 applicationDidFinishLaunching 延迟触发。

        signalSummary = signalReader.current().summary
        signalReader.onChange = { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.signalSummary = self.signalReader.current().summary
            }
        }
        signalReader.startObserving()

        // 新图增量标注（有 key 才跑；缓存命中的不再调 API）
        annotateMissingIfPossible()
        // 分辨率压缩档（>3840 长边出 HEIC 副本，原图只读）
        optimizeLibraryIfNeeded()

        // Esc 收起对话面板（SwiftUI onExitCommand 在容器视图上收不到，走 AppKit 事件监听）
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53,  // Esc
                  self.isChatExpanded,
                  NSApp.keyWindow?.attachedSheet == nil else { return event }
            self.isChatExpanded = false
            return nil
        }
    }

    /// 壁纸目录变化时刷新：目录条目全量重扫（收藏按稳定 ID 保留），
    /// 运行时加入的条目（社区下载/自创建）原样保留
    private func refreshLocalLibrary() {
        let favoriteIDs = Set(localWallpapers.filter(\.isFavorite).map(\.id))
        var refreshed = Self.applyingOptimizedPaths(Self.applyingCachedAnnotations(LibraryStore.scan())).map { wallpaper -> Wallpaper in
            var w = wallpaper
            w.isFavorite = favoriteIDs.contains(w.id)
            return w
        }
        // 运行时条目（社区下载/mock 创作）保留；托管库里的生成图已由 scan 给出，按 ID 去重
        let scannedIDs = Set(refreshed.map(\.id))
        refreshed += localWallpapers.filter { $0.source != .seed && !scannedIDs.contains($0.id) }
        localWallpapers = refreshed
        annotateMissingIfPossible()
        optimizeLibraryIfNeeded()
    }

    /// 本地库 v2：导入面板（默认落在原素材文件夹，可多选；复制进托管目录，原文件不动）
    func presentImportPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: LibraryStore.sourceFolder)
        panel.prompt = "导入"
        panel.message = "选择要导入本地库的壁纸（复制进应用，原文件不受影响）"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let added = LibraryStore.importImages(from: panel.urls)
        refreshLocalLibrary()
        upscaleStatus = added > 0 ? "✓ 已导入 \(added) 张" : "所选图片已在库中（按内容去重）"
        Task {
            try? await Task.sleep(for: .seconds(4))
            if upscaleStatus?.hasPrefix("✓ 已导入") == true || upscaleStatus?.hasPrefix("所选") == true {
                upscaleStatus = nil
            }
        }
    }

    // MARK: - 分辨率优化（压缩档；超分档待 Real-ESRGAN 接入）

    private static func applyingOptimizedPaths(_ list: [Wallpaper]) -> [Wallpaper] {
        list.map { wallpaper in
            var w = wallpaper
            w.imagePath = ResolutionOptimizer.displayPath(id: w.id, originalPath: w.imagePath)
            return w
        }
    }

    @Published var upscaleStatus: String?

    func optimizeLibraryIfNeeded() {
        let seeds = localWallpapers.filter { $0.source == .seed }
        // 空扫描（如 TCC 权限未确认导致目录暂不可读）绝不触发清理——否则会把全部副本误判为孤儿删光
        guard !seeds.isEmpty else { return }
        ResolutionOptimizer.prune(validIDs: Set(seeds.map(\.id)))
        let pendingCompress = seeds.filter { ResolutionOptimizer.tier(of: $0.imagePath) == .compress }
        let pendingUpscale = UpscaleService.isEnabled
            ? seeds.filter { ResolutionOptimizer.tier(of: $0.imagePath) == .upscale }
            : []
        guard !pendingCompress.isEmpty || !pendingUpscale.isEmpty else { return }

        Task.detached(priority: .utility) {
            // 压缩档：轻活，无闸门
            for wallpaper in pendingCompress {
                guard let copy = ResolutionOptimizer.compressIfNeeded(id: wallpaper.id,
                                                                      originalPath: wallpaper.imagePath) else { continue }
                await Self.swapPath(id: wallpaper.id, to: copy)
            }
            // 超分档：串行 + 低 QoS（本 Task）+ 电源策略 B 类闸门（接电后下次刷新/启动续跑）
            var done = 0
            for (index, wallpaper) in pendingUpscale.enumerated() {
                if !PowerPolicy.allowsBackgroundBatch {
                    let remaining = pendingUpscale.count - done
                    await MainActor.run {
                        AppState.shared.upscaleStatus = PowerPolicy.batchDeferredStatus(remaining: remaining)
                    }
                    return
                }
                let progress = "高清化中 \(index + 1)/\(pendingUpscale.count)"
                await MainActor.run { AppState.shared.upscaleStatus = progress }
                guard let copy = ResolutionOptimizer.upscaleIfNeeded(id: wallpaper.id,
                                                                     originalPath: wallpaper.imagePath) else { continue }
                done += 1
                await Self.swapPath(id: wallpaper.id, to: copy)
            }
            let succeeded = done
            await MainActor.run {
                AppState.shared.upscaleStatus = succeeded > 0 ? "✓ 已高清化 \(succeeded) 张" : nil
            }
            try? await Task.sleep(for: .seconds(5))
            await MainActor.run {
                if AppState.shared.upscaleStatus?.hasPrefix("✓") == true { AppState.shared.upscaleStatus = nil }
            }
        }
    }

    /// 词表升版后的批量重标（拍板④：版本号驱动、手动触发；删旧缓存置回占位 → 走既有增量标注）
    func reannotateOutdated() {
        let outdated = localWallpapers.filter { AnnotationService.isOutdated($0.metadata) }
        guard !outdated.isEmpty else {
            annotationStatus = "标注都是当前词表版本（v\(VocabularyStore.current.version)），无需重标"
            Task { try? await Task.sleep(for: .seconds(4)); annotationStatus = nil }
            return
        }
        for wallpaper in outdated {
            AnnotationService.deleteCache(for: wallpaper.id)
            if let i = localWallpapers.firstIndex(where: { $0.id == wallpaper.id }) {
                localWallpapers[i].metadata = .placeholder
            }
        }
        annotationStatus = "词表 v\(VocabularyStore.current.version)：重标 \(outdated.count) 张…"
        annotateMissingIfPossible()
    }

    /// 单图手动标注（右键触发；自动标注关闭时的按需路径）
    func annotateOne(_ wallpaper: Wallpaper) {
        guard OpenRouterClient.isConfigured else {
            annotationStatus = "未配置 OpenRouter key，无法标注"
            return
        }
        annotationStatus = "标注中：\(wallpaper.title)"
        Task {
            do {
                let metadata = try await AnnotationService.annotate(wallpaper)
                if let i = localWallpapers.firstIndex(where: { $0.id == wallpaper.id }) {
                    localWallpapers[i].metadata = metadata
                }
                annotationStatus = "✓ 已标注"
            } catch {
                annotationStatus = "标注失败：\(error.localizedDescription)"
            }
            try? await Task.sleep(for: .seconds(4))
            annotationStatus = nil
        }
    }

    @MainActor
    private static func swapPath(id: UUID, to copy: String) {
        let state = AppState.shared
        if let i = state.localWallpapers.firstIndex(where: { $0.id == id }) {
            state.localWallpapers[i].imagePath = copy
        }
    }

    // MARK: - 元数据标注（qwen3-vl，增量 + 本地缓存）

    @Published var annotationStatus: String?
    private var isAnnotating = false

    private static func applyingCachedAnnotations(_ list: [Wallpaper]) -> [Wallpaper] {
        list.map { wallpaper in
            var w = wallpaper
            if AnnotationService.needsAnnotation(w), let cached = AnnotationService.cached(for: w.id) {
                w.metadata = cached
            }
            return w
        }
    }

    /// 自动标注开关（默认开）：关闭后新图保持"待标注"，可单图右键手动生成
    static var autoAnnotateEnabled: Bool {
        UserDefaults.standard.object(forKey: "autoAnnotate") == nil
            || UserDefaults.standard.bool(forKey: "autoAnnotate")
    }

    func annotateMissingIfPossible() {
        guard Self.autoAnnotateEnabled else { return }
        guard OpenRouterClient.isConfigured, !isAnnotating else { return }
        let pending = localWallpapers.filter { AnnotationService.needsAnnotation($0) }
        guard !pending.isEmpty else { return }
        isAnnotating = true
        Task {
            var succeeded = 0
            for (index, wallpaper) in pending.enumerated() {
                annotationStatus = "标注中 \(index + 1)/\(pending.count)"
                do {
                    let metadata = try await AnnotationService.annotate(wallpaper)
                    if let i = localWallpapers.firstIndex(where: { $0.id == wallpaper.id }) {
                        localWallpapers[i].metadata = metadata
                    }
                    succeeded += 1
                } catch {
                    print("⚠️ 标注失败 \(wallpaper.title): \(error.localizedDescription)")
                }
            }
            annotationStatus = succeeded == pending.count ? "✓ 标注完成 \(succeeded) 张"
                                                          : "标注 \(succeeded)/\(pending.count)（失败的下次启动重试）"
            isAnnotating = false
            try? await Task.sleep(for: .seconds(5))
            if !isAnnotating { annotationStatus = nil }
        }
    }

    func completeOnboarding(vibe: String) {
        UserDefaults.standard.set(vibe, forKey: "selectedVibe")
        UserDefaults.standard.set(true, forKey: "hasCompletedOnboarding")
        hasCompletedOnboarding = true
    }

    // MARK: - 菜单栏

    private(set) var menuBarController: MenuBarController?

    /// 主窗口首次出现时安装菜单栏图标（MenuBarExtra 在 macOS 26 上无法上屏，见 MenuBarController）
    func installMenuBarIfNeeded() {
        guard menuBarController == nil else { return }
        menuBarController = MenuBarController(appState: self)
    }

    func openMainWindow() {
        menuBarController?.closePopover()
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.contains("main") == true }) {
            window.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: - 壁纸操作

    func setAsWallpaper(_ wallpaper: Wallpaper) {
        manager.setAsDesktopWallpaper(wallpaper)
        currentWallpaper = wallpaper
        LabStore.clearDesktop()   // 静态壁纸替换了动效，不再恢复
        StudioStore.clearDesktop()
    }

    // MARK: - 动效壁纸（带持久化，重启自动恢复）

    func setDynamicWallpaper(project: LabProject) {
        manager.setDynamicDesktopWallpaper(project: project)
        LabStore.saveDesktop(project)
        StudioStore.clearDesktop()
    }

    func stopDynamicWallpaper() {
        manager.stopDynamicWallpaper()
        LabStore.clearDesktop()
        StudioStore.clearDesktop()
    }

    /// 启动时恢复上次的桌面动效壁纸
    func restoreDynamicWallpaperIfNeeded() {
        if let studioProject = StudioStore.loadDesktop() { manager.setStudioWallpaper(studioProject); return }
        guard let saved = LabStore.loadDesktop() else { return }
        manager.setDynamicDesktopWallpaper(project: saved)
    }

    /// 菜单栏"换一张"：从本地库随机选一张（尽量避开当前这张）
    func shuffleWallpaper() {
        let pool = localWallpapers.filter { $0.id != currentWallpaper?.id }
        guard let pick = (pool.isEmpty ? localWallpapers : pool).randomElement() else { return }
        setAsWallpaper(pick)
    }

    func toggleFavorite(_ wallpaper: Wallpaper) {
        if let i = localWallpapers.firstIndex(where: { $0.id == wallpaper.id }) {
            localWallpapers[i].isFavorite.toggle()
        }
        if let i = communityWallpapers.firstIndex(where: { $0.id == wallpaper.id }) {
            communityWallpapers[i].isFavorite.toggle()
        }
        if detailWallpaper?.id == wallpaper.id {
            detailWallpaper?.isFavorite.toggle()
        }
    }

    func delete(_ wallpaper: Wallpaper) {
        if wallpaper.source == .seed { LibraryStore.delete(id: wallpaper.id) }   // 托管副本一并删除
        localWallpapers.removeAll { $0.id == wallpaper.id }
        if detailWallpaper?.id == wallpaper.id { detailWallpaper = nil }
    }

    func isInLocalLibrary(_ wallpaper: Wallpaper) -> Bool {
        localWallpapers.contains { $0.id == wallpaper.id }
    }

    /// 社区壁纸"下载"到本地库（mock：直接添加）
    func download(_ wallpaper: Wallpaper) {
        guard !isInLocalLibrary(wallpaper) else { return }
        localWallpapers.append(wallpaper)
    }

    // MARK: - AI 对话（mock）

    func sendChatMessage(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isAwaitingReply else { return }
        let history = chatMessages
        // 发送前抽屉是否已展开 = 是否对话中（多轮带指代走模型，banner 首查走本地检索）
        let isFollowUp = isChatExpanded
        chatMessages.append(ChatMessage(role: .user, content: trimmed))
        isChatExpanded = true

        // banner 一次性检索三级路由（2026-07-10 拍板）：
        // 本地高相关(≥5) → 本地结果；本地不够 → 社区库甄选并切页；都不行 → 模型/情景兜底
        if !isFollowUp {
            clearCommunitySearch()
            let signals = signalReader.current()
            let local = LibrarySearch.search(trimmed, in: localWallpapers, signals: signals)
            if let local, local.topScore >= 5 {
                chatMessages.append(ChatMessage(role: .assistant, content: local.replyText,
                                                wallpapers: local.wallpapers))
                return
            }
            if let community = LibrarySearch.search(trimmed, in: communityWallpapers, signals: signals),
               community.topScore >= max(local?.topScore ?? 0, 5) {
                communitySearchResults = community.wallpapers
                communitySearchLabel = "为\(community.terms)从社区库甄选 \(community.wallpapers.count) 张"
                chatMessages.append(ChatMessage(role: .assistant,
                                                content: "本地库里相关的不多，已带你到社区库——\(community.replyText)",
                                                wallpapers: community.wallpapers))
                selectedTab = .community   // didSet 会收起抽屉，社区页的甄选横幅接住语境
                return
            }
            if let local {   // 低相关但有结果：仍给本地（好过一句兜底话）
                chatMessages.append(ChatMessage(role: .assistant, content: local.replyText,
                                                wallpapers: local.wallpapers))
                return
            }
        }
        isAwaitingReply = true
        Task {
            if OpenRouterClient.isConfigured {
                do {
                    let reply = try await ChatService.reply(to: trimmed, signals: signalSummary,
                                                            history: history, library: localWallpapers)
                    chatMessages.append(ChatMessage(role: .assistant, content: reply.text,
                                                    wallpapers: reply.wallpapers.isEmpty ? nil : reply.wallpapers))
                } catch {
                    chatMessages.append(ChatMessage(role: .assistant,
                                                    content: "连接模型失败（\(error.localizedDescription)），稍后再试。"))
                }
            } else {
                // 未配置 key：保留 mock 体验
                try? await Task.sleep(for: MockDataService.replyDelay)
                chatMessages.append(MockDataService.mockReply(from: localWallpapers))
            }
            isAwaitingReply = false
        }
    }

    // MARK: - 自创建（文生图，规格 文生图模板规格.md 第六节；无 key 回退 mock）

    @Published var isGenerating = false
    @Published var generatedCandidates: [Wallpaper] = []
    @Published var generationError: String?
    /// 本轮两条扩写描述（A 字面 / B 联想），供展开查看
    @Published var generatedDescriptions: [String] = []
    /// 会话重试预算：同一句描述最多生成 3 批（规格 3.3），换描述重置
    @Published private(set) var generationBatchesUsed = 0
    static let generationBatchLimit = 3
    private var lastGenerationPrompt = ""
    /// 候选图路径 → 生成它的描述（保存时写入存档索引）
    private var candidateDescriptions: [String: String] = [:]

    var generationBudgetExhausted: Bool { generationBatchesUsed >= Self.generationBatchLimit }

    func generateWallpapers(prompt: String) {
        guard !isGenerating else { return }
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != lastGenerationPrompt {
            lastGenerationPrompt = trimmed
            generationBatchesUsed = 0
        }
        guard !generationBudgetExhausted else {
            generationError = "这句描述已经换了 \(Self.generationBatchLimit) 批，试试换个说法或风格吧"
            return
        }
        isGenerating = true
        generationError = nil
        generatedCandidates = []
        generatedDescriptions = []
        Task {
            defer { isGenerating = false }
            guard OpenRouterClient.isConfigured else {
                try? await Task.sleep(for: MockDataService.generateDelay)
                generatedCandidates = MockDataService.mockGenerate(from: localWallpapers)
                return
            }
            generationBatchesUsed += 1
            let variants = await PromptAssembler.assemble(userInput: trimmed,
                                                          animationFriendly: generatingForLab ? lab.animationFriendlyPrompt : nil)
            generatedDescriptions = [variants.a, variants.b]
            // 两张并发出图；单张失败不阻塞另一张
            async let first = try? ImageGenService.generate(prompt: variants.a)
            async let second = try? ImageGenService.generate(prompt: variants.b)
            let results = await [first, second].compactMap { $0 }
            candidateDescriptions = Dictionary(uniqueKeysWithValues: zip([variants.a, variants.b], [await first, await second])
                .compactMap { desc, r in r.map { ($0.path, desc) } })
            generatedCandidates = results.map {
                Wallpaper(source: .generated, title: String(trimmed.prefix(20)),
                          imagePath: $0.path, metadata: .placeholder)
            }
            if results.isEmpty {
                generationError = "生成失败，请稍后再试（检查网络或 OpenRouter 额度）"
                generationBatchesUsed -= 1   // 全失败不计入预算
            }
        }
    }

    func saveGenerated(_ candidate: Wallpaper, prompt: String) {
        guard candidate.imagePath.hasPrefix(ImageGenService.dir.path) else {
            // mock 候选：沿用旧的内存态行为
            let title = String(prompt.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
            localWallpapers.append(Wallpaper(source: .generated, title: title.isEmpty ? "未命名创作" : title,
                                             imagePath: candidate.imagePath, metadata: candidate.metadata))
            return
        }
        // 真实生成图：导入托管库 → 刷新触发自动标注（标注即复检，规格 3.3）
        let source = URL(fileURLWithPath: candidate.imagePath)
        let title = candidate.title.replacingOccurrences(of: "/", with: "-")
        let named = source.deletingLastPathComponent()
            .appendingPathComponent("\(title.isEmpty ? "未命名创作" : title).\(source.pathExtension)")
        try? FileManager.default.removeItem(at: named)
        try? FileManager.default.copyItem(at: source, to: named)
        _ = LibraryStore.importImages(from: [named])
        if let id = LibraryStore.contentID(of: named) {
            ImageGenService.recordSaved(id: id, prompt: prompt,
                                        description: candidateDescriptions[candidate.imagePath] ?? "")
        }
        try? FileManager.default.removeItem(at: named)
        refreshLocalLibrary()
    }
}
