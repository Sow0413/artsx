import Foundation

/// CSV の読み書き（RFC 4180）。点名や出典に , " 改行が入っても列がずれないように、書く時は必要な欄だけ "" で囲み、
/// 読む時は囲みを外す。先頭の BOM は捨てる。見出しが重なっても落ちない（最初の列を使う）。
public enum CSVText {
    /// 1欄を書く形にする。, " 改行 先頭末尾の空白 が無ければそのまま。
    public static func field(_ value: String) -> String {
        let needs = value.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline })
            || value.first?.isWhitespace == true || value.last?.isWhitespace == true
        guard needs else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    public static func row(_ values: [String]) -> String {
        values.map(field).joined(separator: ",")
    }

    /// 全体を行と欄に分ける。囲みの中の改行は欄の一部。空行は飛ばす。囲みの外の欄は前後の空白を落とす。
    public static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var fields: [String] = []
        var current = ""
        var quoted = false          // 今の欄が "" で始まった
        var inQuotes = false
        var characters = Array(text)
        if characters.first == "\u{FEFF}" { characters.removeFirst() }
        var index = 0
        func endField() {
            fields.append(quoted ? current : current.trimmingCharacters(in: .whitespaces))
            current = ""
            quoted = false
        }
        func endRow() {
            endField()
            if !(fields.count == 1 && fields[0].isEmpty) { rows.append(fields) }
            fields = []
        }
        while index < characters.count {
            let character = characters[index]
            if inQuotes {
                if character == "\"" {
                    if index + 1 < characters.count, characters[index + 1] == "\"" {
                        current.append("\"")
                        index += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    current.append(character)
                }
            } else if character == "\"" && current.trimmingCharacters(in: .whitespaces).isEmpty && !quoted {
                current = ""
                quoted = true
                inQuotes = true
            } else if character == "," {
                endField()
            } else if character.isNewline {
                endRow()
            } else if !(quoted && character.isWhitespace) {
                current.append(character)
            }
            index += 1
        }
        if !current.isEmpty || !fields.isEmpty || quoted { endRow() }
        return rows
    }

    /// 見出し→列番号。重なった見出しは最初の列。BOM や前後の空白は外してある前提（rows が外す）。
    public static func headerIndex(_ header: [String]) -> [String: Int] {
        Dictionary(header.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    }
}
