import Foundation

struct ChatMessage: Identifiable {
    let id: UUID
    let role: Role                 // .user / .assistant
    let content: String
    var wallpapers: [Wallpaper]?   // 推荐结果（assistant 消息可附带）
    let timestamp: Date

    enum Role { case user, assistant }

    init(id: UUID = UUID(),
         role: Role,
         content: String,
         wallpapers: [Wallpaper]? = nil,
         timestamp: Date = Date()) {
        self.id = id
        self.role = role
        self.content = content
        self.wallpapers = wallpapers
        self.timestamp = timestamp
    }
}
