import SwiftUI

// AI 对话面板：从主窗口底部展开的抽屉
struct ChatPanelView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(DS.theme.borderSubtle)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        if appState.chatMessages.isEmpty {
                            emptyHint
                        }
                        ForEach(appState.chatMessages) { message in
                            ChatBubble(message: message)
                                .id(message.id)
                        }
                        if appState.isAwaitingReply {
                            typingIndicator
                        }
                    }
                    .padding(16)
                }
                .onChange(of: appState.chatMessages.count) {
                    if let last = appState.chatMessages.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(DS.theme.accentGradient, in: Circle())
            Text("AI 推荐")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.theme.textPrimary)
            Spacer()
            Button {
                appState.isChatExpanded = false
            } label: {
                Image(systemName: "chevron.down")
                    .foregroundStyle(DS.theme.textSecondary)
            }
            .buttonStyle(.plain)
            .help("收起（Esc）")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var emptyHint: some View {
        Text("描述你想要的壁纸风格，AI 会为你推荐")
            .font(.callout)
            .foregroundStyle(.tertiary)
            .padding(.top, 24)
    }

    private var typingIndicator: some View {
        HStack {
            HStack(spacing: 4) {
                ProgressView().controlSize(.small)
                Text("思考中…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
            Spacer()
        }
    }
}
