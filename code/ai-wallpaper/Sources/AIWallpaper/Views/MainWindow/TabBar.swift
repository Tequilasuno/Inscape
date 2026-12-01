import ServiceManagement
import SwiftUI

// 顶部导航：居中胶囊分段栏（A5 美术稿）+ 右侧设置齿轮（收拢外观/电池/超分开关）
struct TabBar: View {
    @EnvironmentObject private var appState: AppState
    @State private var showSettings = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(MainTab.allCases) { tab in
                tabPill(tab)
            }
        }
        .padding(3)
        .background(DS.theme.bgPanel, in: Capsule())
        .overlay(Capsule().strokeBorder(DS.theme.borderSubtle))
        .frame(maxWidth: .infinity)
        .overlay(alignment: .trailing) { settingsButton.padding(.trailing, 14) }
        .padding(.vertical, 10)
        // 不设不透明底：让窗口级光场/氛围背景透上来（全页面统一背景）
    }

    private var settingsButton: some View {
        Button {
            showSettings.toggle()
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 13))
                .foregroundStyle(DS.theme.textSecondary)
        }
        .buttonStyle(.plain)
        .help("设置")
        .popover(isPresented: $showSettings, arrowEdge: .bottom) {
            SettingsPanel().environmentObject(appState)
        }
    }

    private func tabPill(_ tab: MainTab) -> some View {
        let isOn = appState.selectedTab == tab
        return Button {
            appState.selectedTab = tab
        } label: {
            Text(tab.rawValue)
                .font(.system(size: 12.5, weight: isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? .white : DS.theme.textSecondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(isOn ? AnyShapeStyle(DS.theme.accentGradient) : AnyShapeStyle(.clear), in: Capsule())
        }
        .buttonStyle(.plain)
    }

}

// 设置面板：外观 / 电源分组 / 自动高清化（结束 defaults 散落状态）
struct SettingsPanel: View {
    @EnvironmentObject private var appState: AppState
    @State private var allowMotionOnBattery = UserDefaults.standard.bool(forKey: "allowMotionOnBattery")
    @State private var upscaleOnBattery = UserDefaults.standard.bool(forKey: "upscaleOnBattery")
    @State private var autoUpscale = UpscaleService.isEnabled
    @State private var autoAnnotate = AppState.autoAnnotateEnabled
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("设置").font(.system(size: 12, weight: .semibold))

            HStack(spacing: 5) {
                Text("外观").font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary)
                ForEach(AppearanceMode.allCases) { mode in
                    FilterChip(title: mode.displayName, isOn: appState.appearanceMode == mode) {
                        appState.appearanceMode = mode
                    }
                }
            }

            // 电源分组（电源策略规格④）：出厂默认省电优先，两开关默认关
            VStack(alignment: .leading, spacing: 8) {
                Text("电源").font(.system(size: 11)).foregroundStyle(DS.theme.textSecondary)

                Toggle("电池供电时保持动效播放", isOn: $allowMotionOnBattery)
                    .font(.system(size: 11.5))
                    .onChange(of: allowMotionOnBattery) {
                        UserDefaults.standard.set(allowMotionOnBattery, forKey: "allowMotionOnBattery")
                        appState.manager.setAllowOnBattery(allowMotionOnBattery)
                    }

                Toggle("电池供电时允许后台高清化", isOn: $upscaleOnBattery)
                    .font(.system(size: 11.5))
                    .onChange(of: upscaleOnBattery) {
                        UserDefaults.standard.set(upscaleOnBattery, forKey: "upscaleOnBattery")
                        if upscaleOnBattery { appState.optimizeLibraryIfNeeded() }   // 待接电的续跑
                    }

                Label("低电量模式下将自动暂停以上全部", systemImage: "info.circle")
                    .font(.system(size: 10.5))
                    .foregroundStyle(DS.theme.textSecondary)
            }

            Divider().overlay(DS.theme.borderSubtle)

            Toggle("低清壁纸自动高清化（端上模型，接电时进行）", isOn: $autoUpscale)
                .font(.system(size: 11.5))
                .onChange(of: autoUpscale) {
                    UserDefaults.standard.set(autoUpscale, forKey: "autoUpscale")
                    if autoUpscale { appState.optimizeLibraryIfNeeded() }
                }

            Toggle("自动为新图生成 AI 标签（云端模型，供智能推荐）", isOn: $autoAnnotate)
                .font(.system(size: 11.5))
                .onChange(of: autoAnnotate) {
                    UserDefaults.standard.set(autoAnnotate, forKey: "autoAnnotate")
                    if autoAnnotate { appState.annotateMissingIfPossible() }
                }

            Button {
                appState.reannotateOutdated()
            } label: {
                Label("重标旧版词表的标注", systemImage: "arrow.triangle.2.circlepath")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.plain)
            .foregroundStyle(DS.theme.accentSolid)
            .help("词表升级后（Vocabulary.json version+1），把旧版本词表标注的图批量重标（¥0.004/张）")

            Toggle("开机自启动", isOn: $launchAtLogin)
                .font(.system(size: 11.5))
                .onChange(of: launchAtLogin) {
                    do {
                        if launchAtLogin {
                            try SMAppService.mainApp.register()
                        } else {
                            try SMAppService.mainApp.unregister()
                        }
                    } catch {
                        // 注册失败（如系统设置被管控）时回读真实状态
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
        }
        .padding(16)
        .frame(width: 300)
    }
}
