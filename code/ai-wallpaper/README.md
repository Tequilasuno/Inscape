# AI Wallpaper — UI 壳

macOS 菜单栏壁纸管理应用的 UI 壳（SwiftUI + SwiftPM），全部数据为 mock，后续按接入计划逐步替换为真实能力。

## 运行

```bash
Scripts/make-app.sh        # 构建并组装 build/AIWallpaper.app（可双击启动）
open build/AIWallpaper.app
```

也可以 `swift run` 直接跑（无 App 包装）。

- 最低系统：macOS 14.0 (Sonoma)
- 菜单栏应用（无 Dock 图标），点击菜单栏 ✨ 图标打开控制面板
  - 如果装了菜单栏管理工具（iBar/Ice 类），新图标可能默认进隐藏区，需在管理工具里设为常显
- 首次启动弹出引导页（4 选 1 vibe），选择后进入主窗口
- 重置引导状态：`defaults delete local.aiwallpaper.uishell hasCompletedOnboarding`

## 结构

- `App/` — 入口 + 全局状态（AppState）
- `Views/DesignSystem/` — **主题层**（Theme.swift：token 双轴 = 风格 × 明暗外观）+ 通用组件（Components.swift：渐变主按钮/chips/面板/带单位数值滑杆）
- `Views/` — 主窗口三 tab（本地库/社区库/自创建）、AI 对话抽屉、菜单栏面板、引导页、壁纸组件
- `Models/` — Wallpaper / 10 维元数据 / ChatMessage
- `Services/` — MockDataService（mock 数据源）、WallpaperManager、WallpaperRenderer（桌面层窗口渲染，从 spike 迁移）、SignalReader、Power
- `Resources/SeedLibrary/` — 13 张种子壁纸

## UI 设计系统（2026-07-07 起，S1 风格落码）

按 image2 美术稿（`AI产品经理文档/项目/个人项目/种子库/ui美术/`）重设计全部界面：

- **主题 = 风格 × 外观**双轴：`ThemeStyle` 协议 + `ThemeS1` 实现（暗夜液态玻璃），所有颜色为明暗动态色（`NSColor(name:dynamicProvider:)`），视图只引 `DS.theme.*` token 不写死。新风格 = 新增一个 ThemeStyle 实现
- **外观切换**：跟随系统（默认）/ 浅色 / 深色，入口 = 主窗口 tab 栏右侧 ◐ 菜单 + 菜单栏面板；实现 = `NSApp.appearance` 全局覆盖（含菜单栏 popover），持久化 `appearanceMode`。画布/壁纸内容不随外观变
- 主窗口：居中胶囊 tab 栏（选中=渐变填充）、筛选 chips、卡片内渐变标题遮罩、胶囊 AI 输入条 + 渐变发送钮、对话抽屉圆角浮层（展开压暗背景，点背景收起）
- **动效实验室 2.0**：三栏 + 底部时间轴（对齐 WE/AE）——左图层栏（缩略图+能力徽标+悬停操作）/ 中画布（三模式互斥+顶部模式横幅）/ 右选中层属性（视差、效果卡带**作用区域行**、骨骼折叠行）/ 底部全图层时间轴（刻度+菱形关键帧可拖动+点击弹出编辑+播放头与场景实时同步 `scene.playbackTime`+暂停）
- 设计 token 表：`mac壁纸系统/设计稿-AI壁纸应用/风格S1-设计token.md`（含明暗双色板、B1 采纳清单）
- 待做（美术稿已定，引擎未支持）：撤销/重做（无 undo 栈）、工程显式时长（文件 v4）

## 动效实验室 · 引导流程（2026-11-19 起，M1）

规格：`docs/工作流规格/实验室引导流程/实验室引导流程规格.md`（v1.1）。实验室从「两个工作台」改为**一步一问**：画面 → 取景 → 看图（系统） → 哪里会动 → 感觉 → 氛围 → 景深 → 完成（配方页）。人物分层 / 人物动作在 M2。

