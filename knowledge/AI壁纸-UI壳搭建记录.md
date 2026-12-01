# AI 壁纸 — UI 壳搭建记录

> 日期：2026-07-03
> 依据：`~/claude/AI情景壁纸/docs/工程PRD-UI壳搭建.md`
> 代码：`~/claude/AI情景壁纸/code/ai-wallpaper`（SwiftPM + SwiftUI）

## 完成情况

UI 壳按 PRD 全量落地并逐条通过验收（自动化 UI 点击验证）：

- 菜单栏应用（无 Dock 图标）：✨ 图标 + 弹出面板（当前壁纸缩略图、换一张、暂停/恢复、信号状态、打开主窗口、退出）
- 首启引导页：看图选 vibe 4 选 1（宁静自然/星夜宇宙/梦幻插画/极简抽象），存 UserDefaults，再次启动直进主窗口
- 主窗口三 tab：本地库（网格+来源/收藏筛选+右键操作）、社区库（24 张 mock+下载到本地+场景/主题筛选）、自创建（描述→mock 生成 2 候选→选中保存）
- AI 对话：底部常驻输入框，抽屉式面板展开，mock 回复+随机推荐 1-2 张，推荐卡可直接设为壁纸
- 壁纸详情：大图 + 10 维元数据标签分组展示
- 设为壁纸：桌面层窗口渲染真实图片（1.2s 淡入、遮挡/电池自动暂停），App 退出恢复系统壁纸——用户拍板接受（对标 Wallpaper Engine，常驻 App 不需要退出保留）

Mock 数据：13 张种子图全部手写 10 维标注；社区库复用种子图换标题；AI 回复 5 条模板随机。

## 与 PRD 的偏差

| 偏差 | 原因 |
|------|------|
| 菜单栏用 NSStatusItem+NSPopover 而非 MenuBarExtra | MenuBarExtra 在 macOS 26 上状态项无法上屏（见下） |
| 引导页 vibe 名称改为按实际种子图风格命名 | PRD 的"城市夜景"无对应素材（PRD 原文即"如："示例） |
| 新增 `Scripts/make-app.sh` 打包脚本 | 验收标准要求"双击 App 启动"，裸 SwiftPM 二进制满足不了；LSUIElement 需要 Info.plist |

## macOS 26 (Tahoe) 工程坑（可复用经验）

1. **SwiftUI MenuBarExtra 失效**：状态项窗口永远 offscreen（1470×33 @ 0,0）。换 NSStatusItem + NSPopover（内容仍可 NSHostingController 装 SwiftUI）。且 **accessory (LSUIElement) 应用必须在 `applicationDidFinishLaunching` 时机创建状态项**——推迟到 SwiftUI onAppear 创建的状态项拿不到菜单栏排位。
2. **CALayer speed=0 冻结一切动画**：省电暂停机制把 layer.speed 设 0 后，后续 CATransition 切图动画停在第 0 帧（表现为黑屏/旧图）。暂停态下要用 `CATransaction.setDisableActions(true)` 直接设 contents，跳过过渡。
3. **NSView layer-hosting 顺序**：必须先 `view.layer = customLayer` 再 `wantsLayer = true`；反了之后 root layer 能渲染但 **sublayer 不渲染**。内容尽量放 root layer 本身。

另：菜单栏管理工具（iBar/Ice 类）会把新状态项默认收进隐藏区，测试时以为图标没创建，实际是被藏了——用 `statusItem.button?.window?.frame` 判断是否真的上屏。

## 后续

按 PRD §8 顺序替换 mock：真实元数据标注 → Embedding+向量索引 → LLM 转写 → RAG 检索 → 情景信号驱动 → Seedream 生成 → 后端社区库 → 持久化。

## 进展更新（2026-07-07）

UI 壳之后项目已大幅推进：动效引擎（WE P0 复刻 + 底层加固）、AI 拆层 + inpainting（差异化叙事落地）、本地库实时目录读取、鼠标视差等全部完成实测。**完整进度总览统一维护在**：`~/claude/AI情景壁纸/docs/项目说明与进度总览.md`（AI 速读：`~/claude/AI情景壁纸/AI-CONTEXT.md`）（唯一进度入口，本笔记只保留 UI 壳阶段记录与 macOS 26 工程坑）。

## 2026-10-10 · 文生图第 4 模型槽接入
- 选型：OR 按 `output_modalities=image` 重查推翻"Seedream 不在 OR"；AB 暂缓，Arena + 实测成本定 **seedream-5-0-flash**（$0.018/张、11s、原生 2560×1440 免超分）
- 扩写架构：片段库检索（规则，平铺不分类）+ deepseek 融合 + A字面/B联想双变体（歧义交给用户挑图消解）；实测「日本女性」A=现代都市 / B=和服庭院
- 坑：Seedream 不支持 16:10，静默退回 2048² 方图 → 默认 16:9
- 待办：片段库提示词收集（用户侧）、风格卡、生成同款、复检提示
