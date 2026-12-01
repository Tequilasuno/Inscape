import Foundation

// 具名条件（lab-flow.json predicates 里的每个名字在这里实现，规格 §7.3）

struct FlowContext {
    let project: LabProject
    let analysis: LabAnalysis?
    let config: LabFlowConfig
}

enum FlowPredicates {

    /// 支持 "!" 前缀取反
    static func evaluate(_ expression: String, _ ctx: FlowContext) -> Bool {
        if expression.hasPrefix("!") { return !evaluate(String(expression.dropFirst()), ctx) }
        switch expression {
        case "hasImage":
            return ctx.project.background.imagePath != nil
        case "enteredWithImage":
            return ctx.project.flow.enteredWithImage
        case "aspectOff16x9":
            guard let a = ctx.analysis else { return false }
            return abs(a.aspect / (16.0 / 9) - 1) > 0.05
        case "hasPerson":
            return ctx.analysis?.hasPerson ?? false
        case "personSplit":
            return ctx.project.person != nil
        case "domainAbstract":
            return ctx.analysis?.domain == "abstract"
        default:
            return false                         // 配置校验已拦截未知名字，这里只是兜底
        }
    }
}
