# Mac 壁纸系统 — 工程 PRD：UI 壳搭建

> 用途：直接喂给 Claude Code 执行的工程文档
> 策略：先搭完整 UI 壳 + mock 数据，后续逐步接入真实能力
> 创建日期：2026-07-03

---

## 0. 上下文

你正在为一款 macOS 桌面壁纸管理应用搭建 UI 壳。这是一个从零开始的 SwiftUI App 项目。

**已有资产**（可复用逻辑，不复用项目结构）：
- `/Users/tequilasuno/claude/ai-wallpaper-app/` — 垂直切片 demo，包含壁纸渲染、信号读取、推荐算法等已验证模块
- `/Users/tequilasuno/Desktop/AI产品经理文档/项目/个人项目/种子库/` — 13 张种子壁纸图片

**不做**（本阶段明确排除）：
- 不接入真实 AI 模型（LLM / Embedding / Seedream）
- 不搭后端服务
- 不做 App Store 签名/沙盒
- 不做数据持久化（UserDefaults 存偏好足够，不上数据库）
- 不做网络请求

---

## 1. 项目初始化

### 1.1 创建方式

在 `/Users/tequilasuno/claude/` 下新建目录 `ai-wallpaper`，使用 SwiftPM 创建 macOS App 项目（不依赖 Xcode 项目文件）。

### 1.2 基本配置

- 最低部署目标：macOS 14.0 (Sonoma)
- App 类型：菜单栏应用（LSUIElement = true，无 Dock 图标）
- 入口：SwiftUI `@main App` 协议
- 窗口管理：`MenuBarExtra` + `Window`

### 1.3 项目结构

```
ai-wallpaper/
├── Package.swift
├── Sources/
│   └── AIWallpaper/
│       ├── App/
│       │   ├── AIWallpaperApp.swift          # @main 入口
│       │   └── AppState.swift                # 全局状态管理
│       ├── Views/
│       │   ├── MainWindow/
│       │   │   ├── MainWindowView.swift      # 主窗口容器（三 tab + AI 面板）
│       │   │   ├── TabBar.swift              # 顶部 Banner 导航栏
│       │   │   ├── LocalLibraryView.swift    # 本地库 tab
│       │   │   ├── CommunityView.swift       # 社区库 tab
│       │   │   └── CreateView.swift          # 自创建壁纸 tab
│       │   ├── Chat/
│       │   │   ├── ChatPanelView.swift       # AI 对话面板
│       │   │   ├── ChatBubble.swift          # 消息气泡组件
│       │   │   └── ChatInputBar.swift        # 输入框组件
│       │   ├── MenuBar/
│       │   │   └── MenuBarView.swift         # 菜单栏弹出面板
│       │   ├── Onboarding/
│       │   │   └── OnboardingView.swift      # 引导页（看图选 vibe）
│       │   └── Components/
│       │       ├── WallpaperCard.swift        # 壁纸卡片组件
│       │       ├── WallpaperGrid.swift        # 壁纸网格布局
│       │       └── WallpaperDetail.swift      # 壁纸详情弹窗
│       ├── Models/
│       │   ├── Wallpaper.swift               # 壁纸数据模型
│       │   ├── WallpaperMetadata.swift        # 10 维元数据模型
│       │   └── ChatMessage.swift             # 对话消息模型
│       ├── Services/
│       │   ├── MockDataService.swift         # Mock 数据提供（后续替换为真实服务）
│       │   ├── WallpaperManager.swift        # 壁纸管理（收藏/删除/设为壁纸）
│       │   └── WallpaperRenderer.swift       # 桌面渲染（从 spike 迁移）
│       └── Resources/
│           └── SeedLibrary/                  # 种子库图片（从现有种子库复制）
└── README.md
```

---

## 2. 数据模型

### 2.1 Wallpaper