- **配置即数据**：`Resources/LabFlow/` 三份 JSON（步骤与引导任务 / 选项→参数映射与规则 / 对话操作）。首次启动拷到 `Application Support/AIWallpaper/LabFlow/`，之后优先读磁盘副本可现场调参；磁盘副本没被手改过时会跟随包内新版本更新（`.<名>.seeded` 记录上次拷贝的哈希）。启动时做引用校验，坏引用整份回退包内版本并记日志
- **分工**（规格 §1.1）：AI 做得好又便宜的自动做（看图、推荐、强度换算）；AI 做不好或贵、用户一两下能做的交给用户（点 / 刷区域、点布料固定端、拖取景框），**教练气泡**带着做——文案与即时检查全在 `lab-flow.json` guides，本地计算、不调模型
- **代码**：`LabFlowConfig`（加载校验）· `FlowEngine` / `FlowPredicates` / `FlowDefaults`（可见步骤、默认规则、失效重算）· `LabCommand`（纯函数命令，撤销用 50 步快照栈）· `LabAnalyzer`（标注 / 域路由 / 亮度，按图片内容哈希缓存 `LabAnalysis/`）· `GuideChecks` / `MaterialGuesser`（即时检查、本地猜材质）；`LabController` 只编排，`LabView` 只展示
- 工程 **v6**：只加字段、全部有默认值，v5 文件照常读（视为已完成，直接进配方页）；`framing` 取景矩形、`feel` / `wind` / `parallaxChoice`、`flow`（当前步骤 / 答案 / 已到达）；布料 `anchor` 由用户点的固定端决定（替代包围盒顶边）
- 默认路径（一路「下一步」）不让用户干活、不花钱：会动的地方可以为空，仍有氛围 + 景深
- **自测**：`bash Scripts/labflow-selftest.sh` —— 无界面驱动 LabController 跑 M1 验收（30 项）+ 离屏截图，输出 `build/labflow-selftest/`；会备份 / 恢复你的当前工程与磁盘配置
- ⚠️ 魔棒在低对比画面（水彩、厚涂）上常只选中一小块，色差泛洪 + 边缘截止都试过，分不开溪水与草岸（2026-11-19 参数网格实测）→ 连续两次太小自动换画笔（`autoSwitchToBrushAfterTinyWand`）；水彩的水偏青绿（色相 ~143°），猜材质加了「亮、淡、在下半部 → 水面」规则
- ⚠️ 异步分析回来时必须比对加载代次（`loadGeneration`），不能只比图片路径：启动时恢复旧工程的分析可能晚于新开工程返回，同一张图时会把用户拽回旧步骤（自测抓到）
- **M2 人物**（2026-11-19）：`PersonSplitter`（Vision 前景实例分割 → 裁切人物 + 补洞背景 + 骨骼链，按「原图哈希 + 遮罩哈希」缓存 `LabPerson/`）· `BlinkService`（改图得闭眼帧 → 头部差分 → 眼皮层；只有成功才计费）· `ImageGenService.edit`（带图改图）· LabScene 人物层（PuppetSystem 呼吸 / 整体轻摆降级 / 投影 / 眨眼共用一张变形网格）；层深度来自 `parallax.slotDepth`
- ⚠️ 动漫图别用 `VNGeneratePersonSegmentationRequest`（覆盖 0.0–0.5%，等于失效），用 `VNGenerateForegroundInstanceMaskRequest`；姿态必须校验落在人物遮罩上（会落到背景里的半透明人形）
- ⚠️ 人物层的任何变化都要触发场景重建（`refreshScene` 的结构比较里有 `person`）：漏了就会出现「开了投影 / 标了骨骼 / 眨眼生成成功但预览没变」（自测抓到）
- 自测里眨眼用 `BlinkService.editOverride` 注入模拟闭眼图，不调真实接口；真实接口单独跑：`AIWALLPAPER_BLINK_LIVE=1`（约 ¥0.13），`AIWALLPAPER_BLINK_REPLAY=<闭眼图>` 复用已生成的闭眼图不再花钱
- ⚠️ 眨眼差分别用单阈值：改图会顺带轻微重绘整张脸、挪动轮廓，单阈值 24 会把整张脸和人物边缘的背景都带进眼皮层（眨眼时脸闪、边上冒一块背景）→ 遮罩内收 + 双阈值生长（2026-11-19 真实改图实测）
- **M3**：头发分区 / 饰品挂点 / 眼睛的引导任务与数据（`HairZone` / `AccessoryPin` / `eyeCenters`）、`PartTiming` 时间偏移；动画在 `WEDerived/PersonPartsShader.swift`（⚠️ WE 派生，发布前处理）
- **M4 对话抽屉**：`Services/LabChatService.swift`（操作表与提示词来自 `lab-chat-intents.json`，模型 defaults `labChatModel`）；工程类操作合并成一个撤销步；自测用 `LabChatService.replyOverride` 模拟回复，真实模型用 `AIWALLPAPER_CHAT_LIVE=1` 单独跑（2026-11-19 实测 6/7；模型可能只给 `setTool` 漏 `startGuide`，代码已兜底）
- **M5**：材质「流水」「云」+ 画流向（`drawFlow`，方向图存权重图 GB，0.5 = 跟风向）、树叶改 foliagesway 式波形（`WEDerived/MaterialShadersM5.swift`）；对话「水流反了」= `flipFlow`
- **界面 v2：即梦式**（2026-11-19，规格 §3.0）：开始页 `LabStartPage`（参考图 + 一句话 + 胶囊 + 模板墙）→ `LabController.autoRun` 一键走完默认路径 → 工作台（`LabView` 画布浮动工具条 + 底部输入框 + 版本栏，`LabSidePanel` 右侧栏）；模板在 `lab-presets.json templates`；版本是会话内快照（未持久化）
- ⚠️ 自测里的旧用例按步骤逐步走：`LabController.autoDefaults = false`；界面截图用离屏窗口 `NSHostingView.cacheDisplay`（`ImageRenderer` 画不出 TextField / Menu / Toggle，显示成黄色禁止符号）；静态布局里溢出要 `frame(minHeight: 0, maxHeight: .infinity)` 才能顶对齐裁掉（只写 maxHeight 不限高）
- **WE 壁纸复刻（学习 / 验收用，2026-11-20）**：`DynamicWallpaper/WEImport/`（scene.json 解析、`WEPlayerScene` 图层播放器、SceneScript 运行时（JavaScriptCore）、粒子子集、音频频谱）+ `WEDerived/WEEffectStack.swift`（⚠️ WE 派生：效果栈合成一个着色器——坐标类倒序复合 → 取样 / 生成 → 颜色类顺序叠加）。对比：`bash Scripts/we-replica.sh <壁纸目录> <录屏.mp4> [输出] [秒]` → `report.md` / `并排对比.mp4` / 运动热力图；精灵壁纸 2361311395 8/8 通过
- ⚠️ 复刻指标先用对照实验校准再信：全静止 / 幅度减半 / 去掉某个效果都必须判不过（`AIWALLPAPER_WE_CONTROL=static|half|nogodrays`）。踩过：周期检测抓到 H.264 关键帧间隔（0.47s），两边一样就「通过」；体积光拆成两项时「去掉体积光」也能拿 90% → 改成每个功能一项
- **工作室：两层流程（2026-11-20，录全流程视频用）**：实验室开始页放一张图 →「开始」进入 `Views/Studio/`：① 画面准备（诊断分辨率 / 比例 → 一键适配：超分 + AI 补两侧或裁切，Mac 屏幕样机里拖分割线对比）② 拆分图层（说一句话 → 视觉模型标框 → Vision 实例分割抠边，认不出退魔棒 / 框；确认 / 画笔橡皮微调 / 自己圈；拆完补底图 + 「图层炸开」动画）③ 动效与图层（每层：呼吸 / 微风摆动 / 飘动 / 漂浮 / 旋转 / 光影，幅度速度景深；飘落特效层、边框层（导入 PNG / 滚动花边）；上下顺序）④ 应用到桌面（重启恢复）。工程：`DynamicWallpaper/Studio/`（`StudioProject` / `StudioSegmenter` / `StudioSplitter` / `StudioScene` 转成 WEScene 交给 WE 播放器）。自测 `bash Scripts/studio-selftest.sh <图>`（`STUDIO_AI=1` 真实接口，`STUDIO_APPLY=1` 真设桌面后撤掉）
- ⚠️ 截图验证 3D 动画要按窗口编号抓真实合成画面（`screencapture -l`）：`cacheDisplay` 走绘制路径，拍不到 rotation3DEffect / scaleEffect
- ⚠️ 魔棒在暗图上容易一次漫到大半张：容差 0.08，一次超过 45% 自动撤回并提示换画笔；识别退到「框内魔棒」时选区可能带框的直边（真实识别走实例分割没有这个问题）
- **适配屏幕（投资人 demo，2026-11-20）**：`Services/WallpaperFitService.swift`——端上 Real-ESRGAN 4× + AI 扩图（改图接口指定最接近屏幕的比例，约 ¥0.13/次）+ 在 AI 图里定位原画（灰度归一化互相关）后贴回超分原图、羽化接缝；调试 `AIWALLPAPER_FIT_TEST=<图> AIWALLPAPER_FIT_OUT=<目录>`（`AIWALLPAPER_FIT_AI=0` 不花钱）
- ⚠️ 扩图不指定 aspect_ratio 时模型会出方图并重新构图（人物挪位）→ 贴回原图出现「两个人」重影；定位相关度 < 0.6 直接判失败不贴
- ⚠️ WE 播放器只在对比工具里用，不提供「导入 WE 壁纸」功能（用户 2026-11-20 拍板不做）
- ⚠️ 桌面渲染器要等真的渲染过几帧再按遮挡 / 电池策略暂停（`WallpaperRenderer.FrameCounter`，最多等 8s）：固定等 0.5s 时大场景画不出首帧，桌面只剩清屏色
- ⚠️ 对比工具别并行跑：每个进程存帧序列，4 个并行把 16GB 内存撑爆卡死（2026-11-20）。现在帧存 8 位、整图位移抽帧时就地算，单个约 1.2GB
- **AI 精细分层**（付费 ¥0.52，人物卡片里）：`Services/FineSplitService.swift`（绿幕 → 4 路改图 → 抠像 → 看得见的像素用原图 → 前发切发根 + 几束 → 质检，不过不扣费）；自测用 `FineSplitService.editOverride` 喂 v7/v8 实测图
- ⚠️ 分层切口必须硬切 + 两侧重叠约 2px：软过渡叠回去透明度凑不满（额头透浅色带），不重叠则贴图采样留 1px 亮线
- ⚠️ 光头脸层会盖住整个头顶：归属时脸层颜色对不上就让给后面对得上的层（只对脸，别的层放宽会把发梢边缘分给后发）；真实接口 `AIWALLPAPER_FINESPLIT_LIVE=1`（约 ¥0.52），`AIWALLPAPER_FINESPLIT_REPLAY=<目录>` 复用提取图
- 材质「快 / 慢」走 `MaterialEffect.speedScale`（水面的 secondary 是波光，不是速度）
- ⚠️ SKShader 里 `u_` 自定义变量只在 `main()` 可见（SpriteKit 转 Metal），辅助函数取不到 → 当参数传；编译失败只打日志不崩溃、画面静止，自测脚本已拦截 `SKShader failed`
- ⚠️ 单图层的头发 / 饰品位移必须按像素封顶（头发 6px、饰品尖端 8px），照搬 WE 分层作品的参数会把周围像素甩进皮肤
- ⚠️ `RegionMask.boxBlur` 内部跑 3 遍，有效半径约为参数的 3 倍；拿它做腐蚀 / 膨胀时按 1/3 设参数（否则小人物的脸会被整个腐蚀掉）

