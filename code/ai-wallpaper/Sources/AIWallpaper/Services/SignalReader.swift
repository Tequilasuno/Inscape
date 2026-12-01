// 实时信号读取（全部零权限）—— 从 spike 迁移
// 本阶段仅用于菜单栏显示当前信号状态，不驱动推荐
import AppKit
import Foundation

struct ContextSignals {
    let hour: Int
    let appearance: Appearance
    let frontmostBundleID: String?
    let onBattery: Bool

    var summary: String {
        "\(hour) 点 · \(appearance == .dark ? "深色模式" : "浅色模式") · \(onBattery ? "电池" : "电源")"
    }
}

enum Appearance: String {
    case light, dark
}

final class SignalReader {
    var onChange: ((String) -> Void)?
    private var timer: Timer?
    private var lastBattery: Bool?
    private var lastHour: Int?

    func current() -> ContextSignals {
        ContextSignals(
            hour: Calendar.current.component(.hour, from: Date()),
            appearance: Self.appearance(),
            frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            onBattery: systemOnBattery()
        )
    }

    func startObserving() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)

        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(appearanceChanged),
            name: NSNotification.Name("AppleInterfaceThemeChangedNotification"), object: nil)

        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.tick()
        }
        lastBattery = systemOnBattery()
        lastHour = Calendar.current.component(.hour, from: Date())
    }

    @objc private func appActivated() {
        // 忽略自己被激活（避免无谓切换）
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            return
        }
        let name = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        onChange?("切换应用→\(name)")
    }

    @objc private func appearanceChanged() {
        onChange?("明暗模式→\(Self.appearance().rawValue)")
    }

    private func tick() {
        let b = systemOnBattery()
        if b != lastBattery { lastBattery = b; onChange?(b ? "切到电池" : "接入电源") }
        let h = Calendar.current.component(.hour, from: Date())
        if h != lastHour { lastHour = h; onChange?("时间→\(h)点") }
    }

    static func appearance() -> Appearance {
        if let s = UserDefaults.standard.string(forKey: "AppleInterfaceStyle"),
           s.lowercased().contains("dark") {
            return .dark
        }
        return .light
    }
}
