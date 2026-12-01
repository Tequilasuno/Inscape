# 元数据 Schema 设计

> 关联文档：`PRD-完整产品愿景.md` §4、`AI对话窗口-功能拆解.md` §3
> 版本：v1.0 | 创建日期：2026-07-03
> 状态：维度框架已确认，枚举值待细化

---

## 1. 设计原则

### 1.1 核心架构：LLM 转写 + 双端对齐

用户的自然语言**不直接**与壁纸元数据做 embedding 匹配。中间有一层 **LLM 转写**：

```
用户："来张震撼的太空场景"
         ↓
   LLM 转写（结构化维度扩展）
         ↓
   10 维结构化描述（与壁纸侧格式一致）
         ↓
   Embedding 向量化
         ↓
   与壁纸元数据向量做相似度匹配
         ↓
   返回 Top 1-2 壁纸
```

**关键设计决策**：
- 壁纸侧和查询侧使用**同一套 10 维结构**描述
- LLM 负责将用户随意的一句话**展开为完整的 10 维描述**（补全用户没说但暗含的维度）
- 两端格式对齐 → embedding 匹配精度最高
- 因此 schema 的每个维度都有价值，即使用户永远不会直接说出某些维度（如光影、构图）

### 1.2 其他原则

- **标准化词汇**：每个维度使用统一的枚举值/描述词，LLM 转写时向同一套词汇靠拢
- **生成溯源**：AI 生成的壁纸记录 prompt、模型、参数等
- **可扩展**：schema 支持新增字段而不破坏已有数据

---

## 2. 10 维度体系

### 概览

| # | 维度 | 英文 key | 参与 embedding | 用途 |
|---|------|----------|---------------|------|
| 1 | 图中元素 | elements | ✓ | 具体物体/主体识别 |
| 2 | 情绪氛围 | mood | ✓ | 情感体验匹配 |
| 3 | 色调 | color | ✓ | 冷暖/明暗匹配 + 情景自适应 |
| 4 | 场景类型 | scene | ✓ | 粗粒度分类 |
| 5 | 主题风格 | theme | ✓ | 艺术/题材风格 |
| 6 | 光影 | lighting | ✓ | 视觉冲击力 + 图标可读性 |
| 7 | 空间感 | depth | ✓ | 开阔/沉浸匹配 |
| 8 | 构图 | composition | ✓ | 焦点位置 + 桌面图标区域 |
| 9 | 时间感 | temporal | ✓ | 情景自适应匹配 |
| 10 | 能量级别 | energy | ✓ | 情景自适应（工作/娱乐） |

### 2.1 图中元素 elements

图片中可识别的具体物体/主体。用户搜索 "有山有星球" 时直接命中。

**类型**：字符串数组（自由词汇，不限枚举）

**示例**：`["环形行星", "雪山", "荒野平原", "星空", "光环", "尘雾"]`

### 2.2 情绪氛围 mood

图片传达的情感体验。

**类型**：字符串数组（从标准词汇表中选取，可多选）

**标准词汇表**（待细化）：
`宏伟 | 孤寂 | 敬畏 | 神秘 | 史诗 | 宁静 | 温馨 | 治愈 | 浪漫 | 活力 | 压迫 | 紧张 | 梦幻 | 怀旧 | 极简 | 忧郁 | 欢快 | 庄严 | ...`

**示例**：`["宏伟", "孤寂", "敬畏", "神秘"]`

### 2.3 色调 color

画面的色彩特征。同时服务于 embedding 匹配和情景自适应（深色模式→暗色壁纸）。

```json
{
  "dominant": ["深蓝", "暖金", "冷灰"],
  "brightness": "dark",
  "warmth": "mixed",
  "contrast": "high"
}
```

**brightness 枚举**：`light | dark | mixed`
**warmth 枚举**：`warm | cool | mixed`
**contrast 枚举**：`high | medium | low`

### 2.4 场景类型 scene

粗粒度场景分类。

**类型**：字符串数组

**标准词汇表**（待细化）：
`太空 | 山脉 | 海洋 | 森林 | 沙漠 | 城市 | 室内 | 田野 | 湖泊 | 冰川 | 外星 | 天空 | 水下 | 废墟 | ...`

**示例**：`["太空", "山脉", "外星", "荒野"]`

### 2.5 主题风格 theme

艺术/题材风格，与场景正交。

**类型**：字符串数组

**标准词汇表**（待细化）：
`科幻 | 奇幻 | 写实 | 水墨 | 极简 | 赛博朋克 | 蒸汽朋克 | 像素 | 扁平 | 油画 | 动漫 | 摄影 | CG渲染 | 电影感 | 复古 | 暗黑 | 清新 | ...`

**示例**：`["科幻", "CG渲染", "电影感"]`

### 2.6 光影 lighting

光源方向、类型、强度。影响视觉冲击力和桌面图标可读性。

**类型**：字符串数组 + 结构化字段

```json
{
  "sources": ["行星背光", "环光照射"],
  "direction": "backlit",
  "intensity": "high"
}
```

**direction 枚举**：`frontlit | backlit | sidelit | toplit | ambient | mixed`
**intensity 枚举**：`high | medium | low | dramatic`

### 2.7 空间感 depth

画面的空间纵深和开阔程度。

```json
{
  "openness": "vast",
  "layers": 3,
  "description": "前景荒野→中景雪山→远景行星，三层强纵深"
}
```

**openness 枚举**：`vast | open | medium | enclosed | intimate`

