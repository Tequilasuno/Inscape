# Inscape · AI 情景壁纸

一款 macOS 菜单栏壁纸应用。核心是「动效壁纸工作室」：用户随手给一张图（分辨率低、比例不对、带水印都行），AI 把它变成一张直接铺满 Mac 屏幕、分好层、会动的高质量动态壁纸。用户只做判断和确认，不需要懂图层、蒙版和着色器。

## 流程

1. **画面准备**：自动诊断清晰度、画面干净度、屏幕比例 → 去掉截图带进来的文字和界面 → 本机超分 → AI 补全两侧 → 合成到屏幕原生分辨率
2. **拆分图层**：说一句「女孩、她的头发」→ AI 认出图层，用户确认或微调 → 挡在前面的东西单独成层 → AI 补背景
3. **动效与图层**：每层加呼吸、微风摆动、飘动、漂浮、旋转、光影、眨眼；加花瓣、竹叶等飘落特效；调上下顺序和景深
4. **应用**：设为桌面，实时渲染，重启自动恢复

完整产品文档：[docs/PRD-动效壁纸工作室.md](docs/PRD-动效壁纸工作室.md)

## 目录

| 路径 | 内容 |
|---|---|
| `code/ai-wallpaper/` | App 源码（SwiftPM + SwiftUI + SpriteKit，macOS 14+），超分模型，自测脚本；详见其中的 README |
| `docs/` | 产品文档、工作流规格、进度总览、模型选型记录 |
| `knowledge/` | 开发过程中沉淀的方法论卡片 |
| `AI-CONTEXT.md` | 项目上下文速览 |

## 构建

```bash
cd code/ai-wallpaper
bash Scripts/make-app.sh release
```

AI 功能走 OpenRouter，key 放在 `~/Library/Application Support/AIWallpaper/openrouter.key`；没有 key 时只用本机能力（超分、裁切、系统分割、本机补底）。

## 关于这个公开版本

- `Sources/AIWallpaper/DynamicWallpaper/WEDerived/` 下的 3 个文件（`WEEffectStack.swift`、`MaterialShadersM5.swift`、`PersonPartsShader.swift`）参考了 Wallpaper Engine 着色器的写法，法律状态待定，**公开版没有包含**。因此工作室的动效渲染部分无法直接编译，计划净室重写后补回。
- 研究素材（第三方壁纸、演示用图片和视频）和构建产物没有上传。
