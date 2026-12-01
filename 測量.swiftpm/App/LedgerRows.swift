import SwiftUI
import SurveyCore

/// 左へスワイプすると「外す」が出る行。ScrollView の中でも使えるように自前で持つ（swipeActions は List 専用）。
struct SwipeToRemoveRow<Content: View>: View {
    var removeTitle = "外す"
    var identifier: String
    var onRemove: () -> Void
    @ViewBuilder var content: () -> Content
    @State private var offset: CGFloat = 0
    private let reveal: CGFloat = 96

    var body: some View {
        ZStack(alignment: .trailing) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { offset = 0 }
                onRemove()
            } label: {
                Text(removeTitle)
                    .font(SurveyType(16, .heavy))
                    .foregroundStyle(Color.white)
                    .frame(width: reveal)
                    .frame(maxHeight: .infinity)
                    .background(SurveyColor.red)
            }
            .buttonStyle(.plain)
            .opacity(offset < 0 ? 1 : 0)
            .accessibilityIdentifier("remove-\(identifier)")
            content()
                .background(SurveyColor.background)
                .offset(x: offset)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 18)
                        .onChanged { value in
                            guard abs(value.translation.width) > abs(value.translation.height) else { return }
                            offset = min(0, max(-reveal - 24, value.translation.width + (offset <= -reveal ? -reveal : 0)))
                        }
                        .onEnded { value in
                            guard abs(value.translation.width) > abs(value.translation.height) else { return }
                            withAnimation(.easeOut(duration: 0.2)) {
                                offset = value.translation.width < -reveal / 2 ? -reveal : 0
                            }
                        }
                )
        }
        .clipped()
        .accessibilityAction(named: Text(removeTitle)) { onRemove() }
    }
}

/// 仮置き1点＝1行。右に「入れる」（現場で押せる高さ 56 を守る）。
struct StagedRow: View {
    var observation: FieldObservation
    var onAccept: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(observation.name)  \(observation.captured.solutionLabel)")
                    .font(SurveyType(16, .heavy))
                    .lineLimit(1)
                Text(CoordinateText.accuracyMeters(observation.captured.horizontalAccuracyMeters))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(SurveyColor.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onAccept) {
                Label("入れる", systemImage: "book.closed")
                    .font(SurveyType(16, .heavy))
                    .foregroundStyle(SurveyColor.onAccent)
                    .frame(width: 112, height: 56)
                    .background(SurveyColor.blue, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("accept-\(observation.name)")
            .accessibilityLabel("\(observation.name)を台帳へ入れる")
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// 座標簿1点＝2行の表。数字は等幅で揃え、操作は右端の小さなアイコン。
struct BookRow: View {
    var entry: CoordinateBookEntry
    var detail: String
    var onAim: () -> Void
    var onRename: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                // 点名と種類は1つの文字にする（読み上げで一続きに読まれ、UI 試験も1つの部品で見る）。
                (Text(entry.name).font(SurveyType(15, .heavy))
                    + Text("  \(entry.kind ?? "")").font(.system(size: 12, weight: .semibold)).foregroundStyle(SurveyColor.muted))
                    .lineLimit(1)
                Text(String(format: "%.5f°N  %.5f°E", entry.latitudeDegrees, entry.longitudeDegrees))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .accessibilityIdentifier("book-ll-\(entry.name)")
                Text(detail)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SurveyColor.muted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onAim) {
                Image(systemName: "location.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(SurveyColor.blue)
            .accessibilityIdentifier("aim-\(entry.name)")
            .accessibilityLabel("\(entry.name)へ")
            Button(action: onRename) {
                Image(systemName: "pencil")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(SurveyColor.blue)
            .accessibilityLabel("\(entry.name)の名前を変える")
        }
        .padding(.vertical, 2)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// 保存に失敗した時の赤い帯。次に保存が通るまで消えない。
struct SaveFailureBanner: View {
    var text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(SurveyType(15, .heavy))
            .foregroundStyle(Color.white)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SurveyColor.red, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityIdentifier("save-failure")
    }
}
