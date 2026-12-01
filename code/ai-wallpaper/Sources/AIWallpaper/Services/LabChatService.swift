import Foundation

// 实验室对话抽屉（实验室引导流程规格 §8，操作表 / 提示词在 lab-chat-intents.json）
// 两个角色：教练（教用户自己动手：切工具、开始引导任务）+ 遥控（「水再慢一点」→ 操作）
// 模型只能输出操作表里的 op；参数逐个校验，不合法的 op 丢弃，reply 照常显示；解析失败原文当回复、不改工程
// 模型可换：defaults write local.aiwallpaper.uishell labChatModel -string "<模型>"（缺省同 chatModel）

struct LabChatOp: Equatable {
    let name: String
    let args: [String: AnyHashable]
}

enum LabChatService {

    static var model: String {
        UserDefaults.standard.string(forKey: "labChatModel")
            ?? UserDefaults.standard.string(forKey: "chatModel") ?? "deepseek/deepseek-v4-flash"
    }

    /// 自测注入：给定用户这句话，返回模型原文（不调接口）
    static var replyOverride: ((String) async throws -> String)?

    struct Context {
        var projectSummary: String
        var currentStep: String
        var currentGuide: String
        var history: [(role: String, text: String)]     // 最近几轮 user / assistant
    }

    struct Result {
        let ops: [LabChatOp]
        let reply: String
        let dropped: [String]                           // 被丢弃的 op（不在表里或参数不合法），记日志用
    }

    static func reply(to text: String, context: Context, config: LabFlowConfig) async throws -> Result {
        let raw: String
        if let override = replyOverride {
            raw = try await override(text)
        } else {
            var system = config.chatRaw["systemPrompt"] as? String ?? ""
            system = system.replacingOccurrences(of: "{{projectSummary}}", with: context.projectSummary)
                .replacingOccurrences(of: "{{currentStep}}", with: context.currentStep)
                .replacingOccurrences(of: "{{currentGuide}}", with: context.currentGuide)
                .replacingOccurrences(of: "{{opsTable}}", with: opsTable(config))
            var messages: [[String: Any]] = [["role": "system", "content": system]]
            // 示例作为少样本对话（user → assistant JSON）
            for ex in (config.chatRaw["examples"] as? [[String: Any]] ?? []).prefix(7) {
                guard let user = ex["user"] as? String, let out = ex["output"],
                      let data = try? JSONSerialization.data(withJSONObject: out), let json = String(data: data, encoding: .utf8) else { continue }
                messages.append(["role": "user", "content": user])
                messages.append(["role": "assistant", "content": json])
            }
            for m in context.history.suffix(6) { messages.append(["role": m.role, "content": m.text]) }
            messages.append(["role": "user", "content": text])
            raw = try await OpenRouterClient.chat(model: model, messages: messages, temperature: 0.2, maxTokens: 300)
        }
        return parse(raw, config: config)
    }

    /// 操作表（填进提示词）：op 名 + 每个参数的可选值
    static func opsTable(_ config: LabFlowConfig) -> String {
        let ops = config.chatRaw["ops"] as? [String: Any] ?? [:]
        return ops.keys.sorted().map { name -> String in
            let args = ((ops[name] as? [String: Any])?["args"] as? [String: Any]) ?? [:]
            let desc = args.keys.sorted().map { key -> String in
                if let list = args[key] as? [Any] { return "\(key)∈{\(list.map { "\($0)" }.joined(separator: ","))}" }
                return "\(key):\(args[key] ?? "")"
            }.joined(separator: " ")
            return "- \(name) \(desc)"
        }.joined(separator: "\n")
    }

    /// 解析 + 逐项校验（规格 §8：不合法的 op 丢弃，reply 照常显示）
    static func parse(_ raw: String, config: LabFlowConfig) -> Result {
        guard let json = OpenRouterClient.extractJSON(raw),
              let obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else {
            return Result(ops: [], reply: raw.trimmingCharacters(in: .whitespacesAndNewlines), dropped: [])
        }
        let reply = (obj["reply"] as? String) ?? ""
        let schema = config.chatRaw["ops"] as? [String: Any] ?? [:]
        var ops: [LabChatOp] = [], dropped: [String] = []
        for item in obj["ops"] as? [[String: Any]] ?? [] {
            guard let name = item["op"] as? String, let def = schema[name] as? [String: Any] else {
                dropped.append("\(item["op"] ?? "?")：不在操作表里"); continue
            }
            let argDefs = def["args"] as? [String: Any] ?? [:]
            var args: [String: AnyHashable] = [:]
            var ok = true
            for (key, allowed) in argDefs {
                let value = item[key]
                if let list = allowed as? [Any] {
                    if let v = value as? String, list.contains(where: { ($0 as? String) == v }) { args[key] = v }
                    else if let v = value as? NSNumber, !(value is String), list.contains(where: { ($0 as? NSNumber)?.intValue == v.intValue }) { args[key] = v.intValue }
                    else { ok = false }
                } else if (allowed as? String) == "bool" {
                    if let v = value as? Bool { args[key] = v } else { ok = false }
                }
            }
            if ok { ops.append(LabChatOp(name: name, args: args)) } else { dropped.append("\(name)：参数不合法 \(item)") }
        }
        return Result(ops: ops, reply: reply, dropped: dropped)
    }
}
