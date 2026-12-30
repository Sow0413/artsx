import SwiftUI
import SurveyCore

/// R10 の傾き補正を使っているか。効いていないと読める間は出さない。
struct R10TiltSheet: View {
    @ObservedObject var field: FieldModel

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text(stateLine)
                    .font(SurveyType(16, .semibold))
                    .foregroundStyle(SurveyColor.amber)
                    .accessibilityIdentifier("r10-tilt-state")
                Text(R10Height.question)
                    .font(SurveyType(17, .heavy))
                Button {
                    field.answerR10Tilt(true)
                } label: {
                    Text((field.r10TiltUsed == true ? "✓ " : "") + "使っている")
                        .font(SurveyType(18, .heavy))
                        .frame(maxWidth: .infinity, minHeight: 56)
                }
                .accessibilityIdentifier("r10-tilt-yes")
                Button {
                    field.answerR10Tilt(false)
                } label: {
                    Text((field.r10TiltUsed == false && field.r10Tilt?.state != .off ? "✓ " : "") + "使っていない")
                        .font(SurveyType(18, .heavy))
                        .frame(maxWidth: .infinity, minHeight: 56)
                }
                .accessibilityIdentifier("r10-tilt-no")
                Spacer()
            }
            .padding(20)
            .navigationTitle("R10の傾き補正")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { field.closeR10Tilt() }
                }
            }
        }
    }

    private var stateLine: String {
        switch field.r10Tilt?.state {
        case .maybe:
            return "受信機の知らせでは、傾き補正が効いているかもしれません。"
        case .unknown:
            return "受信機から傾き補正の知らせが届いていないので、分かりません。"
        default:
            return "受信機の知らせから、効いていないと見ています。ポール高とアンテナ高を引きます。"
        }
    }
}
