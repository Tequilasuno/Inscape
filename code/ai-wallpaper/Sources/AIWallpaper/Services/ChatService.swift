import Foundation

// 对话推荐（RAG v1）：情景信号 + 全量标签库进上下文（库小阶段免 embedding），
// 模型输出 {reply, recommend:[序号]}，序号映射回壁纸。
// 模型可换：defaults write local.aiwallpaper.uishell chatModel -string "deepseek/deepseek-v4-pro"
// AB 终选（2026-07-07，报告 build/chat-eval-report.md）：deepseek-v4-flash 6/6 全对、延迟最低、最便宜；
// glm-5.2/kimi-k2.6 为 reasoning 模型，OR 下 content 走 reasoning 字段需特殊处理（接入摩擦），且延迟 2 倍
enum ChatService {

    static var model: String {
        UserDefaults.standard.string(forKey: "chatModel") ?? "deepseek/deepseek-v4-flash"
    }

    struct Reply {
        let text: String
        let wallpapers: [Wallpaper]
    }

    static func reply(to userText: String, signals: String,
                      history: [ChatMessage], library: [Wallpaper]) async throws -> Reply {
        // 壁纸清单：序号 + 标题 + 标签摘要（未标注的也列出，靠标题兜底）
        let catalog = library.enumerated().map { index, w in
            "[\(index + 1)] \(w.title) — 场景:\(w.metadata.scene.joined(separator: "/")) 氛围:\(w.metadata.mood.joined(separator: "/")) 色调:\(w.metadata.color.dominant.joined(separator: "/"))·\(w.metadata.color.brightness) 风格:\(w.metadata.theme.joined(separator: "/")) 时段:\(w.metadata.temporal.timeOfDay) 能量:\(w.metadata.energy.rawValue)\(w.isFavorite ? " ♥已收藏" : "")"
        }.joined(separator: "\n")

        let system = """
        你是 macOS 壁纸应用的 AI 管家，帮"不想折腾"的用户挑到合适的桌面壁纸。
        当前情景信号：\(signals)
        本地壁纸库（推荐只能从中选，引用序号）：
        \(catalog)

        输出且仅输出 JSON：{"reply": "一两句自然的中文回复，像朋友聊天，可提及情景；序号只放 recommend，reply 里不要出现[数字]、序号或文件名，可以用壁纸的画面内容描述它", "recommend": [序号数组，0-2个，按匹配度排序]}
        没有合适的就 recommend 给 []，reply 里说明并建议用户换个说法。
        """

        var messages: [[String: Any]] = [["role": "system", "content": system]]
        for msg in history.suffix(6) {
            messages.append(["role": msg.role == .user ? "user" : "assistant", "content": msg.content])
        }
        messages.append(["role": "user", "content": userText])

        let raw = try await OpenRouterClient.chat(model: model, messages: messages,
                                                  temperature: 0.6, maxTokens: 400)
        guard let json = OpenRouterClient.extractJSON(raw),
              let parsed = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let text = parsed["reply"] as? String else {
            // 模型没按 JSON 输出：原文当回复，不带推荐
            return Reply(text: raw.trimmingCharacters(in: .whitespacesAndNewlines), wallpapers: [])
        }
        let indices = (parsed["recommend"] as? [Int]) ?? []
        let picks = indices.compactMap { index -> Wallpaper? in
            let i = index - 1
            return library.indices.contains(i) ? library[i] : nil
        }
        return Reply(text: text, wallpapers: Array(picks.prefix(2)))
    }
}
