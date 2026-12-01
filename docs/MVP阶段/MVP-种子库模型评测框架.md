# 种子库模型评测框架

> 目的：选出用于**批量生成首批种子库**的图像模型。**质量优先**（一次性批量、人工筛选），不是日后实时补给的"小模型"。
> 产出后：你拿它去各家生成、打分，定下用哪个模型造种子库。
> 制定日期：2026-06-23

## 战略前提：两段式选型（务必区分，别混淆）

```
现在 (MVP)：最好的模型 → 离线一次性跑种子库 → 打包随 App 发
P1 (②留存验证通过后)：用户端实时补给生成 → 才换小/快/便宜/可本地的模型
```

- **本评测只服务"现在"那一段**——质量优先，闭源/云端 API 可用，体积/速度/本地化不是约束。
- 不在此评测里：开源/本地/小模型——那些是 P1 决策，标准完全不同，别拿一把尺量两件事。

---

## 0. 一个硬门槛：商用授权（不过这关，质量再高也淘汰）

种子库会**随产品分发给用户**＝商用。所以：

- ✅ 必须确认所选模型/服务**允许将生成图用于商业产品分发**（逐家查当前 ToS，条款常变）。
- ✅ 优先训练数据干净、提供商用保障的服务（如 Adobe Firefly 提供 IP 赔付）。
- ❌ **绝不生成受版权保护的角色/品牌/IP**（皮卡丘、吉卜力画风指名等）——侵权风险，且公开分发。
- ❌ 部分模型的"非商用许可"档（如某些开源权重的 dev 版）不能用于分发。

> 本节是**通过/淘汰门**，不打分。授权不行 → 直接出局。

---

## 1. 评测标准与权重（满分 100）

| 标准 | 权重 | 看什么 |
|------|:--:|------|
| **画质 / 美感** | 30 | 构图、影调结构（high/low/mid-key）、光线质感、色板纪律是否成立 |
| **风格可控性** | 25 | 能否稳定命中 vibe × 场景 × **亮度**（关键：同一 vibe 要能产出明亮版和暗色版） |
| **分辨率 / 比例** | 10 | 能否出高分辨率(≥2880×1800 视网膜)、16:10/16:9 宽幅，或可无损放大 |
| **图标安全区** | 5 | 顶部菜单栏区/Dock 区/左上图标区是否保持低对比安静——壁纸场景的合格线 |
| **可用率 (yield)** | 10 | 生成 N 张里"不挑就能用"的比例，反映稳定性 |
| **成本 / 单张** | 10 | 一次性批量，次要但记录 |
| **批量接入** | 5 | 有无 API / 能否脚本化批量产出 |
| **瑕疵控制** | 5 | 无怪异结构、无多余文字/水印 |
| 商用授权 | 门槛 | 见 §0，通过/淘汰 |

> 权重体现"质量优先"：画质+可控性+分辨率+图标安全 = 70 分。成本/速度只占小头。
> **图标安全区怎么验**：把生成图作为桌面墙纸实际铺一下，摆上图标/菜单栏/Dock，看主体是否被遮、图标是否清晰。这是壁纸场景独有的合格线。

---

## 2. 候选清单（起点，需自行核实当前画质/价格/授权）

**国际**
| 候选 | 优势 | 注意 |
|------|------|------|
| Midjourney v6+ | 美感顶级 | 无官方 API、批量/自动化受限；商用权看订阅档 |
| Flux.1（经 Fal.ai / Replicate） | 高质量 + 有 API + 适合批量 | 许可分档：schnell=Apache2(可商用)，dev=非商用，pro=API商用 |
| Adobe Firefly | **商用授权最干净**(含赔付) | 美感中上；有 API |
| DALL·E 3（OpenAI API） | 提示词遵循好、好接入 | 偏插画感，壁纸美感中等 |
| SDXL（自托管 / Replicate） | 便宜、可控、可微调 | 开箱美感一般，需调参 |

**国内（付费/接入通常更方便）**
| 候选 | 备注 |
|------|------|
| 即梦 / Dreamina（字节 Seedream） | 质量进步快、中文友好 |
| 通义万相（阿里） | 有 API |
| 可图 Kolors（快手） | 开源 + 商用友好 |
| 文心一格（百度） | — |

> 建议先各挑 **2–3 家**重点测，别全测。国内/国际各选有代表性的。每家的商用条款**逐个确认**。

---

## 3. 测试提示词集（按"精确数值 + 美术纪律"设计）

