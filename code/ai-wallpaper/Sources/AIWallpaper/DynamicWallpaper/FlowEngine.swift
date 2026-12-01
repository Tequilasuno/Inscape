import Foundation

// 引导流程引擎（规格 §7.3–§7.4）：可见步骤、前后跳转、失效重算。纯逻辑，不持有状态（状态在 LabProject.flow）。

enum FlowEngine {

    /// 当前版本已实现的步骤；未实现的步骤即使条件满足也不显示
    static let implementedSteps: Set<String> = ["source", "framing", "analyze", "layers", "regions", "feel", "atmosphere", "person", "depth", "finish"]

    static func visibleSteps(_ ctx: FlowContext) -> [FlowStep] {
        let skipByDomain = Set(ctx.config.presets.domains[ctx.analysis?.domain ?? ""]?.skipSteps ?? [])
        return ctx.config.flow.steps
            .sorted { $0.order < $1.order }
            .filter { step in
                implementedSteps.contains(step.id)
                    && !skipByDomain.contains(step.id)
                    && (step.requires ?? []).allSatisfy { FlowPredicates.evaluate($0, ctx) }
                    && !(step.skipIf ?? []).contains { FlowPredicates.evaluate($0, ctx) }
            }
    }

    static func step(_ id: String, _ ctx: FlowContext) -> FlowStep? {
        ctx.config.flow.steps.first { $0.id == id }
    }

    static func next(after id: String, _ ctx: FlowContext) -> FlowStep? {
        let all = ctx.config.flow.steps.sorted { $0.order < $1.order }
        let order = all.first { $0.id == id }?.order ?? -1
        return visibleSteps(ctx).first { $0.order > order }
    }

    static func previous(before id: String, _ ctx: FlowContext) -> FlowStep? {
        let all = ctx.config.flow.steps.sorted { $0.order < $1.order }
        let order = all.first { $0.id == id }?.order ?? Int.max
        return visibleSteps(ctx).last { $0.order < order && $0.kind != "system" }
    }

    /// 当前步骤若已不可见，落到下一个可见步骤
    static func normalized(_ id: String, _ ctx: FlowContext) -> String {
        let visible = visibleSteps(ctx)
        if visible.contains(where: { $0.id == id }) { return id }
        return next(after: id, ctx)?.id ?? visible.last?.id ?? "finish"
    }

    /// 用户改了某步后，处理它 invalidates 列表里的步骤（规格 §7.4）
    /// - Returns: 因不再合法而被清掉的用户答案所在步骤（卡片顶部要提示「前面改了，这一步重新帮你选了」）
    static func invalidate(after stepID: String, flow: inout FlowState, ctx: FlowContext,
                           stillValid: (String, StepAnswer) -> Bool) -> [String] {
        guard let step = step(stepID, ctx) else { return [] }
        var reset: [String] = []
        for target in step.invalidates ?? [] {
            let keys = flow.answers.keys.filter { $0 == target || $0.hasPrefix(target + ".") }
            for key in keys {
                guard let answer = flow.answers[key] else { continue }
                if answer.source == .ai {
                    flow.answers[key] = nil
                } else if !stillValid(key, answer) {
                    flow.answers[key] = nil
                    reset.append(target)
                }
            }
        }
        return reset
    }
}
