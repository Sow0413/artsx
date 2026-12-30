import MapKit
import SwiftUI
import SurveyCore
import UniformTypeIdentifiers

struct ZumenAlignCover: View {
    @ObservedObject var session: ZumenAlignSession
    @ObservedObject var field: FieldModel
    @State private var pickingPoints = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                pageBody
            }
            .background(SurveyColor.background)
            .foregroundStyle(SurveyColor.text)
            .navigationTitle(session.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(session.page == .place || session.page == .done ? "閉じる" : "戻る") {
                        if session.page == .place, session.prefecture != nil {
                            session.prefecture = nil
                            session.townQuery = ""
                        } else {
                            session.back()
                        }
                    }
                    .accessibilityIdentifier("zumen-align-back")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HelpQuestionButton(anchor: .align)
                }
            }
        }
        .fileImporter(isPresented: $pickingPoints, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            if case let .success(urls) = result, let url = urls.first {
                session.addPoints(url: url)
            }
        }
    }

    @ViewBuilder
    private var pageBody: some View {
        switch session.page {
        case .idle:
            EmptyView()
        case .place:
            placePage
        case .reading:
            readingPage
        case .list:
            listPage
        case .points:
            pointsPage
        case .confirm:
            confirmPage
        case .layers:
            layersPage
        case .measure:
            measurePage
        case .check:
            checkPage
        case .field:
            fieldPage
        case .done:
            donePage
        }
    }

    private var trouble: some View {
        Group {
            if !session.message.isEmpty {
                Text(session.message)
                    .font(SurveyType(16, .heavy))
                    .foregroundStyle(SurveyColor.red)
                    .accessibilityIdentifier("zumen-align-message")
            }
        }
    }

    private var placePage: some View {
        let chosen = session.prefecture
        let names: [String] = {
            if let chosen {
                return (session.towns[chosen] ?? []).filter { session.townQuery.isEmpty || $0.contains(session.townQuery) }
            }
            return session.towns.keys.sorted().filter { session.townQuery.isEmpty || $0.contains(session.townQuery) }
        }()
        return VStack(alignment: .leading, spacing: 12) {
            Text(chosen == nil ? ZumenAlignCopy.placePrefecture : ZumenAlignCopy.placeTown(chosen!))
                .font(SurveyType(18, .heavy))
                .padding(.horizontal, 16)
                .accessibilityIdentifier("zumen-align-place-ask")
            trouble.padding(.horizontal, 16)
            TextField(chosen == nil ? "県の名前でさがす" : "市町村の名前でさがす", text: $session.townQuery)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 16)
                .accessibilityIdentifier("zumen-town-find")
            List {
                if chosen == nil, session.townQuery.isEmpty {
                    ForEach(session.nearTowns, id: \.self) { town in
                        Button("今いる所の近く　\(town)") { session.chooseTown(town) }
                            .accessibilityIdentifier("zumen-near-\(town)")
                    }
                }
                ForEach(names, id: \.self) { name in
                    Button(name) {
                        if chosen == nil { session.choosePrefecture(name) } else { session.chooseTown(chosen! + name) }
                    }
                    .accessibilityIdentifier("zumen-town-\(name)")
                }
            }
            .listStyle(.plain)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("zumen-towns")
        }
        .padding(.top, 12)
    }

    private var readingPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if session.busy {
                    Text(ZumenAlignCopy.reading)
                        .font(SurveyType(22, .heavy))
                        .accessibilityIdentifier("zumen-align-reading")
                    Text(ZumenAlignCopy.readingHint)
                        .font(SurveyType(16, .semibold))
                        .foregroundStyle(SurveyColor.muted)
                }
                trouble
                if !session.busy, !session.frames.isEmpty {
                    ZumenGuideButton(title: "結果を見る", systemImage: "list.bullet", identifier: "zumen-align-see", prominent: true) {
                        session.back()
                        session.open()
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var listPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                trouble
                group("合わせる", session.waiting.filter { $0.kiku == "合わせる" || $0.ichi == nil })
                group("確かめる", session.waiting.filter { $0.kiku == "確かめる" && $0.ichi != nil })
                group("置けた", session.ready)
                group("位置を覚えている", session.frames.filter(\.kakutei))
                group("地図に置かない", session.frames.filter { $0.skipped && !$0.scrap && !$0.kakutei })
                if session.ready.count > 1 {
                    ZumenGuideButton(title: "「置けた」\(session.ready.count)枚をまとめて使う", systemImage: "checkmark", identifier: "zumen-align-all", prominent: true) {
                        session.confirm(all: true)
                    }
                }
            }
            .padding(20)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("zumen-align-list")
    }

    private func group(_ title: String, _ frames: [ZumenFrame]) -> some View {
        Group {
            if !frames.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(title)　\(frames.count)枚")
                        .font(SurveyType(17, .heavy))
                        .accessibilityIdentifier("zumen-group-\(title)")
                    ForEach(frames) { frame in
                        Button {
                            session.pick(frame)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(frame.label(among: session.frames))
                                    .font(SurveyType(16, .heavy))
                                if !frame.kakutei, !frame.reason.isEmpty {
                                    Text(frame.reason)
                                        .font(SurveyType(14, .semibold))
                                        .foregroundStyle(SurveyColor.muted)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(SurveyColor.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("zumen-frame-\(frame.na)")
                        if frame.kakutei {
                            ZumenGuideButton(title: "現地に入る前の確認を見る", systemImage: "checkmark.seal", identifier: "zumen-look-\(frame.na)", prominent: false) {
                                session.look(frame)
                            }
                        }
                    }
                }
            }
        }
    }

    private var pointsPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let frame = session.current {
                    Text(frame.label(among: session.frames))
                        .font(SurveyType(18, .heavy))
                    if !frame.reason.isEmpty {
                        Text(frame.reason)
                            .font(SurveyType(16, .semibold))
                            .foregroundStyle(SurveyColor.amber)
                            .accessibilityIdentifier("zumen-reason")
                    }
                }
                trouble
                Text("この図面の点の座標データ（SIMA、CSV、Excel、テキスト）があれば、足すと合わせられます。")
                    .font(SurveyType(16, .semibold))
                ZumenGuideButton(title: "座標データを選ぶ", systemImage: "doc", identifier: "zumen-add-points", prominent: true) {
                    if ZumenLaunch.mock {
                        session.addMockPoints()
                    } else {
                        pickingPoints = true
                    }
                }
                ZumenGuideButton(title: ZumenAlignCopy.noPoints, systemImage: "ruler", identifier: "zumen-no-points", prominent: false) {
                    session.measure()
                }
            }
            .padding(20)
        }
    }

    private var confirmPage: some View {
        VStack(spacing: 0) {
            ZumenOverlayMap(lines: session.lines)
                .frame(maxWidth: .infinity)
                .frame(height: 240)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("zumen-align-map")
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    trouble
                    if let frame = session.current {
                        Text(frame.label(among: session.frames))
                            .font(SurveyType(18, .heavy))
                        ForEach(Array(([frame.kiku != nil ? frame.reason : ""] + frame.chui).filter { !$0.isEmpty && $0 != "確定済み" }.enumerated()), id: \.offset) { index, text in
                            Text("・\(text)")
                                .font(SurveyType(16, .semibold))
                                .foregroundStyle(SurveyColor.amber)
                                .accessibilityIdentifier("zumen-care-\(index)")
                        }
                        ForEach(frame.kakunin?.trouble ?? []) { item in
                            Text("・\(item.nani)\(item.partly): \(item.bun)")
                                .font(SurveyType(16, .semibold))
                                .foregroundStyle(SurveyColor.amber)
                                .accessibilityIdentifier("zumen-trouble")
                        }
                        ForEach(ZumenAlignRoute.facts(frame), id: \.self) { line in
                            Text(line).font(SurveyType(16, .semibold))
                        }
                    }
                    if let inside = session.inside {
                        if !inside.hidden.isEmpty {
                            ZumenGuideButton(
                                title: "非表示のレイヤー（\(inside.hidden.count)枚）",
                                systemImage: "square.stack",
                                identifier: "zumen-layers",
                                prominent: false
                            ) { session.openLayers() }
                        }
                        if !inside.left.isEmpty {
                            Text("\(inside.left.joined(separator: "、"))は出していません。")
                                .font(SurveyType(14, .semibold))
                                .foregroundStyle(SurveyColor.muted)
                        }
                    }
                    if session.asksDatum {
                        Text("この図面の測地系はどちらですか。")
                            .font(SurveyType(17, .heavy))
                            .accessibilityIdentifier("zumen-datum")
                        ZumenGuideButton(title: "世界測地系（2002年ごろから）", systemImage: "globe", identifier: "zumen-datum-世界測地系", prominent: false) {
                            session.answerDatum(ZumenAlignCopy.worldDatum)
                        }
                        ZumenGuideButton(title: "日本測地系（それより前）", systemImage: "globe", identifier: "zumen-datum-日本測地系", prominent: false) {
                            session.answerDatum(ZumenAlignCopy.oldDatum)
                        }
                        ZumenGuideButton(title: "分からない", systemImage: "questionmark", identifier: "zumen-datum-分からない", prominent: false) {
                            session.answerDatum(ZumenAlignCopy.unknownDatum)
                        }
                    } else if let datum = session.datum {
                        Text("測地系: \(datum)")
                            .font(SurveyType(16, .semibold))
                            .accessibilityIdentifier("zumen-datum-answer")
                    }
                    if let hold = session.holdReason, session.current?.kakutei != true {
                        Text(hold)
                            .font(SurveyType(15, .heavy))
                            .foregroundStyle(SurveyColor.red)
                            .accessibilityIdentifier("zumen-hold")
                    }
                    if session.current?.kakunin?.trouble.isEmpty == false {
                        TextField("例: 古い点の番号が残っているため", text: $session.reason)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("zumen-why")
                    }
                }
                .padding(16)
            }
            VStack(spacing: 8) {
                if session.current?.kakutei != true {
                    ZumenGuideButton(title: ZumenAlignCopy.useHere, systemImage: "checkmark", identifier: "zumen-use", prominent: true) {
                        session.confirm()
                    }
                    .disabled(session.holdReason != nil || session.lines == nil || session.busy)
                    .opacity(session.holdReason != nil || session.lines == nil ? 0.5 : 1)
                }
                if session.current?.kakutei == true {
                    ZumenGuideButton(title: "現地に入る前の確認を見る", systemImage: "checkmark.seal", identifier: "zumen-look", prominent: false) {
                        if let frame = session.current { session.look(frame) }
                    }
                }
                ZumenGuideButton(title: session.current?.kakutei == true ? "合わせ直す" : ZumenAlignCopy.notMatching, systemImage: "xmark", identifier: "zumen-wrong", prominent: false) {
                    session.wrong()
                }
            }
            .padding(12)
        }
    }

    private var layersPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("図面を作った人が隠しているレイヤーです。古い線のこともあります。地図に出したい物だけ押してください。")
                .font(SurveyType(16, .semibold))
                .padding(.horizontal, 16)
            List(session.inside?.hidden ?? []) { layer in
                Button {
                    session.toggleLayer(layer.na)
                } label: {
                    HStack {
                        Text(session.extraLayers.contains(layer.na) ? "出す" : "隠す")
                            .font(SurveyType(15, .heavy))
                        VStack(alignment: .leading) {
                            Text(layer.na).font(SurveyType(16, .heavy))
                            Text("図形\(layer.kazu)個・\(layer.jotai)")
                                .font(SurveyType(14, .semibold))
                                .foregroundStyle(SurveyColor.muted)
                        }
                    }
                }
                .accessibilityIdentifier("zumen-layer-\(layer.na)")
            }
            ZumenGuideButton(title: "地図で見る", systemImage: "map", identifier: "zumen-layers-done", prominent: true) {
                session.back()
            }
            .padding(12)
        }
        .padding(.top, 12)
    }

    private var measurePage: some View {
        VStack(spacing: 0) {
            drawingCanvas
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    trouble
                    if session.pairs.count < 3 {
                        Text("図面の上で、現地でも分かる点を押してください。3点以上測ります（あと\(3 - session.pairs.count)点）。")
                            .font(SurveyType(16, .heavy))
                            .accessibilityIdentifier("zumen-guide")
                    } else {
                        Text("3点そろいました。離れた点をもう1点測ると、より確かになります。")
                            .font(SurveyType(16, .heavy))
                            .accessibilityIdentifier("zumen-guide")
                    }
                    if field.navigationReading.position?.fixQuality != .rtkFix, !ZumenLaunch.mock {
                        Text(ZumenAlignCopy.needFix)
                            .font(SurveyType(15, .semibold))
                            .foregroundStyle(SurveyColor.amber)
                            .accessibilityIdentifier("zumen-no-fix")
                    }
                    ForEach(session.lines?.ten ?? [], id: \.name) { point in
                        Button("\(point.name) を選ぶ") {
                            session.touch(PlanarPoint(x: point.x, y: point.y), tolerance: 1)
                        }
                        .accessibilityIdentifier("zumen-pick-\(point.name)")
                    }
                    ForEach(Array(session.pairs.enumerated()), id: \.offset) { index, _ in
                        HStack {
                            Text("\(index + 1)点目　測りました")
                                .accessibilityIdentifier("zumen-pair-\(index)")
                            Spacer()
                            Button("消す") { session.dropPair(index) }
                        }
                    }
                }
                .padding(16)
            }
            VStack(spacing: 8) {
                ZumenGuideButton(title: "ここを測る", systemImage: "scope", identifier: "zumen-take", prominent: true) {
                    session.takeMeasure()
                }
                .disabled(session.spot == nil)
                if session.pairs.count >= 2 {
                    ZumenGuideButton(
                        title: session.pairs.count == 2 ? "2点で仮に重ねて見る" : "\(session.pairs.count)点で合わせる",
                        systemImage: "arrow.triangle.2.circlepath",
                        identifier: "zumen-fit",
                        prominent: session.pairs.count >= 3
                    ) { session.fitMeasured() }
                }
            }
            .padding(12)
        }
    }

    private var drawingCanvas: some View {
        Group {
            if let sheet = session.sheet {
                DrawingCanvasView(
                    document: sheet,
                    camera: $session.camera,
                    user: nil,
                    tone: .green,
                    accuracyText: "",
                    highlight: session.spot,
                    reachCenter: nil,
                    reachRadius: nil,
                    reachRanges: [],
                    liftsDarkInk: true,
                    onTap: { point, tolerance in session.touch(point, tolerance: tolerance) },
                    onFit: { size in
                        if session.camera.fittedID == nil {
                            let span = max(max(sheet.bounds.width, sheet.bounds.height), 1e-6)
                            let usable = CGSize(width: max(size.width - 76, 1), height: size.height)
                            let pointsPerUnit = min(usable.width, usable.height) * 0.82 / span
                            session.camera = DrawingCamera(
                                centerX: sheet.bounds.midX + 38 / max(pointsPerUnit, 1e-9),
                                centerY: sheet.bounds.midY,
                                pointsPerUnit: pointsPerUnit,
                                rotationDegrees: 0,
                                fittedID: "fit-\(session.sheetRevision)"
                            )
                        }
                    }
                )
                .id(session.sheetRevision)
            } else {
                SurveyColor.background
            }
        }
        .frame(height: 240)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("zumen-sheet")
    }

    private var checkPage: some View {
        VStack(spacing: 0) {
            ScrollView {
                checkBody
                    .padding(20)
            }
            ZumenGuideButton(title: "現地で確かめる", systemImage: "ruler", identifier: "zumen-go-field", prominent: true) {
                session.goField()
            }
            .padding(12)
        }
    }

    private var checkBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            trouble
            if let check = session.check {
                if !check.trouble.isEmpty {
                    Text(check.trouble.allSatisfy(\.ichibu) ? "一部だけ合わない物があります" : "合わない物があります")
                        .font(SurveyType(17, .heavy))
                        .foregroundStyle(SurveyColor.amber)
                        .accessibilityIdentifier("zumen-check-trouble")
                }
                if !check.matome.isEmpty {
                    Text(check.matome)
                        .font(SurveyType(18, .heavy))
                        .accessibilityIdentifier("zumen-matome")
                }
                let good = check.terashita.filter { $0.kekka != "合わない" }
                if !good.isEmpty {
                    Text("照らして合った物").font(SurveyType(17, .heavy))
                    ForEach(Array(good.enumerated()), id: \.offset) { _, item in
                        Text("・\(item.nani)\(item.oita ? "（置くのに使った物）" : ""): \(item.bun)")
                            .accessibilityIdentifier("zumen-evidence")
                    }
                }
                if !check.mada.isEmpty {
                    Text("まだ確かめていない事").font(SurveyType(17, .heavy))
                    ForEach(check.mada, id: \.self) { item in
                        Text("・\(item)").accessibilityIdentifier("zumen-mada")
                    }
                }
            }
            if let verdict = session.verdict {
                Text("現地で測った結果: \(verdict.bun)")
                    .font(SurveyType(16, .heavy))
                    .accessibilityIdentifier("zumen-verdict")
            }
            if !session.aims.isEmpty {
                Text("現地で最初に測る点").font(SurveyType(17, .heavy))
                ForEach(Array(session.aims.enumerated()), id: \.offset) { index, aim in
                    Text("\(index + 1). \(aim.ten ?? "図面のこの場所")")
                        .accessibilityIdentifier("zumen-aim-\(index)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var fieldPage: some View {
        VStack(spacing: 0) {
            drawingCanvas
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    trouble
                    Text("図面の上で、現地でも分かる点を押してください。")
                        .font(SurveyType(16, .heavy))
                        .accessibilityIdentifier("zumen-goal")
                    if session.goalEast != nil {
                        Text("測る点: \(session.goalName ?? "図面で選んだ場所")")
                            .font(SurveyType(16, .heavy))
                            .accessibilityIdentifier("zumen-goal-name")
                        if let meters = session.goalDistanceMeters {
                            Text(String(format: "この点まで %.1fm", meters))
                                .font(SurveyType(15, .semibold))
                                .accessibilityIdentifier("zumen-goal-distance")
                        }
                    }
                    Text(ZumenAlignCopy.fieldUnchanged)
                        .font(SurveyType(14, .semibold))
                        .foregroundStyle(SurveyColor.muted)
                    if field.navigationReading.position?.fixQuality != .rtkFix, !ZumenLaunch.mock {
                        Text(ZumenAlignCopy.needFix)
                            .foregroundStyle(SurveyColor.amber)
                            .accessibilityIdentifier("zumen-no-fix")
                    }
                    ForEach(Array(session.aims.enumerated()), id: \.offset) { _, aim in
                        Button("\(aim.ten ?? "図面のこの場所") を選ぶ") {
                            session.chooseAim(aim)
                        }
                        .accessibilityIdentifier("zumen-field-pick-\(aim.ten ?? "図面のこの場所")")
                    }
                    if let verdict = session.verdict {
                        Text(verdict.bun)
                            .font(SurveyType(17, .heavy))
                            .accessibilityIdentifier("zumen-verdict")
                    }
                }
                .padding(16)
            }
            ZumenGuideButton(title: "ここを測る", systemImage: "scope", identifier: "zumen-try", prominent: true) {
                session.takeFieldMeasure()
            }
            .disabled(!session.canMeasureField)
            .padding(12)
        }
    }

    private var donePage: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("この位置を覚えました（\(session.settled)枚）。")
                        .font(SurveyType(20, .heavy))
                        .accessibilityIdentifier("zumen-align-done")
                    Text("次からは、合わせ直さずに同じ位置へ出ます。")
                        .font(SurveyType(16, .semibold))
                    if !session.waiting.isEmpty {
                        Text("まだ決めていない図面が\(session.waiting.count)枚あります。")
                            .foregroundStyle(SurveyColor.amber)
                            .accessibilityIdentifier("zumen-rest")
                    }
                    checkBody
                }
                .padding(20)
            }
            VStack(spacing: 8) {
                if !session.waiting.isEmpty {
                    ZumenGuideButton(title: "残りの図面へ", systemImage: "list.bullet", identifier: "zumen-to-rest", prominent: false) {
                        session.page = .list
                    }
                }
                ZumenGuideButton(title: "現地で確かめる", systemImage: "ruler", identifier: "zumen-go-field", prominent: false) {
                    session.goField()
                }
                ZumenGuideButton(title: "地図へ", systemImage: "map", identifier: "zumen-to-map", prominent: true) {
                    session.goMap()
                }
            }
            .padding(12)
        }
    }
}

