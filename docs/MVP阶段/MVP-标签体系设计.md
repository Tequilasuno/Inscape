# MVP 标签体系设计（推荐引擎的大脑）

> 对应决策 D5（先定标签体系，再定库规模）。标签 schema = 推荐引擎的发动机。
> 核心要求：**MVP 少而精 + 底层数据驱动可扩展**（加标签只改数据、不动代码）。
> 制定日期：2026-06-23

---

## 1. 设计原则

1. **每个维度必须能对接"信号"或"偏好"**——否则是死重，删。
2. **数据驱动，不写死**：标签 schema 是一份带版本的 JSON，运行时加载；新增取值/维度 = 改 JSON + 给资产打标，**零代码改动**。
3. **来源走接口**：`TagSchemaSource` 协议。现在=内置 JSON；日后可换远程下发、甚至合并多来源（UGC/ML），主体不动。
4. **ID 只增不改**：标签 ID 用命名空间字符串（`mood.calm`），永不复用/重命名；淘汰用 `deprecated` 标记。
5. **向前兼容**：老客户端遇到不认识的新维度/新信号绑定 → **安全忽略，绝不崩溃**。

---

## 2. 标签的两侧

```
[运行时信号 D3] ──┐
                 ├─→ 期望标签值 ──匹配──→ [资产标签] ──打分排序──→ 推荐
[用户 vibe D4] ──┘
```

- **资产标签**：描述每张壁纸（情绪/色系/明度/题材…）。
- **信号绑定**：把运行时信号 + 用户偏好，映射成"此刻想要的标签值"。

---

## 3. MVP 标签维度（少而精，8 个）

| 维度 ID | 含义 | 取值 | 选择 | 绑定信号/偏好 |
|---------|------|------|------|--------------|
| `mood` | 情绪氛围 | 宁静 calm / 专注 focus / 温馨 cozy / 活力 energetic / 梦幻 dreamy / 极简 minimal / 张力 dramatic | 单选(主) | 用户 vibe + 前台应用 |
| `palette` | 色系 | 暖 warm / 冷 cool / 中性 neutral / 鲜艳 vibrant / 柔和 pastel / 单色 mono | 单选 | 用户 vibe |
| `brightness` | 明度 | 明亮 light / 适中 medium / 暗 dark | 单选 | 时段 + 明暗模式 |
| `timeFit` | 适配时段 | 晨 morning / 日间 day / 黄昏 evening / 夜 night | 多选 | 时段信号 |
| `scene` | 题材场景 | 自然 nature / 抽象 abstract / 几何 geometric / 太空 space / 城市 cityscape / 二次元 anime / 纹理 texture / 渐变 gradient | 单选 | 用户 vibe |
| `motion` | 动效强度 | 静态 static / 轻微 subtle / 中等 moderate | 单选 | 电量信号 |
| `busyness` | 视觉繁简 | 简净 clean / 适中 balanced / 丰富 rich | 单选 | 前台应用(工作→clean) |
| `appearance` | 明暗模式适配 | 浅色 lightMode / 深色 darkMode | 多选 | 系统明暗模式 |

> **为何是这 8 个**：每一个都连着一个零权限信号(D3)或用户 vibe(D4)。没有"天气""节日""季节"——它们要么需权限、要么 MVP 无信号可对接，**留作日后用扩展接口加**（这正是接口存在的意义）。

---

## 4. 信号 → 期望标签 的映射（推荐逻辑核心）

| 运行时信号(零权限) | 影响维度 | 规则示例 |
|-------------------|---------|---------|
| 时段(本地时间分桶) | `timeFit` `brightness` | 夜间→`timeFit:night` + 偏好 `brightness:dark` |
| 系统明暗模式 | `appearance` `brightness` | 深色模式→`appearance:darkMode` + 偏 `dark/medium` |
| 前台应用类别 | `busyness` `mood` | 工作类→`busyness:clean` + `mood:focus/calm`(不抢注意力) |
| 电量状态 | `motion` | 电池→偏好 `motion:static/subtle`(也叠加渲染层自动暂停) |
| 用户 vibe(引导选的那张) | `mood` `palette` `scene` | 作为**基线偏好权重**，贯穿全程 |

> 前台应用→类别 的映射本身也是一张可扩展表（bundleID 前缀 → work/leisure/creative），同样数据驱动。

---

## 5. 数据结构（内置 schema.json 示例）