### 2.8 构图 composition

画面布局方式，影响桌面图标摆放区域。

```json
{
  "focal_point": "upper-right",
  "weight": "top-heavy",
  "clear_zones": ["lower-left"],
  "horizon": "lower-third"
}
```

**focal_point 枚举**：`center | upper-left | upper-right | lower-left | lower-right | distributed`
**weight 枚举**：`top-heavy | bottom-heavy | left-heavy | right-heavy | balanced | centered`
**clear_zones**：标注适合放桌面图标的区域

### 2.9 时间感 temporal

画面暗示的时间/季节。情景自适应推荐的关键匹配维度。

```json
{
  "time_of_day": "night",
  "season": "any",
  "note": "非地球时间体系"
}
```

**time_of_day 枚举**：`dawn | morning | afternoon | golden-hour | evening | night | any`
**season 枚举**：`spring | summer | autumn | winter | any`

### 2.10 能量级别 energy

画面传达的动/静能量。用于情景自适应（工作类应用→低能量/静谧壁纸）。

```json
{
  "level": "low-medium",
  "note": "光环有动感但整体宁静"
}
```

**level 枚举**：`very-low | low | low-medium | medium | medium-high | high | very-high`

---

## 3. Embedding 拼接策略

壁纸侧和查询侧使用相同的拼接规则生成 embedding 输入文本：

```
[elements] 环形行星 雪山 荒野平原 星空 光环 尘雾
[mood] 宏伟 孤寂 敬畏 神秘 史诗
[color] 深蓝 暖金 冷灰 暗色系 冷暖混合 高对比
[scene] 太空 山脉 外星 荒野
[theme] 科幻 CG渲染 电影感
[lighting] 行星背光 环光照射 强光源 逆光
[depth] 极度开阔 三层强纵深
[composition] 上重下轻 焦点右上 左下留白
[temporal] 夜晚
[energy] 中等偏静
```

LLM 转写用户输入时也输出相同格式，确保两端向量空间对齐。

---

## 4. 系统/溯源字段（不参与 embedding）

```json
{
  "id": "uuid",
  "source": "seed | community | generated",
  "title": "可选的用户自定义标题",
  "resolution": "3840x2160",
  "format": "png | jpg | webp",
  "file_size_bytes": 4096000,
  "created_at": "ISO 8601",
  "updated_at": "ISO 8601",

  "generation": {
    "prompt": "原始用户 prompt",
    "model": "seedream-v3",
    "model_version": "版本号",
    "seed": 12345,
    "parameters": {},
    "generated_at": "ISO 8601"
  }
}
```

---

## 5. 示例：完整元数据（本文所用参考图）

```json
{
  "id": "550e8400-e29b-41d4-a716-446655440000",
  "source": "seed",
  "title": "环形行星与荒野雪山",

  "elements": ["环形行星", "雪山", "荒野平原", "星空", "光环", "尘雾"],
  "mood": ["宏伟", "孤寂", "敬畏", "神秘", "史诗"],
  "color": {
    "dominant": ["深蓝", "暖金", "冷灰"],
    "brightness": "dark",
    "warmth": "mixed",
    "contrast": "high"
  },
  "scene": ["太空", "山脉", "外星", "荒野"],
  "theme": ["科幻", "CG渲染", "电影感"],
  "lighting": {
    "sources": ["行星背光", "环光照射"],
    "direction": "backlit",
    "intensity": "high"
  },
  "depth": {
    "openness": "vast",
    "layers": 3,
    "description": "前景荒野→中景雪山→远景行星"
  },
  "composition": {
    "focal_point": "upper-right",
    "weight": "top-heavy",
    "clear_zones": ["lower-left"],
    "horizon": "lower-third"
  },
  "temporal": {
    "time_of_day": "night",
    "season": "any"
  },
  "energy": {
    "level": "low-medium"
  },

  "resolution": "3840x2160",
  "format": "jpg",
  "file_size_bytes": 4096000,
  "created_at": "2026-07-03T10:00:00Z",
  "updated_at": "2026-07-03T10:00:00Z"
}
```

---

## 6. LLM 转写 Prompt 模板（草案）

```
你是一个壁纸搜索助手。用户会用自然语言描述他们想要的壁纸。
你需要将用户的描述展开为以下 10 个维度的结构化描述，即使用户没有明确提到某些维度，也要根据上下文合理推断补全。

输出格式：
[elements] 关键词1 关键词2 ...
[mood] 关键词1 关键词2 ...
[color] 色彩描述 明暗 冷暖 对比度
[scene] 场景1 场景2 ...
[theme] 风格1 风格2 ...
[lighting] 光源描述 方向 强度
[depth] 开阔程度 纵深描述
[composition] 构图描述
[temporal] 时间 季节
[energy] 能量级别

注意：
- 使用标准化词汇（见词汇表）
- 用户没提到的维度，根据已知信息合理推断，不确定的标注"any"
- 保持简洁，每个维度 1-5 个关键词
```

---

## 7. 开放问题

- [ ] 各维度标准词汇表的完整定义
- [ ] Embedding 拼接时是否需要维度权重（如 mood 权重高于 composition）
- [ ] 种子库壁纸的元数据由谁标注（人工 / LLM 自动 / 混合）
- [ ] 社区上传壁纸的元数据如何生成（强制用户填写 / 自动识别）
- [ ] 多语言支持：元数据词汇是中文/英文/双语？
