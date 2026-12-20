import Foundation

/// 作業の要求に対する色。緑は要求以内、黄は2倍以内、赤はそれより粗い。灰は位置が無い。
public enum AccuracyTone: String, Sendable, Codable, Equatable {
    case grey
    case amber
    case yellow
    case red
    case green
}

public struct AccuracyBadgeModel: Equatable, Sendable {
    public var tone: AccuracyTone
    public var text: String
    public var accessibilityText: String
    /// 外部の RTK Fix で、かつ今の作業の要求を満たすときだけ真。
    public var isStakeoutGrade: Bool
    /// 足りない軸と、届く手段。足りていれば空。
    public var guidance: String
    /// 楽観的な機器に係数をかけたときの注記。かけていなければ空。
    public var caution: String
    /// FIX / FLOAT / DGPS / 単独 / CLAS。位置が無いときは「—」。
    public var solutionLabel: String

    public init(
        tone: AccuracyTone,
        text: String,
        accessibilityText: String,
        isStakeoutGrade: Bool,
        guidance: String = "",
        caution: String = "",
        solutionLabel: String = "—"
    ) {
        self.tone = tone
        self.text = text
        self.accessibilityText = accessibilityText
        self.isStakeoutGrade = isStakeoutGrade
        self.guidance = guidance
        self.caution = caution
        self.solutionLabel = solutionLabel
    }
}

public enum AccuracyFormat {
    /// 1m 以上はメートル、未満はセンチ。`approximate` のとき「約」を付ける。
    public static func label(meters: Double, approximate: Bool) -> String {
        guard meters.isFinite else { return approximate ? "約—m" : "—m" }
        let value = abs(meters)
        let prefix = approximate ? "約" : ""
        if value >= 1 {
            let rounded = Int(value.rounded(.toNearestOrAwayFromZero))
            return "\(prefix)\(rounded)m"
        }
        var centimeters = Int((value * 100).rounded(.toNearestOrAwayFromZero))
        if centimeters == 0, value > 0 {
            centimeters = 1
        }
        return "\(prefix)\(centimeters)cm"
    }
}

public enum AccuracyPolicy {
    public static func tone(
        for position: GeodeticPosition,
        work: WorkRequirement = WorkCatalog.provisional.selected,
        trust: InstrumentTrust = InstrumentTrust(),
        safetyFactor: Double = WorkCatalog.defaultSafetyFactor,
        correction: ControlCorrection? = nil,
        now: Date = Date()
    ) -> AccuracyTone {
        judgment(for: position, work: work, trust: trust, safetyFactor: safetyFactor, correction: correction, now: now).tone
    }

    public static func badge(
        for reading: PositionReading,
        work: WorkRequirement = WorkCatalog.provisional.selected,
        trust: InstrumentTrust = InstrumentTrust(),
        safetyFactor: Double = WorkCatalog.defaultSafetyFactor,
        correction: ControlCorrection? = nil,
        now: Date = Date(),
        operatingStage: PositionStage? = nil,
        stageNotice: String = "",
        demoteForStageDrop: Bool = false,
        builtinGNSSName: String = "iPhone GPS"
    ) -> AccuracyBadgeModel {
        switch reading.availability {
        case .denied:
            return idle(text: "位置情報を許可してください", work: work)
        case .unavailable:
            return idle(text: "位置を取得できません", work: work)
        case .waiting, .available:
            guard let position = reading.position, position.isPlottable else {
                return idle(text: "位置を取得中", work: work)
            }
            guard position.hasValidHorizontalAccuracy else {
                return AccuracyBadgeModel(
                    tone: .grey,
                    text: "精度不明",
                    accessibilityText: "\(work.shortTitle)。段階\(position.stage.rawValue)。精度不明",
                    isStakeoutGrade: false,
                    solutionLabel: position.solutionLabel
                )
            }
            let judged = judgment(
                for: position,
                work: work,
                trust: trust,
                safetyFactor: safetyFactor,
                correction: correction,
                now: now
            )
            var tone = judged.tone
            var guidance = judged.guidance
            if demoteForStageDrop {
                if tone == .green { tone = .yellow }
                guidance = [stageNotice, guidance].filter { !$0.isEmpty }.joined(separator: " ")
            } else if !stageNotice.isEmpty {
                guidance = [stageNotice, guidance].filter { !$0.isEmpty }.joined(separator: " ")
            }
            let text = "\(position.solutionLabel)　\(detail(for: position, builtinGNSSName: builtinGNSSName))"
            let stage = operatingStage ?? position.stage
            let accessibility = [
                work.shortTitle,
                "段階\(stage.rawValue)。\(text)",
                guidance,
                judged.caution
            ].filter { !$0.isEmpty }.joined(separator: "。")
            return AccuracyBadgeModel(
                tone: tone,
                text: text,
                accessibilityText: accessibility,
                isStakeoutGrade: position.isTrustedRTKFix && tone == .green,
                guidance: guidance,
                caution: judged.caution,
                solutionLabel: position.solutionLabel
            )
        }
    }

    public static func judgment(
        for position: GeodeticPosition,
        work: WorkRequirement,
        trust: InstrumentTrust = InstrumentTrust(),
        safetyFactor: Double = WorkCatalog.defaultSafetyFactor,
        correction: ControlCorrection? = nil,
        now: Date = Date()
    ) -> (tone: AccuracyTone, guidance: String, caution: String) {
        guard position.isPlottable, position.hasValidHorizontalAccuracy else {
            return (.grey, "", "")
        }
        let adjusted = correction?.judgmentMeters(for: position, now: now)
        let factor = adjusted == nil ? trust.factor(for: position, safetyFactor: safetyFactor) : 1
        let reportedHorizontal = adjusted?.horizontal ?? position.horizontalAccuracyMeters
        let reportedVertical = adjusted?.vertical ?? position.verticalAccuracyMeters
        let horizontal = WorkJudgment.axis(
            reported: reportedHorizontal,
            requirement: work.horizontalMeters,
            factor: factor
        )
        let vertical = reportedVertical.flatMap { value -> AxisJudgment? in
            guard value.isFinite, value >= 0 else { return nil }
            return WorkJudgment.axis(reported: value, requirement: work.verticalMeters, factor: factor)
        }
        let verticalMissing = vertical == nil
        let tone = WorkJudgment.tone(horizontal: horizontal, vertical: vertical, verticalMissing: verticalMissing)
        let caution = adjusted?.note ?? WorkJudgment.caution(factor: factor)
        return (
            tone,
            WorkJudgment.guidance(work: work, horizontal: horizontal, vertical: vertical, verticalMissing: verticalMissing && horizontal != nil),
            caution
        )
    }

    private static func idle(text: String, work: WorkRequirement) -> AccuracyBadgeModel {
        AccuracyBadgeModel(
            tone: .grey,
            text: text,
            accessibilityText: "\(work.shortTitle)。段階なし。\(text)",
            isStakeoutGrade: false
        )
    }

    private static func detail(for position: GeodeticPosition, builtinGNSSName: String) -> String {
        let magnitude = AccuracyFormat.label(
            meters: position.horizontalAccuracyMeters,
            approximate: !position.isTrustedRTKFix
        )
        if position.receiver == .iphoneGPS {
            return "\(builtinGNSSName) \(magnitude)"
        }
        if position.stage == .hybrid, position.fixQuality != .rtkFix {
            return "併用 \(magnitude)"
        }
        return magnitude
    }
}
