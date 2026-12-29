#if canImport(ArtsAdvance)
import SwiftUI
import SurveyCore
import ArtsAdvance
import UniformTypeIdentifiers

/// iPhone でスナップショットのファイルを開き、確かめてから見る。取り込みは任意。
struct SnapshotReceiveView: View {
    @ObservedObject var field: FieldModel
    var incomingURL: URL?
    var onClose: () -> Void

    @State private var picking = false
    @State private var snapshot: SurveySnapshot?
    @State private var record: ReceivedSnapshot?
    @State private var history: [ReceivedSnapshot] = []
    @State private var reason: String?
    @State private var notice: String?
    @State private var duplicate = false

    private var archive: SnapshotArchive {
        SnapshotArchive(directory: SnapshotArchive.folder(in: field.siteDirectory))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("iPad から渡された測量データの写しを開きます。形式の版、現場、座標系、SHA256 が合わないファイルは取り込みません。")
                        .font(SurveyType(15, .semibold))
                        .foregroundStyle(SurveyColor.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("ファイルを開く") { picking = true }
                        .font(SurveyType(18, .heavy))
                        .accessibilityIdentifier("snapshot-receive-open")
                    if let reason {
                        Text(reason)
                            .font(SurveyType(16, .heavy))
                            .foregroundStyle(SurveyColor.amber)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("snapshot-receive-reason")
                    }
                    if duplicate {
                        Text("同じスナップショットはすでに受け取っています。記録は増やしていません。")
                            .font(SurveyType(15, .semibold))
                            .accessibilityIdentifier("snapshot-receive-duplicate")
                    }
                    if let snapshot {
                        receivedBody(snapshot)
                    }
                    if !history.isEmpty {
                        Text("受け取った写し")
                            .font(SurveyType(18, .heavy))
                            .padding(.top, 8)
                        ForEach(history) { row in
                            Button {
                                openRecord(row)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("受け取り \(row.receivedAt)")
                                        .font(SurveyType(15, .heavy))
                                    Text("作成 \(row.createdAt) · 現場 \(row.siteID)")
                                        .font(SurveyType(13, .semibold))
                                        .foregroundStyle(SurveyColor.muted)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("snapshot-receive-row-\(row.receivedAt)")
                        }
                    }
                    if let notice {
                        Text(notice)
                            .font(SurveyType(15, .semibold))
                            .foregroundStyle(SurveyColor.muted)
                            .accessibilityIdentifier("snapshot-receive-notice")
                    }
                }
                .padding(20)
            }
            .background(SurveyColor.background)
            .navigationTitle("スナップショット")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる", action: onClose)
                }
            }
            .accessibilityIdentifier("snapshot-receive")
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: snapshotTypes) { result in
            switch result {
            case .success(let url):
                openFile(url)
            case .failure:
                reason = "ファイルを開けませんでした"
                snapshot = nil
            }
        }
        .onAppear {
            history = archive.loadIndex()
            if SnapshotReceiveLaunch.requested {
                openPreview()
            } else if let incomingURL {
                openFile(incomingURL)
            }
        }
        .onChange(of: incomingURL) { _, url in
            if let url { openFile(url) }
        }
    }

    @ViewBuilder
    private func receivedBody(_ snapshot: SurveySnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("受け取った内容")
                .font(SurveyType(18, .heavy))
            Text(snapshot.summaryText)
                .font(SurveyType(15, .semibold))
                .accessibilityIdentifier("snapshot-receive-summary")
            Text("現場 \(snapshot.siteID) · \(snapshot.crs)")
                .font(SurveyType(14, .semibold))
            Text("作成 \(snapshot.createdAt)")
                .font(SurveyType(14, .semibold))
            if let record {
                Text("受け取り \(record.receivedAt)")
                    .font(SurveyType(14, .semibold))
                    .accessibilityIdentifier("snapshot-receive-at")
            }
            Text("計画点")
                .font(SurveyType(16, .heavy))
                .padding(.top, 4)
            ForEach(snapshot.plan) { point in
                Text(planLine(point))
                    .font(SurveyType(14, .semibold))
            }
            if !snapshot.assignment.isEmpty {
                Text("割り振り（保存済み）")
                    .font(SurveyType(16, .heavy))
                    .padding(.top, 4)
                ForEach(snapshot.assignment, id: \.point) { row in
                    Text("\(row.point) → \(row.rover)")
                        .font(SurveyType(14, .semibold))
                }
            }
            if !snapshot.controlPoints.isEmpty {
                Text("基準点")
                    .font(SurveyType(16, .heavy))
                    .padding(.top, 4)
                ForEach(snapshot.controlPoints) { point in
                    Text("\(point.name) · \(point.kind)")
                        .font(SurveyType(14, .semibold))
                }
            }
            Button("座標簿へ入れる") { importPlan(snapshot) }
                .font(SurveyType(18, .heavy))
                .accessibilityIdentifier("snapshot-import")
            Text("同じ名前の点は上書きしません。")
                .font(SurveyType(13, .semibold))
                .foregroundStyle(SurveyColor.muted)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("snapshot-receive-body")
    }

    private func planLine(_ point: PlannedPoint) -> String {
        let x = point.northing.map { String(format: "%.3f", $0) } ?? "—"
        let y = point.easting.map { String(format: "%.3f", $0) } ?? "—"
        return "\(point.name)  X \(x)  Y \(y)"
    }

    private func openPreview() {
        do {
            let data = try SnapshotReceiveLaunch.fixtureData()
            openData(data)
        } catch {
            reason = "見本のスナップショットを作れませんでした"
        }
    }

    private func openFile(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            reason = "ファイルを読めませんでした"
            snapshot = nil
            return
        }
        openData(data)
    }

    private func openData(_ data: Data) {
        reason = nil
        notice = nil
        duplicate = false
        let expecting = archive.loadContext()
        do {
            switch try archive.receive(data, expecting: expecting, at: Date()) {
            case .rejected(let reject):
                reason = reject.reason
                snapshot = nil
                record = nil
            case .duplicate(let existing):
                duplicate = true
                record = existing
                snapshot = archive.snapshot(for: existing)
            case .stored(let stored):
                record = stored
                snapshot = archive.snapshot(for: stored)
            }
            history = archive.loadIndex()
        } catch {
            reason = "スナップショットを残せませんでした"
            snapshot = nil
        }
    }

    private func openRecord(_ row: ReceivedSnapshot) {
        reason = nil
        duplicate = false
        record = row
        snapshot = archive.snapshot(for: row)
        if snapshot == nil {
            reason = "残してある写しを読めませんでした"
        }
    }

    private func importPlan(_ snapshot: SurveySnapshot) {
        let existing = field.basicPoints() + field.journal.bookEntries()
        let prepared = SnapshotBookImport.candidates(
            from: snapshot,
            existing: existing,
            recordedAt: Date()
        )
        var skipped = prepared.skippedNames
        var added = 0
        for entry in prepared.added {
            do {
                try field.journal.upsertBook(entry)
                if let project = field.drawing.project {
                    try ProjectStore.saveCoordinate(entry, projectName: project.name, at: field.drawing.projectsRoot)
                }
                added += 1
            } catch {
                notice = "座標簿へ入れられませんでした"
                return
            }
        }
        field.reloadProjectMarks()
        if let record {
            try? archive.markImported(record.id, added: added, skipped: skipped)
            history = archive.loadIndex()
        }
        if added == 0 {
            notice = skipped.isEmpty ? "新しく入れた点はありません" : "新しく入れた点はありません。同じ点のため入れなかった点: \(skipped.joined(separator: "、"))"
        } else if skipped.isEmpty {
            notice = "座標簿へ \(added) 点入れました"
        } else {
            notice = "座標簿へ \(added) 点入れました。同じ点のため入れなかった点: \(skipped.joined(separator: "、"))"
        }
    }

    private var snapshotTypes: [UTType] {
        var types: [UTType] = [.json, .data]
        if let custom = UTType(filenameExtension: SurveySnapshotFormat.fileExtension) {
            types.insert(custom, at: 0)
        }
        if let exported = UTType(SurveySnapshotFormat.typeIdentifier) {
            types.insert(exported, at: 0)
        }
        return types
    }
}

enum SnapshotReceiveLaunch {
    static var requested: Bool {
        ProcessInfo.processInfo.arguments.contains("-snapshotReceivePreview")
    }

    static func fixtureData() throws -> Data {
        let snap = try SurveySnapshotCodec.make(
            siteID: "PREVIEW",
            siteNo: "000000",
            crs: "JGD2011/9",
            createdAt: Date(timeIntervalSince1970: 1_767_000_000),
            createdBy: "preview-pad",
            assignVersion: 3,
            pack: nil,
            plan: [
                PlannedPoint(name: "P1", northing: 20, easting: 24),
                PlannedPoint(name: "P2", northing: 48, easting: 36),
            ],
            observations: [
                ObservedMark(name: "P1", workID: "preview", solution: .fix, northing: 20.01, easting: 24.02,
                             recordedAt: Date(timeIntervalSince1970: 1_767_000_000)),
            ],
            reviews: SnapshotReviews(),
            savedAssignment: ["P1": "R01", "P2": "R01"],
            pointNames: ["P1": "P1", "P2": "P2"],
            controlPoints: [],
            corrections: CorrectionStore()
        )
        return try SurveySnapshotCodec.encode(snap)
    }
}
#endif
