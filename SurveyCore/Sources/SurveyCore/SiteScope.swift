import Foundation

/// 「今の現場」に結び付ける。観測・仮置き・生データ・書き出しの名前を、開いている現場だけに絞る。
/// 現場を切り替えたら、表示も書き出しもその現場の物だけになる。古い記録（現場の印が無い物）は消さずに「現場不明」として残す。
public enum SiteScope {
    /// 現場の名前をフォルダ名・ファイル名に使える形にする（/ : などを全角の「_」へ。空なら「現場なし」）。
    public static func safeName(_ name: String?) -> String {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "現場なし" }
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.newlines).union(.controlCharacters)
        let cleaned = String(trimmed.unicodeScalars.map { banned.contains($0) ? "_" : Character($0) })
        return cleaned.hasPrefix(".") ? "_" + cleaned.dropFirst() : cleaned
    }

    /// その現場の観測か。印の無い古い観測は「現場不明」なので、どの現場でも出す（黙って消さない）。
    public static func belongs(_ observation: FieldObservation, to project: String?) -> Bool {
        guard let project else { return observation.projectName == nil }
        return observation.projectName == nil || observation.projectName == project
    }

    /// 印の無い古い観測を、この現場の物とみなす距離。現場の台帳の点からこれより遠い物は別の現場。
    public static let legacyRadiusMeters = 5_000.0

    /// 印の無い古い観測が、この現場の近く（台帳の点のどれかから legacyRadiusMeters 以内）か。台帳が空なら分からないので出す。
    public static func near(_ observation: FieldObservation, anchors: [(latitude: Double, longitude: Double)]) -> Bool {
        guard !anchors.isEmpty else { return true }
        let lat = observation.captured.latitudeDegrees, lon = observation.captured.longitudeDegrees
        let cosine = max(0.2, abs(cos(lat * .pi / 180)))
        return anchors.contains { anchor in
            let north = (anchor.latitude - lat) * 111_320
            let east = (anchor.longitude - lon) * 111_320 * cosine
            return north * north + east * east <= legacyRadiusMeters * legacyRadiusMeters
        }
    }

    /// 仮置き＝今の現場の観測のうち、座標簿に同じ名前が無く、外していない物。新しい順でなく取った順。
    /// anchors は今の現場の台帳の点（印の無い古い観測を、近い現場にだけ出すため）。
    public static func staged(
        _ observations: [FieldObservation],
        project: String?,
        booked: Set<String>,
        dismissed: Set<UUID>,
        anchors: [(latitude: Double, longitude: Double)] = []
    ) -> [FieldObservation] {
        var seen = Set<String>()
        var result: [FieldObservation] = []
        // 同じ名前を取り直した時は、最後の1回だけを仮置きに出す（古い方は観測ログに残る）。
        for observation in observations.reversed()
        where belongs(observation, to: project) && !booked.contains(observation.name) && !dismissed.contains(observation.id)
            && (observation.projectName != nil || near(observation, anchors: anchors)) {
            if seen.insert(observation.name).inserted { result.append(observation) }
        }
        return result.reversed()
    }

    /// 生データの置き場所。Documents/raw/<現場>/。受信機の設定の控え（戻し用）は raw/ の直下に残す。
    public static func rawFolder(documents: URL, project: String?) -> URL {
        documents
            .appendingPathComponent("raw", isDirectory: true)
            .appendingPathComponent(safeName(project), isDirectory: true)
    }

    /// その現場の生データ（.ubx）と付属（同じ名前の .json）。
    public static func rawFiles(in folder: URL) -> (ubx: [URL], sidecars: [URL]) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let ubx = files.filter { $0.pathExtension.lowercased() == "ubx" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let names = Set(ubx.map { $0.deletingPathExtension().lastPathComponent })
        let sidecars = files.filter { $0.pathExtension.lowercased() == "json" && names.contains($0.deletingPathExtension().lastPathComponent) }
        return (ubx, sidecars.sorted { $0.lastPathComponent < $1.lastPathComponent })
    }

    /// 書き出すファイルの名前。現場・日付・系が名前で分かるように（受け取った人が開かずに取り違えない）。
    /// 例: 「北工区_20261130_6系_座標.sima」
    public static func exportFileName(project: String?, date: Date, zone: Int, base: String, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let day = String(format: "%04d%02d%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return "\(safeName(project))_\(day)_\(zone)系_\(base)"
    }

    /// 書き出し・送信の前に言う一言。台帳に入っていない仮置きは書き出しにも送信にも入らない。
    public static func stagedWarning(_ count: Int) -> String? {
        count > 0 ? "仮置きが \(count) 件、台帳に入っていません（書き出し・送信には入りません）。データ管理の「全部入れる」で入ります。" : nil
    }
}

/// 記録ボタンの上に出す1行。押す前に「どの現場・どの系・どの受信機・高さをどう下ろすか」を見せる。
/// 器械設定をまだ一度も残していない現場では、ポール高は既定の 2m のまま＝高さが黙ってずれるので、注意として出す。
public enum RecordSetup {
    public struct Line: Equatable, Sendable {
        public var text: String
        /// 記録前に直した方がよい（現場なし・器械設定がまだ・受信機が iPhone）。
        public var caution: Bool
    }

    public static func line(
        site: String?,
        zone: Int?,
        receiver: ReceiverKind?,
        instrumentSaved: Bool,
        instrument: SiteInstrument
    ) -> Line {
        var parts: [String] = []
        var caution = false
        if let site, !site.isEmpty { parts.append(site) } else { parts.append("現場なし"); caution = true }
        if let zone { parts.append(ExportZone.label(zone)) }
        if let receiver {
            parts.append(receiver.label)
            if receiver == .iphoneGPS { caution = true }
        }
        if !instrumentSaved {
            parts.append("高さ: 器械設定がまだ（ポール \(String(format: "%.3f", instrument.poleMeters)) m のまま）")
            caution = true
        } else if instrument.antennaMethod == "laser" {
            parts.append("高さ: 下レーザー（記録のたびに測る）")
        } else {
            parts.append("高さ: ポール \(String(format: "%.3f", instrument.poleMeters)) m")
        }
        return Line(text: parts.joined(separator: "・"), caution: caution)
    }
}
