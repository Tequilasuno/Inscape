import AppKit
import Foundation

// 第 4 模型槽：图像生成（规格 docs/工作流规格/第4模型槽-图像生成选型AB规格.md）
// 2026-10-10 定型 seedream-5-0-flash：$0.018/张、~11s、原生 2560×1440 → 落原样档，免端上超分。
// 模型可换：defaults write local.aiwallpaper.uishell imageModel -string "bytedance-seed/seedream-5-0-pro"
// 比例可换：defaults write local.aiwallpaper.uishell imageAspectRatio -string "16:9"（勿设 16:10，见下）
// 注意：Seedream/Gemini 系走 chat/completions + modalities；Qwen-Image 系须走 /api/v1/images（本服务未适配）
enum ImageGenService {

    static var model: String {
        UserDefaults.standard.string(forKey: "imageModel") ?? "bytedance-seed/seedream-5-0-flash"
    }

    static var aspectRatio: String {
        UserDefaults.standard.string(forKey: "imageAspectRatio") ?? "16:9"   // Seedream 不支持 16:10（静默退回 2048² 方图，2026-10-10 实测）；16:9=2560×1440，铺 16:10 屏仅左右微裁
    }

    /// 生成图落盘目录（产物进 Application Support，可整目录删除；保存时再导入托管库）
    static var dir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AIWallpaper/Generated")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    struct Result {
        let path: String
        let cost: Double?      // OpenRouter usage.cost（美元），用于成本观测
    }

    /// 生成一张图并落盘，返回文件路径
    static func generate(prompt: String) async throws -> Result {
        guard let key = OpenRouterClient.apiKey else { throw OpenRouterClient.ClientError.noKey }
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model,
            "modalities": ["image"],
            "messages": [["role": "user", "content": prompt]],
            "image_config": ["aspect_ratio": aspectRatio],
            "usage": ["include": true],
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let body = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw OpenRouterClient.ClientError.badResponse("HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1) \(body)")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let images = message["images"] as? [[String: Any]],
              let imageURL = (images.first?["image_url"] as? [String: Any])?["url"] as? String,
              let comma = imageURL.firstIndex(of: ","),
              let imageData = Data(base64Encoded: String(imageURL[imageURL.index(after: comma)...])) else {
            throw OpenRouterClient.ClientError.emptyContent
        }
        let ext = imageURL.hasPrefix("data:image/jpeg") ? "jpg" : "png"
        let url = dir.appendingPathComponent("\(UUID().uuidString).\(ext)")
        try imageData.write(to: url)
        let cost = (json["usage"] as? [String: Any])?["cost"] as? Double
        return Result(path: url.path, cost: cost)
    }

    /// 改图：输入一张图 + 指令，输出改后的图（眨眼闭眼帧用，实验室 M2）。
    /// 图按长边 2048 上传；16:9 图带 aspect_ratio，其他比例不带（让模型沿用输入比例）
    static func edit(imagePath: String, prompt: String, aspectRatio: String? = nil, model overrideModel: String? = nil) async throws -> Result {
        let model = overrideModel ?? Self.model
        guard let key = OpenRouterClient.apiKey else { throw OpenRouterClient.ClientError.noKey }
        guard let dataURL = OpenRouterClient.imageDataURL(path: imagePath, maxSide: 2048, quality: 0.9) else {
            throw OpenRouterClient.ClientError.badResponse("图片读取失败")
        }
        var body: [String: Any] = [
            "model": model,
            // Gemini 系（Nano Banana）出图要同时声明 image + text；Seedream 只要 image
            "modalities": model.hasPrefix("google/") ? ["image", "text"] : ["image"],
            "messages": [["role": "user", "content": [
                ["type": "image_url", "image_url": ["url": dataURL]],
                ["type": "text", "text": prompt],
            ]]],
            "usage": ["include": true],
        ]
        if let aspectRatio {
            body["image_config"] = ["aspect_ratio": aspectRatio]       // 扩图：必须指定，否则模型会出方图
        } else if let size = NSImage(contentsOfFile: imagePath)?.size, size.height > 0,
           abs(size.width / size.height / (16.0 / 9) - 1) < 0.05 {
            body["image_config"] = ["aspect_ratio": "16:9"]
        }
        var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let text = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw OpenRouterClient.ClientError.badResponse("HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1) \(text)")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let images = message["images"] as? [[String: Any]],
              let imageURL = (images.first?["image_url"] as? [String: Any])?["url"] as? String,
              let comma = imageURL.firstIndex(of: ","),
              let imageData = Data(base64Encoded: String(imageURL[imageURL.index(after: comma)...])) else {
            throw OpenRouterClient.ClientError.emptyContent
        }
        let ext = imageURL.hasPrefix("data:image/jpeg") ? "jpg" : "png"
        let url = dir.appendingPathComponent("edit-\(UUID().uuidString).\(ext)")
        try imageData.write(to: url)
        return Result(path: url.path, cost: (json["usage"] as? [String: Any])?["cost"] as? Double)
    }

    // MARK: - 存档索引（Generated/saved.json）
    // 托管库 scan 只看文件，来源信息会丢 → 记录"哪些内容 ID 是生成图"及其描述，重启后来源仍显示「自创建」

    struct SavedRecord: Codable {
        let prompt: String
        let description: String
        let model: String
        let savedAt: Date
    }

    private static var indexURL: URL { dir.appendingPathComponent("saved.json") }

    static func savedRecords() -> [UUID: SavedRecord] {
        guard let data = try? Data(contentsOf: indexURL),
              let records = try? JSONDecoder().decode([UUID: SavedRecord].self, from: data) else { return [:] }
        return records
    }

    static func recordSaved(id: UUID, prompt: String, description: String) {
        var records = savedRecords()
        records[id] = SavedRecord(prompt: prompt, description: description, model: model, savedAt: Date())
        if let data = try? JSONEncoder().encode(records) { try? data.write(to: indexURL) }
    }

    /// 清理未保存的候选图（启动时调用；保存过的已复制进托管库，候选原件可删）
    static func purgeCandidates() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for url in files where ["jpg", "jpeg", "png", "webp"].contains(url.pathExtension.lowercased()) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
