import Foundation

// 具名默认规则（lab-presets.json defaultRules，规格 §5、§7.4）。只算「AI 先给的答案」，不改工程。

enum FlowDefaults {

    // MARK: - framing

    /// 按标注的焦点位置给初始取景框：图内最大的 16:9 框，按锚点贴边
    static func framing(analysis: LabAnalysis?, presets: LabPresets) -> NormRect {
        let aspect = analysis?.aspect ?? 16.0 / 9
        let rule = presets.defaultRules.framingFromFocalPoint
        let focal = analysis?.metadata?.composition.focalPoint.lowercased() ?? ""
        var key = rule.fallback
        if rule.start.contains(where: focal.contains) { key = "start" }
        else if rule.end.contains(where: focal.contains) { key = "end" }
        let anchor = presets.framing[key]?.anchor ?? [0.5, 0.5]
        return largestFrame(imageAspect: aspect, anchorX: anchor.first ?? 0.5, anchorY: anchor.last ?? 0.5)
    }

    /// 图片归一化坐标下最大的 16:9 取景框
    static func largestFrame(imageAspect: Double, anchorX: Double, anchorY: Double) -> NormRect {
        let target = 16.0 / 9
        if imageAspect > target {          // 图更宽：框占满高度
            let w = target / imageAspect
            return NormRect(x: (1 - w) * anchorX, y: 0, width: w, height: 1)
        } else {                           // 图更高：框占满宽度
            let h = imageAspect / target
            return NormRect(x: 0, y: (1 - h) * anchorY, width: 1, height: h)
        }
    }

    // MARK: - feel / wind / depth

    static func feel(analysis: LabAnalysis?, presets: LabPresets) -> Feel {
        let table = presets.defaultRules.feelFromEnergy
        let key = analysis?.metadata?.energy.rawValue ?? ""
        return Feel(rawValue: table[key] ?? table["fallback"] ?? "natural") ?? .natural
    }

    static func wind(presets: LabPresets) -> WindChoice {
        WindChoice(rawValue: presets.defaultRules.windDefault.value) ?? .leftToRight
    }

    static func parallax(analysis: LabAnalysis?, presets: LabPresets) -> ParallaxChoice {
        let rule = presets.defaultRules.parallaxFromDepth
        if let domain = analysis?.domain, let forced = rule.domainOverride[domain] {
            return ParallaxChoice(rawValue: forced) ?? .subtle
        }
        let value: String
        switch analysis?.metadata?.depth.openness {
        case "vast": value = rule.vast
        case "open": value = rule.open
        case "medium": value = rule.medium
        case "enclosed": value = rule.enclosed
        default: value = rule.fallback
        }
        return ParallaxChoice(rawValue: value) ?? .subtle
    }

    // MARK: - atmosphere

    /// 推荐列表（规则从旧 LabController.analyzeBackground 迁出，行为不变），按偏好排序，最多 maxItems
    static func atmosphereRecommendations(project: LabProject, analysis: LabAnalysis?, presets: LabPresets, maxItems: Int) -> [AtmosphereKind] {
        let isSolid = project.background.imagePath == nil
        let brightFlat = !isSolid && (analysis?.isBrightFlat ?? false)
        let words = analysis?.keywords ?? ""
        let disabled = Set(presets.domains[analysis?.domain ?? ""]?.disabledAtmosphere ?? [])
        var picks: [AtmosphereKind] = []
        for name in presets.atmosphere.orderPreference {
            guard let kind = AtmosphereKind(rawValue: name), let rule = presets.atmosphere.kinds[name],
                  !disabled.contains(name) else { continue }
            if brightFlat && (rule.blockedIfBrightFlat ?? false) { continue }
            var ok = rule.recommendAlways ?? false
            if isSolid && (rule.recommendForSolid ?? false) { ok = true }
            if brightFlat && (rule.recommendIfBrightFlat ?? false) { ok = true }
            if let kw = rule.recommendIfKeywords, kw.contains(where: words.contains) { ok = true }
            if ok { picks.append(kind) }
        }
        return Array(picks.prefix(maxItems))
    }

    static func atmosphereDefault(_ recommendations: [AtmosphereKind], presets: LabPresets) -> [AtmosphereKind] {
        Array(recommendations.prefix(presets.defaultRules.atmosphereTopPick.checkFirstN))
    }

    // MARK: - 域强度上限

    static func strengthCap(analysis: LabAnalysis?, presets: LabPresets) -> Double {
        presets.domains[analysis?.domain ?? ""]?.strengthCap ?? 1
    }
}
