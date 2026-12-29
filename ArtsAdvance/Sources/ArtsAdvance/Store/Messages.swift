import Foundation

/// 業務口の失敗を、画面に出す日本語に。サーバの理由（error の文字）で言い分けられる所だけ言い分ける。
public extension GatewayError {
    var message: String {
        switch self {
        case .unauthorized: return "この端末の鍵が無いか止められています"
        case .forbidden(let why):
            switch why {
            case "no_seat": return "この端末の契約（スタンダード）がありません"
            case "commander_only": return "測量士のログインが要ります"
            case "not_member": return "この現場のメンバーではありません（閉じられた現場かもしれません）"
            default: return "この操作は許されていません"
            }
        case .notFound(let why):
            switch why {
            case "no_request": return "その申請はもうありません"
            case "not_member": return "その子機はもう参加していません"
            case "no_ticket": return "その参加 QR はもう使えません"
            default: return "見つかりません"
            }
        case .conflict(let why):
            switch why {
            case "cap_reached": return "上限の台数に達しています"
            case "rover_no_taken": return "その R番号は使われています"
            case "in_other_site": return "その端末は別の現場に参加しています"
            case "version_mismatch": return "割り振りが他で直されました。取り直してください"
            case "crs_version_mismatch": return "座標系の版が違います。取り直してください"
            case "closed": return "この現場は閉じられています"
            case "already_in_site": return "この iPad は別の現場を開いています"
            default: return "食い違いがありました（\(why)）"
            }
        case .expired: return "期限が切れています"
        case .tooLarge: return "大きすぎます"
        case .rateLimited: return "混み合っています。少し待ってください"
        case .upstreamDown: return "艦につながりません（後で送り直します）"
        case .badResponse(let c): return "サーバの返事が読めません（\(c)）"
        case .transport: return "通信できません（圏外かもしれません）"
        }
    }
}

public func advanceMessage(_ e: Error) -> String {
    if let g = e as? GatewayError { return g.message }
    if let a = e as? AdvanceStoreError { return a.message }
    if let r = e as? ReviewError {
        switch r { case .reasonRequired(let why): return why; case .surveyorRequired: return "測量士のログインが要ります" }
    }
    return "うまくいきませんでした"
}

/// Store が自分で止める時の理由（サーバに送る前に止める）。
public enum AdvanceStoreError: Error, Equatable, Sendable {
    case noSite
    case capReached(Int)
    case badRoverNo(String)
    case roverNoTaken(String)
    case unknownRover(String)
    case unknownPoint(String)
    case alreadyAssigned(point: String, rover: String)
    case duplicateInPayload(String)
    case unconfirmedUnreviewed(Int)
    case caseNotAllowed(String)
    case badCap(Int)
    case missingCRS
    case badQR
    case notActive
    case assignmentNotLoaded
    case packMismatch(String)
    case noRovers
    case nothingToSplit
    case badNewPointUUID
    case newPointDisabled
    case newPointNeedsTap
    case newPointNeedsRover
    public var message: String {
        switch self {
        case .noSite: return "現場が開かれていません"
        case .capReached(let n): return "上限の \(n) 台に達しています"
        case .badRoverNo(let r): return "R番号は R01〜R10 です（\(r)）"
        case .roverNoTaken(let r): return "\(r) は使われています"
        case .unknownRover(let r): return "\(r) は参加していません"
        case .unknownPoint(let p): return "\(p) は計画にありません"
        case .alreadyAssigned(let p, let r): return "\(p) は \(r) に割り振り済みです（移すなら「移す」で）"
        case .duplicateInPayload(let p): return "\(p) が2台に割り振られています"
        case .unconfirmedUnreviewed(let n): return "採否の決まっていない観測が \(n) 件あります"
        case .caseNotAllowed(let c): return "\(c) は許可された案件ではありません"
        case .badCap(let n): return "上限台数は 1〜10 です（\(n)）"
        case .missingCRS: return "座標系を選んでください"
        case .badQR: return "サーバの QR の形が違います"
        case .notActive: return "今は使えません"
        case .assignmentNotLoaded: return "今の割り振りを先に読み込んでください"
        case .packMismatch(let p): return "\(p) は今の現場パックの版で測った観測ではありません（採用できません）"
        case .noRovers: return "参加している子機がいません"
        case .nothingToSplit: return "割り振っていない残りの点がありません"
        case .badNewPointUUID: return "座標簿の番号は現場をまたいで重ならない UUID にしてください"
        case .newPointDisabled: return "本番では新点観測を止めています。目録の版が上がると、ほかの子機の未送信観測が採用されなくなるためです"
        case .newPointNeedsTap: return "地図を押して、測る場所を置いてください"
        case .newPointNeedsRover: return "測る子機を選んでください"
        }
    }
}
