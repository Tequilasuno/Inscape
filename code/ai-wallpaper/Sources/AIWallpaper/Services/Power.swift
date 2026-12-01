// 电量检测（零权限，IOKit）—— 从 spike 迁移
import Foundation
import IOKit.ps

func systemOnBattery() -> Bool {
    guard let snap = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(snap)?.takeRetainedValue() as? [CFTypeRef]
    else { return false }
    for src in list {
        if let info = IOPSGetPowerSourceDescription(snap, src)?.takeUnretainedValue() as? [String: Any],
           let state = info[kIOPSPowerSourceStateKey] as? String {
            return state == kIOPSBatteryPowerValue
        }
    }
    return false
}

/// 系统「低电量模式」——用户明确示意省电优先，系统级信号 > 应用内偏好
func systemLowPowerMode() -> Bool {
    ProcessInfo.processInfo.isLowPowerModeEnabled
}

// MARK: - 电源策略统一判定（电源策略规格 ①-④，2026-07-10 拍板）
//
// 任务按性质分三类，A/B 类跑之前必须问这里，不各写各的电源判断：
//   A 持续渲染（桌面动效）：独立开关，默认电池暂停
//   B 后台自动批处理（超分/未来 LaMa）：默认等接电，可开关
//   C 用户主动触发（拆层/模板/对话/标注）：永不推迟，不经此判定
// 低电量模式开启时 A、B 无条件暂停，无视应用内开关。

enum PowerPolicy {

    /// A 类：桌面动效当前是否允许播放
    static var allowsSustainedRender: Bool {
        if systemLowPowerMode() { return false }
        if systemOnBattery() && !UserDefaults.standard.bool(forKey: "allowMotionOnBattery") { return false }
        return true
    }

    /// B 类：后台批处理当前是否允许运行
    static var allowsBackgroundBatch: Bool {
        if systemLowPowerMode() { return false }
        if systemOnBattery() && !UserDefaults.standard.bool(forKey: "upscaleOnBattery") { return false }
        return true
    }

    /// B 类被推迟时的状态条文案（状态透明规范：推迟发生时必须可见）
    static func batchDeferredStatus(remaining: Int) -> String {
        systemLowPowerMode()
            ? "⚡ 低电量模式，\(remaining) 张暂停高清化"
            : "⚡ \(remaining) 张待接电后自动高清化"
    }

    /// 菜单栏策略状态行（nil = 无策略生效，不显示）
    static var motionStatusLine: String? {
        if systemLowPowerMode() { return "动效：低电量模式，已暂停" }
        if systemOnBattery() && !UserDefaults.standard.bool(forKey: "allowMotionOnBattery") {
            return "动效：电池已暂停"
        }
        return nil
    }
}
