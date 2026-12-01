import SwiftUI

// 常驻底部的对话输入条：胶囊面板 + 渐变发送钮（A5 美术稿）
struct ChatInputBar: View {
    @EnvironmentObject private var appState: AppState
    @State private var text = ""
    @FocusState private var isFocused: Bool

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 13))
                .foregroundStyle(DS.theme.accentSolid)

            TextField("描述你想要的壁纸风格…", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($isFocused)
                .onSubmit(send)

            Button(action: send) {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(isEmpty ? AnyShapeStyle(DS.theme.textSecondary.opacity(0.4))
                                        : AnyShapeStyle(DS.theme.accentGradient),
                                in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(isEmpty)
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        .background(DS.theme.bgPanel, in: Capsule())
        .overlay(Capsule().strokeBorder(isFocused ? DS.theme.borderActive : DS.theme.borderSubtle))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        // 不设不透明底：窗口级光场/氛围背景透上来
        .onTapGesture {
            isFocused = true
            appState.isChatExpanded = true
        }
        .onChange(of: isFocused) {
            if isFocused { appState.isChatExpanded = true }
        }
    }

    private func send() {
        let content = text
        text = ""
        appState.sendChatMessage(content)
    }
}
