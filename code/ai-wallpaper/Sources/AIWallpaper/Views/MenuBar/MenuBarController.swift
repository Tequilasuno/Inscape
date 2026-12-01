import AppKit
import SwiftUI

// 菜单栏常驻图标 + 弹出面板。
// 说明：SwiftUI MenuBarExtra 在 macOS 26 上状态项无法上屏（窗口始终 offscreen），
// 故沿用 spike 验证过的 NSStatusItem + NSPopover 方案，面板内容仍为 SwiftUI (MenuBarView)。
@MainActor
final class MenuBarController: NSObject {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()

    init(appState: AppState) {
        super.init()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "AI 壁纸")
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)

        popover.behavior = .transient
        popover.contentViewController = NSHostingController(
            rootView: MenuBarView().environmentObject(appState))

        // 调试：debugOpenMenuBarPanel=1 时启动后自动弹出面板（自动化验收用，正常使用不触发）
        if UserDefaults.standard.bool(forKey: "debugOpenMenuBarPanel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                self?.togglePopover()
            }
        }
    }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
        } else if let button = statusItem.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func closePopover() {
        popover.performClose(nil)
    }
}