```swift
struct Wallpaper: Identifiable, Hashable {
    let id: UUID
    let source: WallpaperSource        // .seed / .community / .generated
    var title: String
    var imagePath: String              // 本地文件路径
    var metadata: WallpaperMetadata
    var isFavorite: Bool
    var createdAt: Date
}

enum WallpaperSource: String, Codable {
    case seed, community, generated
}
```

### 2.2 WallpaperMetadata（10 维）

```swift
struct WallpaperMetadata: Codable, Hashable {
    var elements: [String]          // 图中元素
    var mood: [String]              // 情绪氛围
    var color: ColorInfo            // 色调
    var scene: [String]             // 场景类型
    var theme: [String]             // 主题风格
    var lighting: LightingInfo      // 光影
    var depth: DepthInfo            // 空间感
    var composition: CompositionInfo // 构图
    var temporal: TemporalInfo      // 时间感
    var energy: EnergyLevel         // 能量级别
}

struct ColorInfo: Codable, Hashable {
    var dominant: [String]
    var brightness: String          // light / dark / mixed
    var warmth: String              // warm / cool / mixed
    var contrast: String            // high / medium / low
}

struct LightingInfo: Codable, Hashable {
    var sources: [String]
    var direction: String           // frontlit / backlit / sidelit / ambient
    var intensity: String           // high / medium / low
}

struct DepthInfo: Codable, Hashable {
    var openness: String            // vast / open / medium / enclosed
    var layers: Int
}

struct CompositionInfo: Codable, Hashable {
    var focalPoint: String          // center / upper-left / upper-right / ...
    var weight: String              // top-heavy / balanced / ...
    var clearZones: [String]        // 适合放图标的区域
}

struct TemporalInfo: Codable, Hashable {
    var timeOfDay: String           // dawn / morning / afternoon / evening / night
    var season: String              // spring / summer / autumn / winter / any
}

enum EnergyLevel: String, Codable, Hashable {
    case veryLow = "very-low"
    case low
    case lowMedium = "low-medium"
    case medium
    case mediumHigh = "medium-high"
    case high
    case veryHigh = "very-high"
}
```

### 2.3 ChatMessage

```swift
struct ChatMessage: Identifiable {
    let id: UUID
    let role: Role           // .user / .assistant
    let content: String
    var wallpapers: [Wallpaper]?   // 推荐结果（assistant 消息可附带）
    let timestamp: Date

    enum Role { case user, assistant }
}
```

---

## 3. Mock 数据

### 3.1 MockDataService

提供以下 mock 数据：

**种子库壁纸**：读取 `Resources/SeedLibrary/` 目录下的真实图片文件，每张配一组手写的 mock 元数据。至少 5 张有完整 10 维标注。

**社区库壁纸**：用种子库图片复用，标注 source = .community，模拟 20-30 张（同一批图片换标题和元数据）。

**AI 对话 mock 回复**：硬编码 3-5 条预设回复模板。用户输入任何内容，随机返回一条 mock 回复 + 随机推荐 1-2 张本地库壁纸。延迟 0.5-1 秒模拟网络请求。

**自创建 mock**：用户输入描述后，延迟 2-3 秒，返回种子库中的随机 2 张图作为"生成结果"。

---

## 4. 页面与交互规格

### 4.1 菜单栏 (MenuBarView)

**触发**：点击菜单栏图标（SF Symbol: `sparkles`）

**面板内容**：
- 当前壁纸缩略图（小尺寸预览）
- "换一张" 按钮 → 从 mock 库随机选一张并调用 WallpaperRenderer 设为桌面
- "暂停/恢复" 切换
- 分隔线
- "打开主窗口" → 打开/激活主窗口
- "退出" → 退出应用

### 4.2 引导页 (OnboardingView)

**触发**：首次启动（检查 UserDefaults 中 `hasCompletedOnboarding`）