extension ZumenEvidence: Identifiable {
    public var id: String { nani + bun }
}

private struct ZumenOverlayMap: UIViewRepresentable {
    var lines: ZumenLines?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.isRotateEnabled = false
        map.pointOfInterestFilter = .excludingAll
        map.delegate = context.coordinator
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)
        guard let lines else { return }
        var coords: [CLLocationCoordinate2D] = []
        for row in lines.sen where row.count >= 4 {
            var pair = [
                CLLocationCoordinate2D(latitude: row[1], longitude: row[0]),
                CLLocationCoordinate2D(latitude: row[3], longitude: row[2]),
            ]
            coords.append(contentsOf: pair)
            map.addOverlay(MKPolyline(coordinates: &pair, count: pair.count))
        }
        for row in lines.en where row.count >= 3 {
            let circle = MKCircle(center: CLLocationCoordinate2D(latitude: row[1], longitude: row[0]), radius: row[2])
            map.addOverlay(circle)
            coords.append(circle.coordinate)
        }
        for point in lines.ten {
            let pin = MKPointAnnotation()
            pin.coordinate = CLLocationCoordinate2D(latitude: point.y, longitude: point.x)
            pin.title = point.name
            map.addAnnotation(pin)
            coords.append(pin.coordinate)
            let arm = 0.00002
            var cross = [
                CLLocationCoordinate2D(latitude: point.y, longitude: point.x - arm),
                CLLocationCoordinate2D(latitude: point.y, longitude: point.x + arm),
            ]
            map.addOverlay(MKPolyline(coordinates: &cross, count: cross.count))
            var upright = [
                CLLocationCoordinate2D(latitude: point.y - arm, longitude: point.x),
                CLLocationCoordinate2D(latitude: point.y + arm, longitude: point.x),
            ]
            map.addOverlay(MKPolyline(coordinates: &upright, count: upright.count))
        }
        if let first = coords.first {
            var rect = MKMapRect(origin: MKMapPoint(first), size: MKMapSize(width: 1, height: 1))
            for coord in coords.dropFirst() {
                let point = MKMapPoint(coord)
                rect = rect.union(MKMapRect(origin: point, size: MKMapSize(width: 1, height: 1)))
            }
            map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 24, left: 24, bottom: 24, right: 24), animated: false)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let circle = overlay as? MKCircle {
                let renderer = MKCircleRenderer(circle: circle)
                renderer.strokeColor = UIColor(red: 1, green: 0.72, blue: 0.12, alpha: 1)
                renderer.fillColor = UIColor(red: 1, green: 0.72, blue: 0.12, alpha: 0.18)
                renderer.lineWidth = 3
                return renderer
            }
            guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: line)
            renderer.strokeColor = UIColor(red: 1, green: 0.72, blue: 0.12, alpha: 1)
            renderer.lineWidth = 4
            return renderer
        }
    }
}
