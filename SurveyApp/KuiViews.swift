import SwiftUI
import SurveyCore

struct KuiCover: View {
    @ObservedObject var session: KuiSession
    @ObservedObject var field: FieldModel

    var body: some View {
        NavigationStack {
            content
                .background(SurveyColor.background)
                .foregroundStyle(SurveyColor.text)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(session.page == .pick ? "閉じる" : "戻る") { session.back() }
                            .accessibilityIdentifier("kui-back")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        HelpQuestionButton(anchor: .stakeAlign)
                    }
                }
        }
        .accessibilityIdentifier("kui-cover")
    }

    private var title: String {
        switch session.page {
        case .idle: return ""
        case .pick: return "図面を杭に合わせる"
        case .choose: return "どの杭ですか"
        case .compare: return "距離を見比べる"
        case .done: return "合わせました"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch session.page {
        case .idle:
            EmptyView()
        case .pick:
            pickPage
        case .choose:
            choosePage
        case .compare:
            comparePage
        case .done:
            donePage
        }
    }

    private var pickPage: some View {
        VStack(spacing: 0) {
            if session.document == nil {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("端末で読める DXF、SFC、点の一覧（CSV）を選んでください。")
                            .font(SurveyType(16, .semibold))
                        ForEach(session.files) { file in
                            ZumenGuideButton(title: file.name, systemImage: "doc", identifier: "kui-file-\(file.name)", prominent: false) {
                                session.load(file)
                            }
                        }
                        if session.files.isEmpty {
                            Text("この現場に、端末で読める図面はまだありません。")
                                .foregroundStyle(SurveyColor.muted)
                                .accessibilityIdentifier("kui-empty")
                        }
                    }
                    .padding(20)
                }
            } else {
                DrawingCanvasView(
                    document: session.document,
                    camera: $session.camera,
                    user: nil,
                    tone: .green,
                    accuracyText: "",
                    highlight: session.spot,
                    reachCenter: nil,
                    reachRadius: nil,
                    reachRanges: [],
                    onTap: { point, tolerance in session.touch(point, tolerance: tolerance) },
                    onFit: { size in
                        if session.camera.fittedID == nil, let document = session.document {
                            let span = max(max(document.bounds.width, document.bounds.height), 1e-6)
                            session.camera = DrawingCamera(
                                centerX: document.bounds.midX,
                                centerY: document.bounds.midY,
                                pointsPerUnit: min(size.width, size.height) * 0.82 / span,
                                rotationDegrees: 0,
                                fittedID: "fit"
                            )
                        }
                    }
                )
                .frame(height: 240)
                .accessibilityIdentifier("kui-sheet")
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if !session.message.isEmpty {
                            Text(session.message).foregroundStyle(SurveyColor.red).accessibilityIdentifier("kui-message")
                        }
                        Text(session.pairs.count < 3 ? "図面の点を押し、同じ番号の杭を座標簿から選びます。3点から合わせられます。" : "3点そろいました。距離を見比べてください。")
                            .font(SurveyType(16, .heavy))
                            .accessibilityIdentifier("kui-guide")
                        ForEach(namedPoints, id: \.self) { name in
                            Button("\(name) を選ぶ") {
                                if let point = point(named: name) { session.touch(point, tolerance: 1) }
                            }
                            .accessibilityIdentifier("kui-pick-\(name)")
                        }
                        ForEach(Array(session.pairs.enumerated()), id: \.offset) { index, pair in
                            Text("\(index + 1)　\(pair.label ?? "図面の点")　\(pair.entry.name)")
                                .accessibilityIdentifier("kui-pair-\(index)")
                        }
                    }
                    .padding(16)
                }
                VStack(spacing: 8) {
                    if session.spot != nil {
                        ZumenGuideButton(title: "この点の杭を選ぶ", systemImage: "mappin", identifier: "kui-choose", prominent: true) {
                            session.chooseStake()
                        }
                    }
                    if session.pairs.count >= 2 {
                        ZumenGuideButton(title: "距離を見比べる", systemImage: "ruler", identifier: "kui-compare", prominent: session.pairs.count >= 3) {
                            session.compare()
                        }
                    }
                }
                .padding(12)
            }
        }
    }

    private var choosePage: some View {
        List(field.basicPoints(), id: \.name) { entry in
            Button(entry.name) { session.pair(entry) }
                .accessibilityIdentifier("kui-stake-\(entry.name)")
        }
    }

    private var comparePage: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("縮尺は変えません。数字を見て、合わせるかどうかを決めてください。")
                        .font(SurveyType(16, .semibold))
                    if let comparison = session.comparison {
                        ForEach(Array(comparison.edges.enumerated()), id: \.offset) { _, edge in
                            Text(StakeFit.line(edge))
                                .font(SurveyType(16, .semibold))
                                .accessibilityIdentifier("kui-edge")
                        }
                        Text(String(format: "縮尺の比（参考）: %.4f", comparison.ratio))
                            .accessibilityIdentifier("kui-ratio")
                        ForEach(Array(comparison.fit.residualsMeters.enumerated()), id: \.offset) { index, value in
                            Text(String(format: "%d番のずれ（参考）: %.3fm", index + 1, value))
                        }
                        ForEach(comparison.remarks, id: \.self) { remark in
                            Text(remark).foregroundStyle(SurveyColor.amber)
                        }
                    }
                }
                .padding(20)
            }
            VStack(spacing: 8) {
                if session.pairs.count >= 3 {
                    ZumenGuideButton(title: "合わせる", systemImage: "checkmark", identifier: "kui-fit", prominent: true) {
                        session.fit()
                    }
                } else {
                    ZumenGuideButton(title: "2点で仮に重ねて見る", systemImage: "map", identifier: "kui-preview", prominent: false) {
                        session.preview()
                    }
                }
                ZumenGuideButton(title: "選び直す", systemImage: "arrow.uturn.backward", identifier: "kui-again", prominent: false) {
                    session.page = .pick
                }
            }
            .padding(12)
        }
    }

    private var donePage: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("図面を杭に合わせました。")
                .font(SurveyType(20, .heavy))
                .accessibilityIdentifier("kui-done")
            Text("図面にしか無い点は、地図で押して測設できます。座標簿へ残す時は「図面から出した位置」と付きます。")
                .font(SurveyType(16, .semibold))
            ZumenGuideButton(title: "地図で見る", systemImage: "map", identifier: "kui-map", prominent: true) {
                session.seeMap()
            }
            Spacer()
        }
        .padding(20)
    }

    private var namedPoints: [String] {
        session.document?.entities.compactMap { entity in
            if case let .text(_, string, _, _) = entity.primitive { return string }
            return nil
        } ?? []
    }

    private func point(named name: String) -> PlanarPoint? {
        session.document?.entities.compactMap { entity -> PlanarPoint? in
            if case let .text(origin, string, _, _) = entity.primitive, string == name { return origin }
            if case let .point(point) = entity.primitive { return nil }
            return nil
        }.first
    }
}