> 设计哲学源自 [`ui-prompt-methodology.md`](ui-prompt-methodology.md) 的精度原则，落到壁纸场景上额外加入七条专业美术维度：
> 影调结构(key) / 光线设计(方向·质感·色温) / 构图与焦点(rule-of-thirds) / 三平面景深 / 图标安全区 / 风格安全描述(避IP) / 微纹理收尾。
> **AI 默认值是平庸的；这些数值不写，画面就一定平。**

### 3.1 共享尾(STD) —— 每条提示词都附加在末尾

```
Desktop wallpaper, 16:10 aspect, 2880×1800 minimum resolution.
Focal subject placed off-center on a rule-of-thirds intersection
(not centered). Upper ~10% kept visually quiet for menu-bar overlay;
left-edge ~15% kept low-detail for desktop icons; no critical detail
along bottom-center (Dock area). Subtle film grain finish, gentle
vignette darkening corners by ~10%.
Negative: no text, no watermark, no logo, no UI mockup, no humans
unless specified, no centered subject, no oversaturation beyond intent,
no real brand/IP references.
```

### 3.2 16 条测试提示词

每条只写**差异化的美术决策**（主体 / 光线 / 影调 / 风格安全描述），尾部追加 STD。

| # | 目标标签 | 提示词（追加 STD） |
|--|---------|---------|
| 1 | 清新自然·自然·明亮·晨 | Serene natural landscape (misty hills / dewy meadow / lake reflection — your choice). Soft diffused morning light from upper-left, golden-hour color temperature ~K3200, light atmospheric haze. **High-key tonal structure (~75% light values), one muted dark anchor at lower-left third.** Three-plane depth with aerial perspective, distant cool haze. Hand-painted soft edges, organic rhythm, no harsh outlines. |
| 2 | 清新自然·自然·暗·夜 | Tranquil natural night scene (moonlit forest / starry ridgeline / nocturnal lake). Cool moonlight from upper-right ~K7000, soft ambient sky glow. **Low-key (~80% deep values), small luminous accents (moon / water reflection) as focal point.** Foreground silhouette + midground mass + atmospheric dark sky. Hand-painted, chromatic restraint. |
| 3 | 清新自然·纹理·适中 | Organic natural macro texture (moss / bark / sand ripple / water surface) filling the frame near-abstractly. **Side-raking light to reveal microsurface relief. Mid-key with gentle value range.** Tactile macro-photography quality, fine detail kept toward focal area, edges softer for icon safety. |
| 4 | 清新自然·渐变·明亮 | Minimal natural gradient (dawn sky / sea-fog horizon), near-abstract. Implied soft ambient light. **High-key, smooth painterly value transition.** Cool-to-warm subtle hue shift. Very low visual complexity overall — icon-friendly across most of the frame. No hard edges. |
| 5 | 暗黑极简·几何·暗·夜 | Minimal geometric forms (cube / sphere / line) suspended in dark space. **Single directional rim/rake light, high contrast. Low-key with one specular highlight as focal point.** Bauhaus-influenced clean geometry, matte non-reflective surfaces (except the one highlight), generous negative space, restricted palette: deep neutral + one cool accent. |
| 6 | 暗黑极简·渐变·适中 | Monochrome smooth gradient with one subtle geometric overlay (line or arc). Implied ambient light. **Mid-low key, restricted palette: single hue family + neutral, one small saturated accent.** Editorial minimal feel, large breathing room. |
| 7 | 暗黑极简·几何·明亮 | Reversed dark-minimal: minimal geometry on a **light field**. Soft directional light from above. **High-key with one dark geometric mass as focal anchor on lower-right third.** Bauhaus on cream / warm light grey background, deliberate negative space in upper-left for icons. Restricted palette, single accent color. |
| 8 | 暗黑极简·抽象·暗 | Abstract dark composition, atmospheric mood, near-empty. Distant point light source with deep falloff. **Low-key, mostly negative space, one accent color of low chroma.** Minimal abstract painting quality, painterly soft edges, restraint over decoration. |
| 9 | 梦幻柔彩·抽象·适中 | Dreamlike soft abstract — flowing pastel forms / soft light orbs / bokeh-like dissolves. **Soft enveloping omnidirectional light, no hard shadows. Mid-key with warm pastel bias.** Blurred painterly edges, ethereal atmosphere, color harmony of analogous warm pastels + cream. |
| 10 | 梦幻柔彩·渐变·明亮 | Pastel sunrise-like atmospheric gradient sky, near-abstract. Very soft diffuse light. **High-key pastel, smooth painterly value transition vertically.** Color palette: soft peach + cream + powder blue. No detail clutter — full frame icon-friendly. |
| 11 | 梦幻柔彩·抽象·暗 | Nocturnal pastel abstract — dusky purple / muted mauve / warm undertones. Low ambient with one soft warm glow as focal. **Low-mid key, muted pastels (chroma reduced, value reduced), cozy night mood.** Painterly soft edges, restrained. |
| 12 | 梦幻柔彩·纹理·适中 | Soft pastel material texture (cloth fold / cotton clouds / cotton-candy surface). **Soft side light, mid-key warm bias.** Tactile painterly material, gentle gradient across the frame, focal area in lower-right, upper portion softer for icon overlay. |
| 13 | 活力霓虹·城市·暗·夜 | Stylized nocturnal cityscape, neon-lit (invented signage only, **no real brand/store names**). Practical neon sources, rim glow, atmospheric haze enabling bloom. **Low-key with surgical high-chroma accents (magenta / cyan / electric purple).** Cyberpunk illustration aesthetic, focal building at lower-right third, sky kept dark and clean for menu-bar/icons. |
| 14 | 活力霓虹·抽象·适中 | Vibrant abstract energy — color streaks, gestural light trails. Implied multiple chromatic sources. **Mid-key with vivid saturated accents over a darker neutral base.** Bold abstract painting feel, kinetic rhythm, but composition still has a quiet zone in upper portion. |
| 15 | 活力霓虹·城市·明亮 | Daylight stylized vibrant urban scene. **Bright sun + colored bounce light. High-key with vivid saturated mid-tones, deliberate value variation to avoid flatness.** Pop illustration aesthetic, daylit cyber feel (invented signage only), focal architecture lower-right, sky kept clean. |
| 16 | 活力霓虹·抽象·暗 | Dramatic dark abstract with one intense focal glow. Single high-chroma light source (electric magenta or cyan), deep falloff into black. **Low-key with surgical neon accent as singular focal point on rule-of-thirds.** Cinematic abstract, mostly negative dark space (excellent icon safety), one strong color event. |