```json
{
  "version": 1,
  "dimensions": [
    {
      "id": "mood",
      "displayName": "情绪",
      "selection": "single",
      "weight": 1.0,
      "signalBinding": "userVibe",
      "values": [
        { "id": "mood.calm", "displayName": "宁静" },
        { "id": "mood.focus", "displayName": "专注" },
        { "id": "mood.cozy", "displayName": "温馨" }
      ]
    },
    {
      "id": "timeFit",
      "displayName": "适配时段",
      "selection": "multi",
      "weight": 0.8,
      "signalBinding": "timeOfDay",
      "values": [
        { "id": "timeFit.morning", "displayName": "晨" },
        { "id": "timeFit.night", "displayName": "夜" }
      ]
    }
  ]
}
```

资产打标（每张壁纸）：

```json
{
  "assetId": "wp_00123",
  "tags": {
    "mood": ["mood.calm"],
    "palette": ["palette.cool"],
    "brightness": ["brightness.dark"],
    "timeFit": ["timeFit.evening", "timeFit.night"],
    "scene": ["scene.nature"],
    "motion": ["motion.subtle"],
    "busyness": ["busyness.clean"],
    "appearance": ["appearance.darkMode"]
  }
}
```

---

## 6. Swift 接口（你要的"可扩展接口"）

```swift
// ---- Schema 模型：数据驱动，运行时加载 ----
struct TagSchema: Codable {
    let version: Int
    let dimensions: [TagDimension]
}

struct TagDimension: Codable, Identifiable {
    let id: String                  // 稳定命名空间 ID，如 "mood"
    let displayName: String
    let selection: Selection        // .single / .multi
    let weight: Double              // 该维度在匹配打分中的权重
    let signalBinding: String?      // 绑定的信号名；未知值→安全忽略
    let values: [TagValue]
    enum Selection: String, Codable { case single, multi }
}

struct TagValue: Codable, Identifiable {
    let id: String                  // "mood.calm"
    let displayName: String
    var deprecated: Bool = false    // 淘汰不删，保持 ID 稳定
    var synonyms: [String] = []     // 便于日后合并/迁移
}

// 资产标签：字符串 ID 引用；未知维度安全忽略（向前兼容）
struct WallpaperTags: Codable {
    var values: [String: [String]] = [:]   // dimensionId -> [valueId]
}

// ---- 来源接口：今天内置，日后远程/合并，不动主体 ----
protocol TagSchemaSource {
    func loadSchema() throws -> TagSchema
}

struct BundledTagSchemaSource: TagSchemaSource {        // 读 App 内置 schema.json
    func loadSchema() throws -> TagSchema { /* decode bundled json */ }
}
// 日后可加：RemoteTagSchemaSource（远程下发）、MergedTagSchemaSource（多来源合并）

// ---- 打分：通用、schema 驱动；新增维度自动参与，无需改此处 ----
protocol Recommender {
    func score(asset: WallpaperTags,
               desired: [String: Set<String>],   // 由信号+偏好算出的期望标签
               schema: TagSchema) -> Double
}

struct RuleRecommender: Recommender {              // MVP：规则/标签打分，不上 ML
    func score(asset: WallpaperTags,
               desired: [String: Set<String>],
               schema: TagSchema) -> Double {
        var total = 0.0
        for dim in schema.dimensions {             // ← 遍历 schema，新维度自动纳入
            guard let want = desired[dim.id], !want.isEmpty else { continue }
            let have = Set(asset.values[dim.id] ?? [])
            let overlap = Double(want.intersection(have).count)
            if overlap > 0 { total += dim.weight * overlap / Double(want.count) }
        }
        return total
    }
}
// 日后换 ML：新建 MLRecommender 实现同协议，主流程不动。
```

---

## 7. 扩展规则（加标签时照此办，永不破坏）

1. **加取值**：往对应维度 `values` 追加一项（新 ID），给资产补标。完事。
2. **加维度**：schema 加一个 `TagDimension`（如 `season`/`festival`）。通用打分自动纳入；若绑定新信号，再加信号→维度的映射数据。
3. **淘汰**：把 `deprecated` 设 true，**别删 ID、别改 ID**。
4. **升版本**：`version +1`。老客户端遇未知维度/未知 `signalBinding` → 安全忽略，不崩。
5. **命名**：一律 `dimension.value` 命名空间小写英文 ID；显示名归 `displayName`，可随时改不影响逻辑。

---

## 下一步

- [ ] 用①离线生成首批种子资产，按本 schema 打标（覆盖 8 维度的核心组合）
- [ ] 在代码里落 `schema.json` + 上述接口
- [ ] 实现"信号 → 期望标签"映射 + `RuleRecommender`