struct ZumenChildCover: View {
    @ObservedObject var session: ZumenChildSession

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(ZumenCopy.childNotice)
                        .font(SurveyType(18, .heavy))
                        .accessibilityIdentifier("zumen-child-see-notice")
                    if !session.message.isEmpty {
                        Text(session.message)
                            .foregroundStyle(SurveyColor.red)
                            .accessibilityIdentifier("zumen-child-message")
                    }
                    let held = session.pack?.zumen ?? []
                    if held.isEmpty {
                        Text("司令塔が位置を決めた図面は、まだ届いていません。")
                            .foregroundStyle(SurveyColor.muted)
                            .accessibilityIdentifier("zumen-child-none")
                    } else {
                        ForEach(held) { place in
                            Text(place.na)
                                .font(SurveyType(16, .semibold))
                                .accessibilityIdentifier("zumen-child-sheet-\(place.na)")
                        }
                        ZumenGuideButton(title: "地図で見る", systemImage: "map", identifier: "zumen-child-map", prominent: true) {
                            session.seeMap()
                        }
                    }
                    ZumenGuideButton(title: "もう一度受け取る", systemImage: "arrow.clockwise", identifier: "zumen-child-again", prominent: false) {
                        session.refresh()
                    }
                }
                .padding(20)
            }
            .background(SurveyColor.background)
            .navigationTitle("司令塔の図面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { session.close() }
                        .accessibilityIdentifier("zumen-child-close")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HelpQuestionButton(anchor: .childDrawings)
                }
            }
        }
    }
}