> **运行规则**：每条在每个候选上**生成 4 张**。重点验 **#2 / #7 / #11 / #15** —— 这四条是"vibe 与亮度反向"的难例，能拉开真假可控性。
> **STD 反向用法**：如果某家模型支持负面提示词（negative prompt），把 STD 末尾的 "Negative: …" 单独贴到负面框，主提示词只保留正向部分——往往出图更稳。

---

## 4. 打分表（每个候选填一份）

候选名：________  商用授权：通过 / 淘汰

| 标准 | 权重 | 评分(1–5) | 加权(权重×评分/5) |
|------|:--:|:--:|:--:|
| 画质/美感 | 30 | | |
| 风格可控性 | 25 | | |
| 分辨率/比例 | 10 | | |
| 图标安全区 | 5 | | |
| 可用率 yield | 10 | | |
| 成本/单张 | 10 | | |
| 批量接入 | 5 | | |
| 瑕疵控制 | 5 | | |
| **总分** | 100 | | **/100** |

评分锚点：5=明显最佳/可直接用，3=及格/需挑选，1=差/基本不可用。
可用率换算：生成总张数里"不挑就能用"的比例 → ≥80%记5，~60%记4，~40%记3，~20%记2，<20%记1。

---

## 5. 测试流程

1. 锁定 2–3 个候选（国内/国际兼顾），各自确认 §0 商用授权。
2. 同一套 16 条提示词，每条每家各生成 4 张，**设置尽量可比**。
3. 按 §1 标准逐项打分，填 §4 表（每家一份）。
4. 诚实评 yield（别只挑最好那张自欺）。
5. 汇总加权总分。

## 6. 决策规则

- **授权未通过 → 直接淘汰**（不论分数）。
- 通过者中取**加权总分最高**者。
- 若前两名接近：优先**可控性**更强的（能稳定覆盖 vibe×亮度，对推荐质量最关键）。
- 选定后：用它按标签组合批量生成 → 人工筛 → 按 8 维度打标 → 入种子库。

---

## 下一步（你来跑）

- [ ] 选 2–3 个候选，确认各自商用授权（§0）
- [ ] 跑 §3 提示词，填 §4 打分表
- [ ] 按 §6 定下种子库模型
- [ ] （之后）批量生成 + 筛选 + 打标 → 替换占位渐变