## 动效实验室 v3 引擎层（2026-10-11 起；界面已被上面的引导流程取代，工作台标签页与图层栏已移除）

规格：`docs/工作流规格/动效实验室v3规格.md`；交互画板：`docs/设计稿-AI壁纸应用/实验室v3-交互分图.html`。入口统一为卡片右键 / 自创建结果的「✨ 做成动态」，菜单栏可直达。

- **固定层级**（不可增删，只能开关可见性）：前景 / 氛围·人物前 / 人物（下一阶段）/ 氛围·人物后 / 背景
- **背景工作台 · 让原图动**（`DynamicWallpaper/MaterialCatalog.swift`）：用户圈区域（点选=魔棒 / 框选 / 补画 / 擦除，`RegionMask.swift`）→ 选材质（水面 / 树叶草 / 布料 / 灯光星星）。位移以像素计（2560 宽基准），每种材质双线标定（可见下限～安全上限，强度滑杆只在两线间映射）；权重图 R = 区域羽化 × 线稿保护，G = 布料锚点（上固定、下摆动）；水面波光为哈希随机闪点
- **背景工作台 · 添加氛围**（`LabScene.swift` AtmosphereFactory）：浮云 / 薄雾（Kenney CC0 烟雾贴图，预处理为白色 + 原透明度）、花瓣 / 落叶（代码绘制）；元素按生命周期淡入→漂移→淡出、相位错开、周期带随机微差；默认区域带（天空带 / 地平线带 / 全屏）可在画布上拖动缩放；人物前/后层级；全局风向统一驱动
- **推荐与质检**：按标注（scene/elements）+ 背景亮度饱和度推荐材质与氛围；选区 >35% 自动降强度并提示；亮灰背景加云雾时提示改花瓣
- **背景选项**：图片，或纯色 / 竖向渐变（暗色饱和预设）
- 工程 v5（`LabProject.swift`）：当前工程自动保存 `DynamicProjects/lab-current.json`；桌面动效 `_currentDesktop.json` 重启恢复；**v2–v4 旧工程不再读取、启动时清理**
- 预览默认暂停；「按住对比原图」；「还原」移除全部效果（原图只读）
- 底座保留：桌面渲染（SKView 30fps）、电源/遮挡暂停、视差、`PuppetSystem` + `LayerSplitter`（人物工作台阶段复用）
- ⚠️ **着色器时间用自定义 `u_t`（LabScene.update 每帧写入），不用内置 `u_time`**：内置时间按真实时钟走、不随场景暂停冻结，离屏渲染测试时也不推进（2026-10-11 实测踩坑：效果"完全不动"）
- ⚠️ SpriteKit 染色是乘法：灰色贴图 × 白色仍是灰 → 氛围贴图需预处理成纯白 + 原透明度
- 已知限制（v1）：浮云不会被树冠等前景物遮挡；人物工作台未实现

