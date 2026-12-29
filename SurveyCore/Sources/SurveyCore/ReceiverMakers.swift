import Foundation

/// 選ぶ画面の1社。`ready` はつなげる機種、`waiting` は接続を準備中の機種。
public struct ReceiverMaker: Equatable, Sendable {
    public var name: String
    public var ready: [ReceiverModel]
    public var waiting: [ReceiverModel]
    public var count: Int { ready.count + waiting.count }

    public init(name: String, ready: [ReceiverModel], waiting: [ReceiverModel]) {
        self.name = name
        self.ready = ready
        self.waiting = waiting
    }
}

/// 機種の表を、選ぶ画面のためにメーカーでまとめる。おすすめは、この端末でつなげる物だけ。
public enum ReceiverMakers {
    public static let drogger = "ビズステーション（Drogger）"

    /// 「おすすめの受信機」の既定。iOS でつなげる物だけを出す。
    public static let recommended = [ReceiverCatalog.viDoc.id, drogger, ReceiverCatalog.r10.id]

    public enum Pick: Equatable, Sendable {
        case one(ReceiverModel)
        case maker(ReceiverMaker)

        public var title: String {
            switch self {
            case .one(let model): return model.name
            case .maker(let maker):
                if let open = maker.name.firstIndex(of: "（"),
                   let close = maker.name[open...].firstIndex(of: "）") {
                    let inner = maker.name[maker.name.index(after: open)..<close]
                    if !inner.isEmpty { return String(inner) }
                }
                return maker.name
            }
        }
    }

    /// 今の表でつなげる物だけを、決めた順に。
    public static func picks(models: [ReceiverModel] = ReceiverCatalog.models) -> [Pick] {
        let makers = grouped(models: models)
        return recommended.compactMap { key in
            if let model = models.first(where: { $0.id == key }), model.profile.connectable, model.id != ReceiverCatalog.generic.id {
                return .one(model)
            }
            if let maker = makers.first(where: { $0.name == key && !$0.ready.isEmpty }) {
                return .maker(maker)
            }
            return nil
        }
    }

    public static func name(_ model: ReceiverModel) -> String {
        if model.maker == "ビズステーション" { return drogger }
        return model.maker
    }

    public static func grouped(models: [ReceiverModel], text: String = "") -> [ReceiverMaker] {
        let found = text.isEmpty ? models : ReceiverCatalog.search(text)
        let usable = found.filter { $0.id != ReceiverCatalog.generic.id }
        let grouped = Dictionary(grouping: usable, by: name)
        return grouped.map { name, list in
            let ready = list.filter(\.profile.connectable)
            let waiting = list.filter { !$0.profile.connectable }
            return ReceiverMaker(name: name, ready: ready, waiting: waiting)
        }
        .sorted { lhs, rhs in
            if lhs.ready.isEmpty != rhs.ready.isEmpty { return !lhs.ready.isEmpty }
            return lhs.name < rhs.name
        }
    }
}
