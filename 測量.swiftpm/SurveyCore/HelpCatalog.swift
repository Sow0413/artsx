import Foundation

/// アプリに同梱する使い方。圏外でも読める。形は id / title / steps / notes。
public struct HelpTopic: Equatable, Sendable, Identifiable, Codable {
    public var id: String
    public var title: String
    public var steps: [String]
    public var notes: [String]

    public init(id: String, title: String, steps: [String], notes: [String]) {
        self.id = id
        self.title = title
        self.steps = steps
        self.notes = notes
    }
}

public struct HelpBook: Equatable, Sendable, Codable {
    public var topics: [HelpTopic]

    public init(topics: [HelpTopic]) {
        self.topics = topics
    }

    public func topic(id: String) -> HelpTopic? {
        topics.first { $0.id == id }
    }
}

/// 画面の「？」が開く項目。どれも同梱データの id を指す。
public enum HelpAnchor: String, CaseIterable, Sendable {
    case stakeout
    case serverSend = "server_send"
    case align
    case stakeAlign = "stake_align"
    case childDrawings = "child_drawings"
    case rtk
    case r10
    case sameName = "same_name"

    public var topicID: String {
        switch self {
        case .rtk: return "receiver"
        default: return rawValue
        }
    }
}

public enum HelpCatalog {
    public static let resourceName = "help_ios"
    public static let requiredTopicIDs = [
        "start", "receiver", "r10", "measure", "bubble", "stakeout",
        "height", "server_send", "align", "stake_align", "child_drawings",
        "same_name", "trouble"
    ]

    public static func load(from data: Data) throws -> HelpBook {
        let book = try JSONDecoder().decode(HelpBook.self, from: data)
        try validate(book)
        return book
    }

    public static func bundled() throws -> HelpBook {
        guard let url = Bundle.module.url(forResource: resourceName, withExtension: "json") else {
            throw HelpCatalogError.missingResource
        }
        return try load(from: Data(contentsOf: url))
    }

    public static func validate(_ book: HelpBook) throws {
        if book.topics.isEmpty { throw HelpCatalogError.empty }
        var seen = Set<String>()
        for topic in book.topics {
            if topic.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw HelpCatalogError.blankID
            }
            if topic.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw HelpCatalogError.blankTitle(topic.id)
            }
            if topic.steps.isEmpty { throw HelpCatalogError.noSteps(topic.id) }
            if seen.contains(topic.id) { throw HelpCatalogError.duplicateID(topic.id) }
            seen.insert(topic.id)
        }
        for id in requiredTopicIDs where !seen.contains(id) {
            throw HelpCatalogError.missingTopic(id)
        }
        for anchor in HelpAnchor.allCases where !seen.contains(anchor.topicID) {
            throw HelpCatalogError.missingAnchor(anchor.rawValue, anchor.topicID)
        }
    }
}

public enum HelpCatalogError: Error, Equatable {
    case missingResource
    case empty
    case blankID
    case blankTitle(String)
    case noSteps(String)
    case duplicateID(String)
    case missingTopic(String)
    case missingAnchor(String, String)
}
