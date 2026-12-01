# AI Wallpaper 工程规范

macOS 菜单栏壁纸应用（SwiftPM + SwiftUI + SpriteKit）。运行/结构/调试开关见 README.md。

## 加新功能的规范（按此执行，不例外）

1. **风险分级定路径**：技术上有未知项（新模型/新系统 API/性能未知）→ 先 CLI demo 或 spike 验证，脚本按生产代码标准写、验证完直接转正；已知模式 → 直接进主应用
2. **服务化单一职责**：新能力 = `Services/` 下独立文件（参照 AnnotationService/ChatService/LayerSplitter）；AppState 只做接线与状态发布，View 不装业务逻辑
3. **必须可降级**：外部依赖不可用时有退路——无 API key 回退 mock、单条失败不阻塞批量、下次启动自动重试
4. **用户数据只读**：壁纸库目录只读；一切产物（标注/优化副本/超分图）进 `Application Support/AIWallpaper/` 按稳定 ID 缓存，可整目录删除重建
5. **配置走 defaults**（域 local.aiwallpaper.uishell）：模型名、开关、阈值不硬编码
6. **重负载三闸门**：端上模型推理类任务必须 串行队列 + 低 QoS + 电池供电暂停（复用 Power 信号）
7. **收尾三件套**：swift build 通过 → 真机实测（UI 自动化或 CLI）→ 文档同步（README 功能与坑、项目进度总览、记忆）
8. **UI 走 token**：颜色/圆角一律引 `DS.theme`（明暗双值），禁止写死色值；新组件优先复用 Views/DesignSystem/Components

## 关键约束速查

- 分辨率策略：压缩档 >3840 长边 / 原样档 2560–3840 / 超分档 <2560（依据 2021–2026 MacBook 原生分辨率带 2560–3456 × 视差过扫描 1.12）
- 模型位：标注=qwen3-vl-235b、对话=deepseek-v4-flash、图像生成=seedream-5-0-flash（均走 OpenRouter，key 在 Application Support/AIWallpaper/openrouter.key）；超分=端上模型文件；补底默认端上 pull-push，可选 AI 补底（改图接口，defaults inpaintModel）
- macOS 26 坑清单在 README「调试开关」节