**内容**：
- 标题："选择你的风格"
- 4 个 vibe 选项，每个是一张壁纸缩略图 + 风格名称（如：宁静自然 / 科幻宇宙 / 城市夜景 / 极简抽象）
- 用种子库中 4 张不同风格的图
- 点击选择 → 存入 UserDefaults `selectedVibe` → 关闭引导页 → 打开主窗口

### 4.3 主窗口 (MainWindowView)

**窗口属性**：
- 默认尺寸：960 x 640
- 最小尺寸：720 x 480
- 标题栏风格：`titleBarStyle: .unified`（macOS 原生风格）

**布局**：
```
┌──────────────────────────────────────────────┐
│  [本地库]   [社区库]   [自创建壁纸]     ← TabBar │
├──────────────────────────────────────────────┤
│                                              │
│              内容区（随 tab 切换）              │
│                                              │
│                                              │
├──────────────────────────────────────────────┤
│  💬 描述你想要的壁纸风格...        [发送]       │
│     ← ChatInputBar（收起状态，常驻底部）        │
└──────────────────────────────────────────────┘
```

**AI 对话面板展开**：点击底部输入框或输入内容后，内容区下半部分滑出对话面板（高度占内容区 40-50%），显示对话历史。再次点击收起按钮或按 Esc 收回。

### 4.4 本地库 Tab (LocalLibraryView)

**内容**：
- 壁纸网格（WallpaperGrid）：3-4 列自适应网格
- 每个卡片（WallpaperCard）显示：缩略图 + 标题 + 来源标签（种子库/社区/自创建）
- 右键菜单 / hover 操作：设为壁纸、查看详情、删除、收藏/取消收藏
- 点击卡片 → 弹出 WallpaperDetail 详情面板（显示大图 + 10 维元数据）
- 顶部可选：筛选栏（按来源/收藏筛选）

**空状态**：不会出现（至少有种子库）

### 4.5 社区库 Tab (CommunityView)

**内容**：
- 与本地库类似的网格布局
- 每个卡片多一个"下载"按钮/图标
- 点击下载 → 加入本地库（mock：直接添加到本地库列表）
- 顶部：分类筛选（场景类型/主题风格 下拉选择）

**空状态**：显示 "社区库即将上线"（占位）—— 但 mock 阶段用假数据填充

### 4.6 自创建壁纸 Tab (CreateView)

**布局**：
```
┌──────────────────────────────────────────────┐
│                                              │
│    输入描述：                                  │
│    ┌─────────────────────────────────────┐    │
│    │  多行文本框（placeholder:            │    │
│    │  "描述你想要的壁纸，如：              │    │
│    │   安静的夜晚星空，深蓝色调"）          │    │
│    └─────────────────────────────────────┘    │
│              [生成壁纸] 按钮                   │
│                                              │
│    ── 生成结果 ──                              │
│    ┌──────┐  ┌──────┐                        │
│    │ 图1  │  │ 图2  │    ← 生成的候选壁纸     │
│    │      │  │      │                        │
│    └──────┘  └──────┘                        │
│    [保存到本地库]  [重新生成]                    │
│                                              │
└──────────────────────────────────────────────┘
```

**交互流程**：
1. 用户输入描述
2. 点击"生成壁纸" → 按钮变 loading 状态 → 延迟 2-3 秒
3. 显示 2 张候选壁纸（mock：从种子库随机选）
4. 用户点击选中一张 → 高亮选中态
5. 点击"保存到本地库" → 添加到本地库（source = .generated，title = 用户输入的前 20 字）
6. "重新生成" → 重新随机选 2 张

### 4.7 AI 对话面板 (ChatPanelView)

**布局**：从主窗口底部展开的抽屉式面板

**交互**：
1. 用户在输入框输入文字，按回车或点发送
2. 显示用户消息气泡
3. 延迟 0.5-1 秒，显示 assistant 气泡（mock 回复文字 + 1-2 张推荐壁纸卡片）
4. 推荐的壁纸卡片可点击：设为壁纸 / 查看详情 / 收藏
5. 支持多轮对话（mock 不理解上下文，每次独立随机返回）