## 本地库数据源（2026-07-07 起）

本地库**实时读取**用户维护的壁纸目录（`LibraryDirectoryService`）：

- 目录：`~/claude/AI情景壁纸/assets/种子库/壁纸库`（改路径编辑 `LibraryDirectoryService.directoryPath`）
- 启动扫描 + 文件系统监听，目录里增删图片 UI 自动刷新（0.5s 防抖）；标题=文件名
- 收藏按"路径派生的稳定 ID"在刷新间保留；社区下载/自创建的运行时条目不受刷新影响
- 目录图片暂用占位元数据（"待标注"），等标注流水线接入
- ⚠️ 首次启动 .app 时 macOS 会弹"访问桌面文件夹"授权，需点允许，否则本地库为空

## AI 接入（OpenRouter，2026-07-07 起）

四个模型位选型（对话确认过程见项目文档《项目说明与进度总览》）：

| 槽位 | 模型 | 说明 |
|------|------|------|
| 元数据标注 | `qwen/qwen3-vl-235b-a22b-instruct` | AnnotationService：启动/目录刷新自动**增量**标注（降采样 768px 送图 → 10 维 JSON），缓存按稳定 ID 存 `Application Support/AIWallpaper/Annotations/`，成本≈¥0.004/张。换模型：defaults `annotationModel`。**标注规范（2026-07-13）**：`VocabularyStore` 单一事实源（`Vocabulary.json` v2：mood12/scene14/theme10 受控词表+14 基础色字规则+elements 粒度规则）——prompt 动态注入、返回后校验（同义改写/超表词剔除进 `VocabCandidates.json` 候选池）、标注记 vocabVersion、设置面板一键重标旧版；检索同义组由词表派生（两端同源）。规格：项目文档 工作流规格/标注规范规格.md |
| 对话推荐 | `z-ai/glm-5.2` 起步 | ChatService（RAG v1）：情景信号 + 全量标签清单进上下文（库小免 embedding），输出 `{reply, recommend:[序号]}`；无 key 自动回退 mock。换模型：defaults `chatModel`。**banner 首查不走模型，三级路由**：LibrarySearch 传统词表检索（反向包含匹配免分词 + 同义词字典 `Application Support/AIWallpaper/SearchDict.json` 可微调 + 10 维加权评分 + 情景加成）——本地 topScore≥5 直接给；本地不够 → 检索社区库并**自动切到社区库页**展示甄选结果（横幅+清除，AppState.communitySearchResults）；都不行才落模型/mock。抽屉多轮对话仍走模型 |
| 图像生成 | `bytedance-seed/seedream-5-0-flash` | ImageGenService（2026-10-10）：自创建页文生图，chat/completions + `modalities:["image"]`，$0.018/张、~11s、**原生 2560×1440 免超分**，候选图落 `Application Support/AIWallpaper/Generated/`（**启动时清理未保存候选**），保存=导入托管库（自动标注即复检）+ 写 `Generated/saved.json` 存档索引（描述/扩写/模型；托管库 scan 据此恢复来源=自创建，否则重启后显示为种子库）。前置 PromptAssembler：片段库 `PromptFragments.json`（首用生成空库，平铺「keyword/synonyms/guidance」）反向包含匹配 ≤4 条 → deepseek 扩写 A 字面/B 联想两版 → 代码追加层1 壁纸定值（无文字水印/留白）。会话预算同一描述 ≤3 批。无 key 回退 mock。换模型：defaults `imageModel`；比例：`imageAspectRatio`（默认 16:9）。⚠️ **Seedream 不支持 16:10**，传了会静默退回 2048×2048 方图；Qwen-Image 系须走 `/api/v1/images`，本服务未适配 |
| Embedding | 暂无 | 库 <几百张用全量上下文；变大后接本地 bge-m3 |

