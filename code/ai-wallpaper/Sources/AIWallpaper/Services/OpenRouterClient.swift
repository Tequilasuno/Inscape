import Foundation
import AppKit

// OpenRouter 统一客户端：标注（视觉）与对话共用。
// key 读取顺序：环境变量 OPENROUTER_API_KEY → ~/Library/Application Support/AIWallpaper/openrouter.key → defaults openRouterKey
// 注意：GUI 应用（open 启动）拿不到 shell export 的环境变量，桌面场景以 key 文件 / defaults 为准。
enum OpenRouterClient {

    static var apiKey: String? {
        if let env = ProcessInfo.processInfo.environment["OPENROUTER_API_KEY"], !env.isEmpty { return env }
        let keyFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIWallpaper/openrouter.key")
        if let key = try? String(contentsOf: keyFile, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty { return key }
        if let stored = UserDefaults.standard.string(forKey: "openRouterKey"), !stored.isEmpty { return stored }
        return nil
    }

    static var isConfigured: Bool { apiKey != nil }

    enum ClientError: LocalizedError {
        case noKey, badResponse(String), emptyContent
        var errorDescription: String? {
            switch self {
            case .noKey: return "未配置 OpenRouter key（见 README「AI 接入」）"
            case .badResponse(let detail): return "OpenRouter 请求失败：\(detail)"
            case .emptyContent: return "模型返回为空"
            }
        }
    }

    /// 通用 chat completions。messages 为 OpenAI 格式（支持 image_url 多模态块），返回首条回复文本。
    static func chat(model: String, messages: [[String: Any]],
                     temperature: Double = 0.4, maxTokens: Int = 1500) async throws -> String {
        guard let key = apiKey else { throw ClientError.noKey }
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model,
            "messages": messages,
            "temperature": temperature,
            "max_tokens": maxTokens,
            // bad case #10（2026-07-10）：OpenRouter 把 deepseek-v4-flash 静默升级成
            // reasoning 版（-20260423），思考段吃光 max_tokens 后 content 为空。
            // 统一显式关闭 reasoning（非 reasoning 模型会忽略此参数）
            "reasoning": ["enabled": false],
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let body = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw ClientError.badResponse("HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1) \(body)")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String, !content.isEmpty else {
            throw ClientError.emptyContent
        }
        return content
    }

    /// 从模型回复中抽取 JSON（容忍 ```json 围栏与前后闲话）
    static func extractJSON(_ text: String) -> Data? {
        var s = text
        if let fenced = s.range(of: "```json"), let end = s.range(of: "```", range: fenced.upperBound..<s.endIndex) {
            s = String(s[fenced.upperBound..<end.lowerBound])
        } else if let start = s.firstIndex(of: "{"), let close = s.lastIndex(of: "}") {
            s = String(s[start...close])
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8)
    }

    /// 图片降采样为 base64 JPEG data URL（送模型标注用，控制 token 成本）
    static func imageDataURL(path: String, maxSide: CGFloat = 768, quality: Double = 0.72) -> String? {
        guard let image = NSImage(contentsOfFile: path), image.size.width > 0 else { return nil }
        let scale = min(maxSide / image.size.width, maxSide / image.size.height, 1)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let scaled = NSImage(size: size)
        scaled.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: size))
        scaled.unlockFocus()
        guard let tiff = scaled.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: quality]) else { return nil }
        return "data:image/jpeg;base64," + jpeg.base64EncodedString()
    }
}