**mock 回复模板**（随机选一条）：
- "根据你的描述，推荐这几张壁纸："
- "这些壁纸可能符合你的想法："
- "为你找到了以下匹配的壁纸："

### 4.8 壁纸详情 (WallpaperDetail)

**触发**：点击任意壁纸卡片

**形式**：Sheet / 右侧滑出面板

**内容**：
- 大尺寸预览图
- 标题、来源、创建时间
- 10 维元数据以标签形式展示（分组显示：元素、情绪、色调、场景…）
- 操作按钮：设为壁纸、收藏/取消、删除（仅本地库来源的可删）

---

## 5. 从 spike 迁移的模块

以下模块从 `/Users/tequilasuno/claude/ai-wallpaper-app/` 迁移，适配 SwiftUI 后使用：

| 模块 | 原文件 | 迁移方式 |
|------|--------|----------|
| WallpaperRenderer | WallpaperRenderer.swift | 复制并适配，用于"设为壁纸"功能 |
| SignalReader | SignalReader.swift | 复制，本阶段仅菜单栏显示当前信号状态，不驱动推荐 |
| Power | Power.swift | 复制，电池状态检测 |

**不迁移**的模块（本阶段用 mock 替代）：
- Recommender → 用随机选取替代
- ContextResolver / SignalConfig / TagSchema → 后续接入 RAG 时重新设计

---

## 6. 视觉风格

- 跟随 macOS 系统风格（SwiftUI 原生组件）
- 深色/浅色模式自适应
- 壁纸卡片：圆角 12px，hover 时轻微放大 + 阴影
- AI 对话气泡：用户右对齐蓝色背景，assistant 左对齐灰色背景
- 整体配色：不自定义主色，用系统 `accentColor`
- 字体：系统默认

---

## 7. 验收标准

搭建完成后，应用应该能做到以下全部：

- [ ] 双击 App 启动，首次弹出引导页（4 选 1），选择后进入主窗口
- [ ] 再次启动不弹引导页，直接进入主窗口
- [ ] 菜单栏图标常驻，点击弹出控制面板
- [ ] 菜单栏"换一张"能更换桌面壁纸
- [ ] 菜单栏"打开主窗口"能打开/激活主窗口
- [ ] 主窗口三个 tab 可自由切换，内容区随之变化
- [ ] 本地库显示种子壁纸网格，可点击查看详情
- [ ] 壁纸详情显示 10 维元数据标签
- [ ] 右键壁纸卡片可"设为壁纸"，桌面壁纸真实切换
- [ ] 社区库显示 mock 壁纸，可"下载"到本地库
- [ ] 自创建 tab 输入描述 → 点击生成 → 显示 2 张候选 → 可保存到本地库
- [ ] 底部 AI 对话输入框可展开对话面板
- [ ] 对话面板输入文字 → 收到 mock 回复 + 推荐壁纸
- [ ] 推荐的壁纸可直接设为桌面
- [ ] 深色/浅色模式切换正常

---

## 8. 后续接入计划（本阶段不做，仅记录）

搭建完 UI 壳后，按以下顺序逐步替换 mock 为真实实现：

| 顺序 | 接入内容 | 替换的 mock |
|------|----------|------------|
| 1 | 种子库真实元数据标注 | MockDataService 中的硬编码元数据 |
| 2 | Embedding 模型 + 向量索引 | 无（新增能力） |
| 3 | LLM 转写层 | AI 对话的随机回复 |
| 4 | RAG 检索流水线 | AI 对话的随机推荐 |
| 5 | 情景信号 → 自适应推荐 | 菜单栏的静态状态显示 |
| 6 | Seedream API 接入 | 自创建 tab 的随机选图 |
| 7 | 后端 + 社区库 | 社区库的 mock 数据 |
| 8 | 数据持久化 | UserDefaults / 内存态 |