⚠️ **OpenRouter 静默升级坑**（2026-07-10，bad case #10）：上游把 `deepseek-v4-flash` 升级为 reasoning 版（`-20260423`），思考段吃光 max_tokens 后 content 为空、报"模型返回为空"。OpenRouterClient 已统一带 `"reasoning": {"enabled": false}`（非 reasoning 模型忽略此参数）。教训：托管 API 的模型行为会被静默改变，同名模型 ≠ 同一行为，AB 结论有保鲜期。

**key 配置**（任选其一，key 不要进代码/对话）：

```bash
# GUI 应用推荐（open 启动的 App 读不到 shell export）：
echo "sk-or-xxx" > ~/Library/Application\ Support/AIWallpaper/openrouter.key
# CLI / swift run / 评测脚本：
export OPENROUTER_API_KEY=sk-or-xxx
```

**对话模型 AB 终选**：`swift Scripts/chat-eval.swift` → 跑 glm-5.2 / kimi-k2.6 / deepseek-v4-pro / deepseek-v4-flash × 6 组测试对话，报告出到 `build/chat-eval-report.md`（成功率/JSON 合规/延迟自动统计，推荐命中人工判读）。

## 分辨率管线 + 超分（2026-07-08）

三档判定（依据 2021–2026 MacBook 原生分辨率带 2560–3456 × 视差过扫描 1.12）：压缩档 >3840 长边降采样、原样档 2560–3840、超分档 <2560 走 **Real-ESRGAN anime_6B（端上 Core ML，4×，超限再降回 3840）**。原图只读，副本进 `Application Support/AIWallpaper/Optimized/<稳定ID>.heic`（+.note.txt 知情记录）。保底哲学：**全自动零界面**，仅状态文字 + 图层属性小字；关闭：defaults `autoUpscale -bool false`；电池供电搁置，接电续跑。

Core ML 三坑（已解）：弹性尺寸模型在 ANE 每个新尺寸重新特化编译极慢 → 必须 `.cpuAndGPU`；fp16 模型 GPU 路径返回 float16 MLMultiArray → vImage 转 float32；无 Xcode 时 make-app.sh 用 `swift -e MLModel.compileModel` 预编译模型。

