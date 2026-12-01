# MVP 信号映射设计（信号 → 期望标签）

> 把"运行时信号 + 用户 vibe"翻译成"此刻想要的标签值"，再交给 `RuleRecommender` 去匹配资产。
> 这是连接「标签体系」与「推荐」的那根线。配套：`MVP-标签体系设计.md`。
> 制定日期：2026-06-23

---

## 1. 骨架原则：每个维度只有一个"主人"（零冲突）

| 类别 | 维度 | 主人（来源） | 含义 |
|------|------|------------|------|
| **口味维度** | `mood` `palette` `scene` | **用户 vibe（D4）** | 用户选什么就是什么，情景不抢 |
| **情景维度** | `brightness` `timeFit` `appearance` `motion` `busyness` | **运行时信号（D3）** | 跟环境走，vibe 不干涉 |

> 好处：无需复杂加权混合；口味稳定、环境自适应，符合直觉，MVP 极简。
> （唯一例外：`brightness` 由"时段+明暗模式"两个情景信号共同决定，见 §4。）

---

## 2. 时段分桶（时间 → `timeFit` + 影响 `brightness`/`motion`）

| 桶 | 本地时间 | `timeFit` | 影响 |
|----|---------|-----------|------|
| 晨 morning | 05:00–10:00 | morning | brightness 偏 light |
| 日间 day | 10:00–17:00 | day | brightness 偏 light |
| 黄昏 evening | 17:00–20:00 | evening | brightness 偏 medium |
| 夜 night | 20:00–05:00 | night | brightness 偏 dark；motion 偏 subtle（夜里别太跳） |

> 阈值是**默认值，数据驱动可调**（见 §8）。跨夜区间 20:00–次日05:00 视为同一"夜"桶。

---

## 3. 系统明暗模式（→ `appearance` + 影响 `brightness`）

| 系统模式 | `appearance` | brightness 倾向 |
|---------|-------------|----------------|
| 浅色 Light | lightMode | light / medium |
| 深色 Dark | darkMode | dark / medium |

---

## 4. brightness 合成规则（两个情景信号汇合处）

`brightness` 同时受"时段"和"明暗模式"影响，按下表取期望集合（匹配命中其一即可）：

| 条件 | 期望 brightness |
|------|----------------|
| 深色模式 **或** 夜间 | { dark, medium } |
| 浅色模式 **且** 白天/晨 | { light, medium } |
| 其他（黄昏等过渡） | { medium } |

> 原则：**只要任一信号指向"暗"，就偏暗**——护眼优先，避免深夜刺眼。

---

## 5. 前台应用类别（→ `busyness` + 不抢注意力）

`bundleID` → 类别，再 → 期望标签。映射是一张**可扩展的数据表**，前缀匹配 + 默认兜底。

| 类别 | 示例 bundleID（前缀/精确） | 期望标签 |
|------|--------------------------|---------|
| 工作 work | `com.apple.dt.Xcode`、`com.microsoft.VSCode`、`com.apple.Terminal`、`com.microsoft.Office*`、`com.apple.iWork.*` | `busyness:clean`（不抢图标/不分心） |
| 休闲 leisure | `com.valvesoftware.steam`、`com.apple.TV`、`com.spotify.client`、`com.netflix.*`、游戏/视频/音乐 | 允许 `busyness:rich`、`balanced` |
| 浏览/通讯/未知 | Safari/Chrome、IM、未匹配项 | `busyness:balanced`（中性，不强推） |

> 读前台应用用 `NSWorkspace.frontmostApplication`，**零权限**（非屏幕录制）。仅取 bundleID 做分类，不读内容。

---

## 6. 电量状态（→ `motion`）

| 电源 | 期望 `motion` |
|------|--------------|
| 电池 | { static, subtle } —— 选省电壁纸；**叠加**渲染层的自动暂停（spike 已验证） |
| 接电 | 不限制（允许 moderate） |

---

## 7. 用户 vibe（4 选 1 → 口味维度基线）

引导页的 4 张图，各自映射到 `mood`/`palette`/`scene`：

| Vibe（引导选项） | `mood` | `palette` | `scene` |
|-----------------|--------|-----------|---------|
| 清新自然 | calm | cool / neutral | nature |
| 暗黑极简 | minimal / focus | mono / cool | geometric / gradient |
| 梦幻柔彩 | dreamy / cozy | pastel / warm | abstract / gradient |
| 活力霓虹 | energetic / dramatic | vibrant | cityscape / abstract |

> 口味维度是**多值期望**（命中其一即可），稳定贯穿全程，情景信号不改它。

---

## 8. 数据驱动接口（与标签体系一致的可扩展性）

映射阈值/类别表都做成**配置**，不写死：

```swift
struct SignalConfig: Codable {            // 内置 json，可远程下发
    let timeBuckets: [TimeBucket]         // 时段阈值
    let appCategories: [AppCategoryRule]  // bundleID 前缀 → 类别
    let vibeMap: [String: VibeMapping]    // vibe → 口味标签
    let brightnessRules: [BrightnessRule]
}

protocol ContextResolver {
    // 输出：每个维度的期望标签集合，喂给 RuleRecommender
    func desiredTags(signals: ContextSignals, vibe: String) -> [String: Set<String>]
}

struct RuleContextResolver: ContextResolver {
    let config: SignalConfig
    // 口味维度取 vibeMap；情景维度按时段/模式/类别/电量算；brightness 走合成规则
}
```

> 加新信号/调阈值/换 vibe → 改 `SignalConfig` 数据，不动核心代码。新维度若无映射 → 该维度不进期望集，安全跳过。

---

## 9. 完整示例（端到端走一遍）

**场景**：晚上 21:30，系统深色模式，前台是 VSCode，正在用电池，用户引导时选了"暗黑极简"。

**解析出的期望标签**：

| 维度 | 来源 | 期望值 |
|------|------|--------|
| `mood` | vibe(暗黑极简) | { minimal, focus } |
| `palette` | vibe | { mono, cool } |
| `scene` | vibe | { geometric, gradient } |
| `timeFit` | 时段=夜 | { night } |
| `brightness` | 深色+夜 → 合成 | { dark, medium } |
| `appearance` | 深色模式 | { darkMode } |
| `busyness` | VSCode=工作 | { clean } |
| `motion` | 电池 | { static, subtle } |

→ `RuleRecommender` 拿这套期望，对种子库每张壁纸按 §标签体系第6节的打分公式排序，选最高分那张铺上，并按 `timeFit` 配好后续切换规则。**整条推荐逻辑闭环。**

---

## 下一步

- [ ] 落代码：`SignalConfig` json + `RuleContextResolver` + 接上 `RuleRecommender`
- [ ] 凑首批种子资产并打标，跑通这个端到端示例
