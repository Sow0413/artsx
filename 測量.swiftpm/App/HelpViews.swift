import SwiftUI
import SurveyCore

/// 画面の小さな「？」。押すとその項目の説明だけを開き、裏の測設や入力はそのまま残す。
struct HelpQuestionButton: View {
    var anchor: HelpAnchor
    @State private var open = false

    var body: some View {
        Button {
            open = true
        } label: {
            Text("？")
                .font(SurveyType(16, .heavy))
                .foregroundStyle(SurveyColor.text)
                .frame(width: 44, height: 44)
                .background(SurveyColor.card, in: Circle())
                .overlay(Circle().stroke(SurveyColor.line, lineWidth: SurveyColor.stroke))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("使い方")
        .accessibilityIdentifier("help-q-\(anchor.rawValue)")
        .sheet(isPresented: $open) {
            HelpSheet(start: .topic(anchor.topicID))
        }
    }
}

enum HelpStart: Equatable {
    case list
    case topic(String)
}

struct HelpSheet: View {
    var start: HelpStart
    @Environment(\.dismiss) private var dismiss
    @State private var path: [String] = []
    @State private var book: HelpBook?
    @State private var loadError = false

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let book {
                    if case let .topic(id) = start, path.isEmpty, let topic = book.topic(id: id) {
                        HelpTopicPage(topic: topic)
                    } else {
                        HelpListPage(book: book)
                    }
                } else if loadError {
                    Text("使い方を読めませんでした。")
                        .font(SurveyType(20, .heavy))
                        .padding(20)
                } else {
                    ProgressView()
                }
            }
            .background(SurveyColor.background)
            .foregroundStyle(SurveyColor.text)
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                        .font(SurveyType(17, .heavy))
                        .accessibilityIdentifier("help-close")
                }
            }
            .navigationDestination(for: String.self) { id in
                if let topic = book?.topic(id: id) {
                    HelpTopicPage(topic: topic)
                }
            }
        }
        .accessibilityIdentifier(sheetIdentifier)
        .onAppear(perform: load)
    }

    private var navigationTitle: String {
        if case let .topic(id) = start, path.isEmpty {
            return book?.topic(id: id)?.title ?? "使い方"
        }
        return "使い方"
    }

    private var sheetIdentifier: String {
        if case .topic = start, path.isEmpty { return "screen-help-topic" }
        return "screen-help-list"
    }

    private func load() {
        do {
            book = try HelpCatalog.bundled()
            loadError = false
        } catch {
            loadError = true
        }
    }
}

struct HelpHomePage: View {
    var onLeave: () -> Void
    @State private var path: [String] = []
    @State private var book: HelpBook?
    @State private var loadError = false

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let book {
                    HelpListPage(book: book)
                } else if loadError {
                    Text("使い方を読めませんでした。")
                        .font(SurveyType(20, .heavy))
                        .padding(20)
                } else {
                    ProgressView()
                }
            }
            .background(SurveyColor.background)
            .foregroundStyle(SurveyColor.text)
            .navigationTitle("使い方")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: onLeave) {
                        Label("戻る", systemImage: "chevron.left")
                            .font(SurveyType(18, .heavy))
                            .frame(minWidth: 56, minHeight: 56)
                    }
                    .accessibilityIdentifier("data-back")
                }
            }
            .navigationDestination(for: String.self) { id in
                if let topic = book?.topic(id: id) {
                    HelpTopicPage(topic: topic)
                }
            }
        }
        .accessibilityIdentifier("screen-help")
        .onAppear {
            do {
                book = try HelpCatalog.bundled()
            } catch {
                loadError = true
            }
        }
    }
}

struct HelpListPage: View {
    var book: HelpBook

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("知りたい項目を押してください。圏外でも読めます。")
                    .font(SurveyType(18, .heavy))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("help-list-lead")
                ForEach(book.topics) { topic in
                    NavigationLink(value: topic.id) {
                        HStack(alignment: .center, spacing: 12) {
                            Text(topic.title)
                                .font(SurveyType(22, .heavy))
                                .foregroundStyle(SurveyColor.text)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(SurveyColor.muted)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                        .background(SurveyColor.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(SurveyColor.line, lineWidth: SurveyColor.stroke)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("help-topic-\(topic.id)")
                }
            }
            .padding(20)
            .padding(.bottom, 40)
        }
        .accessibilityIdentifier("screen-help-list")
    }
}

struct HelpTopicPage: View {
    var topic: HelpTopic

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(topic.title)
                    .font(SurveyType(26, .heavy))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("help-topic-title")
                ForEach(Array(topic.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 12) {
                        Text("\(index + 1)")
                            .font(SurveyType(22, .heavy))
                            .foregroundStyle(SurveyColor.onAccent)
                            .frame(width: 36, height: 36)
                            .background(SurveyColor.blue, in: Circle())
                        HelpMarkedText(text: step, size: 20)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("help-step-\(index + 1)")
                }
                if !topic.notes.isEmpty {
                    Text("メモ")
                        .font(SurveyType(18, .heavy))
                        .padding(.top, 8)
                    ForEach(Array(topic.notes.enumerated()), id: \.offset) { index, note in
                        HelpMarkedText(text: note, size: 18)
                            .accessibilityIdentifier("help-note-\(index + 1)")
                    }
                }
            }
            .padding(20)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(SurveyColor.background)
        .navigationTitle(topic.title)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("screen-help-topic")
    }
}

/// 「」で囲んだボタン名を目立たせる。
struct HelpMarkedText: View {
    var text: String
    var size: CGFloat

    var body: some View {
        attributed
            .font(SurveyType(size, .semibold))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var attributed: Text {
        var result = Text("")
        var rest = text[...]
        while let start = rest.firstIndex(of: "「"),
              let end = rest[start...].firstIndex(of: "」") {
            let before = String(rest[..<start])
            let marked = String(rest[start...end])
            if !before.isEmpty {
                result = result + Text(before)
            }
            result = result + Text(marked).font(SurveyType(size, .heavy)).foregroundColor(SurveyColor.amber)
            rest = rest[rest.index(after: end)...]
        }
        if !rest.isEmpty {
            result = result + Text(String(rest))
        }
        return result
    }
}