## 布局（2026-07-08 起：三 tab）

本地库 / 社区库 / **自创建（= 创作入口：自然语言生成为主区，动效实验室为页内二级视图）**。实验室三入口：自创建页内链接、生成候选卡「进实验室精修」、本地库卡片右键「进入实验室」、菜单栏直达；控制器挂 AppState 保活。主窗右上设置齿轮：外观 / 风格（S1 液态玻璃 / S2 黑丝绒）/ 电源分组（电池动效·电池高清化）/ 自动高清化 / 自动标注 / 开机自启。

## 主题风格（2026-07-10 起双风格）

`Views/DesignSystem/Theme.swift`：**黑丝绒为唯一设计**（Resend 风：纯黑画布+发丝线描边+鸢尾紫；暗色定义=暗为黑、吸睛点为高光；浅色值为占位待校准），ThemeStyle 协议 14 个明暗双值 token，只保留明暗外观轴（跟随系统/浅色/深色）。2026-07-10 拍板撤销风格双轨：S1 液态玻璃已删（两套风格都是深色向设计，双轨只制造混乱——用户切到 S1 后光场全失效即实证）。设计定义与高级感手册：项目文档 设计稿-AI壁纸应用/风格S2-设计token.md。（曾有自创建页 SceneKit 旋转魔方，2026-07-10 必要性评估后移除——装饰性持续渲染违反电源纪律；Three.js 复刻原型归档于项目文档 设计稿-AI壁纸应用/魔方原型/，留作官网素材。）

**静态光场 UI 语言**（S2 专属，`Views/DesignSystem/LightField.swift`）：零持续渲染的美术——烘焙光场（左上太阳光晕+斜向光带+右下紫晕，纯渐变）、承光描边（`litBorderGradient`，全组件共享左上光源方向）、噪点颗粒（160px 静态纹理明暗双版）、**背景氛围底**（`壁纸库/应用背景/` 目录的固定背景图模糊一层作画布氛围——多张图按明度自动配外观：暗色外观取最暗、浅色取最亮；目录空则回退当前壁纸；AmbientBlur 按路径缓存）、衬线 hero（引导页）、hover 光泽扫过（`.sheenOnHover`）、tab 切换一次性入场。全部静态层或事件驱动，无常驻帧循环；S1 风格下自动退化。

## 电源策略（2026-07-08 规格 / 2026-07-10 ①-④拍板落地，规格见项目文档《电源策略规格》）

任务三分类：**A 持续渲染**（桌面动效，独立开关默认电池暂停）/ **B 后台批处理**（超分，默认等接电）/ **C 用户主动触发**（拆层/模板/对话/标注，永不推迟）。统一判定入口 `PowerPolicy`（Services/Power.swift）——A/B 类任务跑之前必须问它，不各写各的电源判断。

- **低电量模式无条件覆盖**：系统低电量模式开启时 A、B 类全停，无视应用内开关（NSProcessInfoPowerStateDidChange 实时监听 + 2s 轮询兜底）；C 类不受影响。菜单栏面板显示策略状态行（如"动效：低电量模式，已暂停"）
- **遮挡即暂停**（默认开）：2s 轮询 CGWindowList，前方存在他人普通窗口（>2% 屏幕面积）即暂停动效，桌面可见恢复；完全遮挡监听保留双保险。回退：defaults `pauseOnAnyCover -bool false`
- 电池开关：`allowMotionOnBattery`（动效）、`upscaleOnBattery`（超分电池也跑）——设置齿轮「电源」分组/defaults 均可改，出厂默认全关（省电优先）
- **耗电实测基准**（电池供电跑 `Scripts/power-bench.py`，ioreg 整机功率 A/B 对照）：动效 +1.27W ≈ 2.4% 电池/小时；超分 +10W 瞬时 ≈ 0.13% 电池/张。遮挡即暂停后动效仅在桌面可见时耗电
- 已知坑：清理缓存的 prune 必须防空扫描（TCC 权限确认期间目录暂不可读会误删全部副本，已加守卫）

## 当前为 mock 的能力

（无 key 时）AI 对话与自创建生成回退 mock；社区库数据（内置种子图复用）、目录图片的元数据（占位）。数据不持久化（仅 UserDefaults 存引导页偏好 + 动效工程另有存盘）。

## 注意

- "设为壁纸"走桌面层窗口渲染（为将来动态壁纸铺路），App 退出后桌面恢复系统壁纸，属预期行为。
- 电池供电时动效自动暂停（spike 机制），切图退化为直接切换（无 1.2s 淡入）。
- 菜单栏图标用 NSStatusItem + NSPopover 实现而非 SwiftUI MenuBarExtra：MenuBarExtra 在 macOS 26 上状态项无法上屏（窗口始终 offscreen），且 accessory 应用必须在 applicationDidFinishLaunching 时机创建状态项，晚了（如 onAppear）不上屏。
- 工程 PRD 见 `AI产品经理文档/项目/个人项目/mac壁纸系统/工程PRD-UI壳搭建.md`。

