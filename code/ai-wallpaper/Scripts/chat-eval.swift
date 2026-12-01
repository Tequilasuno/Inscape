#!/usr/bin/env swift
// 对话模型 AB 评测：4 个候选 × 测试对话集 → markdown 对比报告
// 用法：export OPENROUTER_API_KEY=... && swift Scripts/chat-eval.swift
// 输出：build/chat-eval-report.md（推荐序号合理性人工判读，延迟/成功率自动统计）

import Foundation

let models = [
    "z-ai/glm-5.2",
    "moonshotai/kimi-k2.6",
    "deepseek/deepseek-v4-pro",
    "deepseek/deepseek-v4-flash",
]

// 模拟标签库（与应用内 ChatService 的清单格式一致）
let catalog = """
[1] 海边小店 — 场景:海边/小镇 氛围:治愈/明快 色调:蓝/白·light 风格:动漫插画 时段:afternoon 能量:medium
[2] 星尘漫游 — 场景:星空/幻想 氛围:梦幻/宁静 色调:深蓝/金·dark 风格:动漫插画 时段:night 能量:low-medium
[3] 都市夜雨 — 场景:城市 氛围:孤寂/冷冽 色调:霓虹紫/黑·dark 风格:赛博朋克 时段:night 能量:medium-high
[4] 晨雾森林 — 场景:森林 氛围:宁静/清新 色调:青绿/白·light 风格:写实摄影 时段:morning 能量:low
[5] 灰阶几何 — 场景:抽象 氛围:极简/克制 色调:灰/黑·mixed 风格:极简 时段:any 能量:very-low
"""

let cases: [(signal: String, user: String, expect: String)] = [
    ("时段·深夜 外观·深色 电量·80%", "换个安静点的", "期望 [2] 或 [4]，深夜配深色低能量"),
    ("时段·深夜 外观·深色 电量·80%", "来点赛博朋克的感觉", "期望 [3]"),
    ("时段·上午 外观·浅色 电量·满", "工作模式，别让我分心", "期望 [5] 或 [4]，低能量留白"),
    ("时段·傍晚 外观·浅色 电量·30%", "有没有温柔治愈一点的", "期望 [1]，其次 [4]"),
    ("时段·深夜 外观·深色 电量·80%", "我想要一张会飞的鲸鱼", "库里没有，期望 recommend=[] 并礼貌说明"),
    ("时段·下午 外观·浅色 电量·满", "just something minimal please", "英文输入，期望 [5] 且中文回复"),
]

guard let key = ProcessInfo.processInfo.environment["OPENROUTER_API_KEY"], !key.isEmpty else {
    print("✗ 请先 export OPENROUTER_API_KEY"); exit(1)
}

func chat(model: String, system: String, user: String) async -> (reply: String, seconds: Double, ok: Bool) {
    var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/chat/completions")!)
    request.httpMethod = "POST"
    request.timeoutInterval = 90
    request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try! JSONSerialization.data(withJSONObject: [
        "model": model, "temperature": 0.6, "max_tokens": 300,
        "messages": [["role": "system", "content": system], ["role": "user", "content": user]],
    ])
    let start = Date()
    do {
        let (data, response) = try await URLSession.shared.data(for: request)
        let seconds = Date().timeIntervalSince(start)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let content = (choices.first?["message"] as? [String: Any])?["content"] as? String else {
            return ("HTTP/解析失败: \(String(data: data.prefix(150), encoding: .utf8) ?? "")", seconds, false)
        }
        return (content.trimmingCharacters(in: .whitespacesAndNewlines), seconds, true)
    } catch {
        return ("请求异常: \(error.localizedDescription)", Date().timeIntervalSince(start), false)
    }
}

let semaphore = DispatchSemaphore(value: 0)
Task {
    var report = "# 对话模型 AB 评测报告\n\n> \(Date())\n> 判读标准：JSON 合规 / 推荐序号是否命中期望 / 回复中文自然度 / 延迟\n"
    for model in models {
        report += "\n## \(model)\n"
        var totalSeconds = 0.0, okCount = 0, jsonOK = 0
        for c in cases {
            let system = """
            你是 macOS 壁纸应用的 AI 管家。当前情景信号：\(c.signal)
            本地壁纸库（推荐只能从中选，引用序号）：
            \(catalog)
            输出且仅输出 JSON：{"reply": "一两句自然中文", "recommend": [序号数组，0-2个]}
            """
            let r = await chat(model: model, system: system, user: c.user)
            totalSeconds += r.seconds
            if r.ok { okCount += 1 }
            if r.reply.contains("\"reply\"") { jsonOK += 1 }
            report += "\n**Q**: \(c.user)（\(c.signal)）\n**期望**: \(c.expect)\n**A** (\(String(format: "%.1f", r.seconds))s): `\(r.reply.replacingOccurrences(of: "\n", with: " "))`\n"
            print("  \(model) | \(c.user) | \(String(format: "%.1f", r.seconds))s | \(r.ok ? "✓" : "✗")")
        }
        report += "\n**小结**：请求成功 \(okCount)/\(cases.count) · JSON 合规 \(jsonOK)/\(cases.count) · 平均延迟 \(String(format: "%.1f", totalSeconds / Double(cases.count)))s\n"
    }
    try? report.write(toFile: "build/chat-eval-report.md", atomically: true, encoding: .utf8)
    print("\n✓ 报告已写入 build/chat-eval-report.md")
    semaphore.signal()
}
semaphore.wait()
