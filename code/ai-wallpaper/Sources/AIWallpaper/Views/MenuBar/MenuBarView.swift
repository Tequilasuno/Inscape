import SwiftUI

// 菜单栏弹出面板（A7 美术稿）：当前壁纸 + 快捷操作 + 信号状态 + 外观切换
struct MenuBarView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            currentWallpaperSection

            HStack(spacing: 8) {
                Button {
                    appState.shuffleWallpaper()
                } label: {
                    Label("换一张", systemImage: "shuffle").frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle(compact: true))

                Button {
                    appState.isPaused.toggle()
                } label: {
                    Label(appState.isPaused ? "恢复" : "暂停",
                          systemImage: appState.isPaused ? "play.fill" : "pause.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle(compact: true))
            }

            // 信号状态透出：让"情景自适应"可感知（本阶段仅展示）
            Label(appState.signalSummary, systemImage: "antenna.radiowaves.left.and.right")
                .font(.system(size: 10.5))
                .foregroundStyle(DS.theme.textSecondary)

            // 电源策略生效状态（状态透明规范：策略暂停必须可见；signalSummary 变化时随之重算）
            if let policyLine = PowerPolicy.motionStatusLine {
                Label(policyLine, systemImage: "bolt.slash")
                    .font(.system(size: 10.5))
                    .foregroundStyle(DS.theme.textSecondary)
            }

            // 外观：跟随系统（默认）/ 浅色 / 深色
            HStack(spacing: 5) {
                Text("外观")
                    .font(.system(size: 10.5))
                    .foregroundStyle(DS.theme.textSecondary)
                ForEach(AppearanceMode.allCases) { mode in
                    FilterChip(title: mode.displayName, isOn: appState.appearanceMode == mode) {
                        appState.appearanceMode = mode
                    }
                }
            }

            Divider().overlay(DS.theme.borderSubtle)

            Button {
                appState.openMainWindow()
            } label: {
                Label("打开主窗口", systemImage: "macwindow")
                    .foregroundStyle(DS.theme.accentSolid)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button {
                appState.openLab()
            } label: {
                Label("动效实验室", systemImage: "wand.and.stars")
                    .foregroundStyle(DS.theme.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .help("重度用户直达（实验室位于自创建页内）")

            Button {
                NSApp.terminate(nil)
            } label: {
                Label("退出", systemImage: "power")
                    .foregroundStyle(DS.theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 270)
    }

    @ViewBuilder
    private var currentWallpaperSection: some View {
        if let current = appState.currentWallpaper {
            ZStack(alignment: .bottomLeading) {
                WallpaperThumbnail(path: current.imagePath, maxPixel: 480)
                    .aspectRatio(16 / 10, contentMode: .fit)
                Text(current.title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
                    .padding(.top, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.55)],
                                               startPoint: .top, endPoint: .bottom))
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DS.theme.borderSubtle))
        } else {
            HStack {
                Image(systemName: "photo")
                    .foregroundStyle(DS.theme.textSecondary)
                Text("还没有设置壁纸")
                    .font(.system(size: 11))
                    .foregroundStyle(DS.theme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .panelCard(radius: 10)
        }
    }
}