## 调试开关（defaults，域 local.aiwallpaper.uishell）

- `debugDock -bool true`：保留 Dock 图标并抬高窗口层级（自动化测试用）。窗口层级在 showMainWindow 时直接抬到 21——macOS 26 合作式激活下后台启动的应用可能拿不到 key，只靠 didBecomeKey 抬层会一直被程序坞的 layer-20 命中层挡住点击
- `debugOpenMenuBarPanel -bool true`：启动 2 秒后自动弹出菜单栏面板
- `appearanceMode`（system/light/dark）：外观模式，UI 里可切
- SwiftUI 坑（macOS 26）：**ScrollView 里的 Menu 若 label 撑满宽度（frame maxWidth: .infinity）会点不开**，需 `.fixedSize()`；ZStack 里全用 offset 定位的子视图会尺寸塌陷被父容器居中，需先放 `Color.clear` 撑满
- 坐标类坑（bad case #4，实测定标）：**`.position` 会把视图包进撑满父容器的包装层——gesture 若绑在 .position 之后，location 回到父容器坐标**（必须 gesture → frame → position 顺序）；遮罩画布的翻转全链只允许一处（写入侧翻 + 显示 downMirrored 为定标组合），"写入翻+显示去翻"会奇偶抵消等于没改
- `AIWALLPAPER_LABFLOW_SELFTEST=<图>`（环境变量）：只跑实验室引导流程自测然后退出，不建菜单栏、不碰桌面；用 `Scripts/labflow-selftest.sh` 调
- 离屏截图坑：`ImageRenderer` **不画 ScrollView 的内容**（卡片区空白）、SpriteView 画成「禁止」占位图 → 自测里用 `labStaticLayout` 环境值把 ScrollView 换成 VStack，场景另用 `SKView.texture(from:)` 截
- SwiftUI 坑：**`.mask` 要放在 `.offset` 之前**——offset 只移动绘制、不移动布局，之后再 mask 会按未偏移的坐标裁（取景框右侧被裁掉一条，2026-11-19）
- 测试方法教训：**验证位置类功能必须点非对称的具体位置**——对角线笔画上下镜像后仍是对角线，肉眼根本看不出翻转；诊断坐标链用"探针打印 UV + 截图量白点"两点定位，一次就能把 视图层/数据层 的锅分开

### AI 补底 + 模型对比（2026-11-20）

- `Services/InpaintService.swift`：拆层后被拿走的地方（各层选区并起来、外扩 1.2%）涂纯绿 → 改图模型只补绿区 → 洞外一律用原图、接缝羽化。质检：洞外平均色差 > 28 判「模型重画了整张」不采用、回退本机补底。约 ¥0.13/次。
- 入口：拆层页「AI 补底」开关（缺省打开，记住上次选择，defaults `studioAIInpaint`；免费自测会临时关掉、跑完恢复）；拆完后背景层检查器可「本机补 / AI 补」来回切、或「让 AI 重新补一次」。
- 模型可换：defaults `inpaintModel`（补底）、`outpaintModel`（扩图），缺省都用 `imageModel`（Seedream 5.0 flash）。`ImageGenService.edit(model:)`，Gemini 系出图要 `modalities: [image, text]`。
- 实测对比（`research/demo-适配测试/补底对比/`、`扩图对比/`）：补底 4 个 AI 模型都远好于本机 pull-push（本机是一团糊）；Seedream ¥0.13 无缝、Nano Banana 2.1 ¥0.28、Gemini 3.1 Flash Image ¥0.49 洞边有一道弧形接缝、Gemini 3 Pro Image ¥1.00。扩图 Seedream 明显最好，两个 Gemini 两侧画风 / 色调断开。→ 默认保持 Seedream。
- 调试：`AIWALLPAPER_INPAINT_TEST=<整图> AIWALLPAPER_INPAINT_OUT=<目录> AIWALLPAPER_INPAINT_MODELS=a,b,c`（洞 = Vision 前景实例，出对比图）；`AIWALLPAPER_FIT_MODEL=<模型>` 换扩图模型。需用 `Scripts/make-app.sh` 打出的 .app 跑（裸二进制不输出）。

### 去掉乱入的文字 / 界面（2026-11-20）

- `Services/OverlayCleanService.swift`：上传后视觉模型（qwen3-vl，约 ¥0.01）找「叠在画上、不属于画作」的东西（搜索框、用户名、日期、#话题、水印、两侧翻页按钮、贴边半截字），画里本来的字（招牌、海报）不算；画面准备页出「画面干净度」卡 + 原图上红框，开关缺省打开。一键适配时放在最前：先擦（走 InpaintService 绿洞法，¥0.13）再切掉四边 0.6%（截图边框 / 分割线），然后才超分、扩图。
- 坑：Apple Vision 文字识别在 macOS 26 上不可用（accurate 档返回 0 条、fast 档乱认、文字框检测会把霓虹招牌也框进来），所以改用视觉模型找。
- 坑：羽化接缝的高斯模糊要先 `clampedToExtent()`，不然图外当黑，贴边的洞只补一半（截图边上的字擦不干净）。已修在 InpaintService。
- 拆层：两样东西被 Vision 认成同一块实例（如人前面的细藤蔓）时，后面那样不重复给，提示用户自己圈；默认动效按名字匹配时人物优先（「草帽」含「草」曾被当成植物）。
- 自测可换图：`AIWALLPAPER_STUDIO_TITLE / _TEMPLATE(none) / _DESCRIBE / _MANUAL=0`；`AIWALLPAPER_STUDIO_VIDEO=1` 末尾导出 8 秒 30fps MP4（鼠标绕圈看景深）；`AIWALLPAPER_STUDIO_RENDER=1` 只把当前工程导出 MP4（不花钱）。

### 前景遮挡单独成层 + 竹叶飘落（2026-11-20）

- `Services/OccluderPeelService.swift`：识别时被 Vision 并进主体的东西（`StudioSegmenter.lastMerged`，如挡在人前面的藤蔓）进拆层页「挡在前面的东西」卡片（缺省打开，¥0.13）。拆层时：改图模型去掉遮挡物、补全被挡住的手指 → 和原图做差（512 宽、轻模糊、阈值 = 底噪中位 × 2.5，至少 22，软过渡 28）得软遮罩 → 干净图（遮罩外扩处用 AI、别处原图）+ 遮挡物层（原图 × 遮罩）。人物 / 背景从干净图拆（`StudioSegmenter.refine` 在干净图上重算选区，面积 0.6–1.6 倍内才换），遮挡物整屏一层放最前，缺省轻微摆动。质检：遮罩占比 0.3%–45% 之外判失败、回退旧做法。defaults `peelModel` 可换模型；工程记 `splitSourcePath`，事后「用 AI 重新补底」也用干净图。
- 已知局限：绿藤蔓压在绿色虚化背景上时，AI 补出来的颜色和原图差不多，做差抠不到 → 遮挡物层是零碎的几段，剩下的留在干净图里（不动）。人物微动时手指处不再露馅（手指在干净图里是完整的）。
- 竹叶飘落：`AtmosphereKind.bamboo`（Lab 预设 / 对话意图同步加了）。三档景深（远 45% 小淡慢、中 40%、近 15% 大且预先模糊）；颜色用逆光嫩绿 + 少量枯黄，绿色场景里也看得见。用户素材优先：`Application Support/AIWallpaper/Assets/竹叶/*.png` 有图就用。
- 自测：`AIWALLPAPER_STUDIO_PARTICLES=bamboo,…` 拆完后加飘落层；检查「前景遮挡单独成层」。

### 工作室眨眼（2026-11-20）

- 付费、一次性：拆出层（人物）的动效里点「眨眼」→ 视觉模型框出两只眼睛（约 ¥0.01；Apple Vision 人脸检测认不出插画脸，两张测试图都返回 0）→ `BlinkService`（与实验室同一套）改图出闭眼图（约 ¥0.13，按最接近原图的画幅出图，不然非 16:9 的图会出成方图对不齐）→ 只在眼睛框内取变化像素做眼皮层。播放时眼皮层是本层正上方一层，位置 / 大小 / 动效（除光影）完全一样，按 `LabScene.blinkAlpha` 定时显隐（间隔 3–9 秒随「频率」，闭眼 0.22 秒），本地渲染不再花钱。
- 字段：`StudioLayer.blinkPath`；效果 `StudioEffect.Kind.blink`（检查器只调「频率」）。失败不加效果、不计费并提示。
- 自测：`AIWALLPAPER_STUDIO_RENDER=1 AIWALLPAPER_STUDIO_BLINK=1` 给当前工程第一个拆出层加眨眼再导出视频（注意「当前工程」是最近一次跑的工作室流程）。

### 实验室「最近做的」+ 重新打开工程（2026-11-20）

- 实验室开始页（动起来）多一排「最近做的」：`StudioStore.recent()` 取拆过层、非自测的工作室工程（按 project.json 修改时间），点开 `AppState.openStudio` → `StudioController.open(p)`，四页都还原：乱入红框 + 前后对比（`overlays` / `cleanedPath`）、处理进度全打勾、拆层选区还原成「已拆」候选、「挡在前面的东西」卡片（`occluderNames`）、各层动效与眨眼。
- 从「创作」页进实验室先落开始页（`backToStartPage`，上次的实验室工程留在「继续上次」）。
- 自测产生的工程打 `isTest`，不进「最近做的」。
- 自测：`AIWALLPAPER_STUDIO_SHOWCASE=1` 打开当前工程，真实窗口逐页截图（含实验室开始页），不花钱。

