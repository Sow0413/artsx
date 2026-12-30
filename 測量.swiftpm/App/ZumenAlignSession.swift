import Foundation
import MapKit
import SurveyCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

enum ZumenAlignLaunch {
    static var needPoints: Bool { ZumenLaunch.arguments.contains("-zumenAlignNeedPoints") }
    static var twoSheets: Bool { ZumenLaunch.arguments.contains("-zumenAlignTwoSheets") }
    static var slowRead: Bool { ZumenLaunch.arguments.contains("-zumenAlignSlowRead") }
}

@MainActor
final class ZumenAlignSession: ObservableObject {
    enum Page: Equatable {
        case idle
        case place
        case reading
        case list
        case points
        case confirm
        case layers
        case measure
        case check
        case field
        case done
    }

    @Published var page: Page = .idle
    @Published var towns: [String: [String]] = [:]
    @Published var nearTowns: [String] = []
    @Published var prefecture: String?
    @Published var townQuery = ""
    @Published var frames: [ZumenFrame] = []
    @Published var insides: [String: ZumenInside] = [:]
    @Published var current: ZumenFrame?
    @Published var lines: ZumenLines?
    @Published var sheet: DrawingDocument?
    @Published var message = ""
    @Published var busy = false
    @Published var datum: String?
    @Published var reason = ""
    @Published var extraLayers: Set<String> = []
    @Published var pairs: [[Double]] = []
    @Published var spot: PlanarPoint?
    @Published var check: ZumenCheck?
    @Published var aims: [ZumenAim] = []
    @Published var verdict: ZumenVerdict?
    @Published var fieldPairs: [[Double]] = []
    @Published var subject: ZumenPlace?
    @Published var goalEast: Double?
    @Published var goalNorth: Double?
    @Published var goalName: String?
    @Published var settled = 0
    @Published var pack: ZumenPack?
    @Published var camera = DrawingCamera()
    @Published var sheetRevision = 0

    private weak var field: FieldModel?
    private var account: ArtsAccount?
    private var businessSiteID: String?
    private var commanderHint = false
    private var site = ""
    private var includeSurveyor = false
    private var draft = ZumenAlignDraft()
    private var work: Task<Void, Never>?
    private var confirmedOnce = false
    private var fieldOrigin: Page = .done
    private var checkOrigin: Page = .done
    private var refetching = false
    private var fieldPairsByIchi: [Int: [[Double]]] = [:]

    var isOpen: Bool { page != .idle }

    var title: String {
        switch page {
        case .idle: return ""
        case .place: return "場所を選ぶ"
        case .reading: return "読み取り中"
        case .list: return "図面の一覧"
        case .points: return "座標データを足す"
        case .confirm: return "重ねて確かめる"
        case .layers: return "非表示のレイヤー"
        case .measure: return "現地で測る"
        case .check: return "現地に入る前の確認"
        case .field: return "現地で確かめる"
        case .done: return "できました"
        }
    }

    var waiting: [ZumenFrame] { ZumenAlignRoute.waiting(frames) }
    var ready: [ZumenFrame] { ZumenAlignRoute.ready(frames) }
    var inside: ZumenInside? { current.flatMap { insides[String($0.zumen)] } }
    var asksDatum: Bool { datum == nil && current.map(ZumenAlignRoute.needsDatum) == true }
    var holdReason: String? {
        guard let current else { return "図面を選んでください" }
        return ZumenAlignRoute.holdReason(frame: current, datum: datum, reason: reason)
    }

    func attach(field: FieldModel, account: ArtsAccount, businessSiteID: String?, commanderHint: Bool) {
        self.field = field
        self.account = account
        self.businessSiteID = businessSiteID
        self.commanderHint = commanderHint
        reloadLocal()
    }

    func reloadLocal() {
        guard let field, let project = field.drawing.project else { return }
        draft = ZumenAlignStore.loadDraft(projectName: project.name, at: field.drawing.projectsRoot)
        datum = draft.sokuchi
        pack = ZumenAlignStore.loadPack(projectName: project.name, at: field.drawing.projectsRoot)
        field.applyZumenOverlay(ZumenAlignStore.overlayPaths(projectName: project.name, at: field.drawing.projectsRoot))
        if !refetching, pack?.zumen.contains(where: { !$0.hasTransform }) == true {
            refetching = true
            work = Task {
                await refetchPackWithoutHan()
                refetching = false
            }
        }
    }

    func open() {
        message = ""
        reloadLocal()
        if draft.shichouson == nil {
            page = .place
            loadTowns()
        } else {
            read()
        }
    }

    func close() {
        work?.cancel()
        page = .idle
        busy = false
        message = ""
        prefecture = nil
        townQuery = ""
    }

    func back() {
        message = ""
        switch page {
        case .layers:
            page = .confirm
            reloadLines()
        case .measure, .points:
            page = frames.count > 1 || waiting.count != 1 ? .list : .confirm
            if current?.ichi == nil { page = waiting.count > 1 ? .list : .points }
        case .field:
            page = fieldOrigin
            work = Task { await loadCheck() }
        case .check:
            page = checkOrigin
        case .confirm:
            page = waiting.count > 1 || frames.count > 1 ? .list : .idle
            if page == .idle { close() }
        case .list, .reading, .place, .done:
            close()
        case .idle:
            break
        }
    }

    func choosePrefecture(_ name: String) {
        prefecture = name
        townQuery = ""
    }

    func chooseTown(_ town: String) {
        draft.shichouson = town
        saveDraft()
        read()
    }

    func changePlace() {
        page = .place
        loadTowns()
    }

    func pick(_ frame: ZumenFrame) {
        current = frame
        reason = ""
        extraLayers = []
        if frame.ichi == nil {
            page = .points
        } else {
            openConfirm(frame)
        }
    }

    func wrong() {
        page = .points
    }

    func measure() {
        guard let current else { return }
        page = .measure
        sheet = nil
        lines = nil
        spot = nil
        pairs = draft.hakatta[current.key] ?? []
        camera = DrawingCamera()
        sheetRevision += 1
        work = Task { await loadSheet(current) }
    }

    func addMockPoints() {
        work = Task { await sendPoints(name: "試験座標.csv", data: ZumenMockHTTP.fixtureCSV) }
    }

    func addPoints(url: URL) {
        work = Task {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                message = "ファイルを開けませんでした。"
                return
            }
            await sendPoints(name: url.lastPathComponent, data: data)
        }
    }

    func answerDatum(_ value: String) {
        datum = value
        draft.sokuchi = value
        saveDraft()
    }

    func forgetDatum() {
        datum = nil
        draft.sokuchi = nil
        saveDraft()
    }

    func openLayers() {
        page = .layers
    }

    func toggleLayer(_ name: String) {
        if extraLayers.contains(name) { extraLayers.remove(name) } else { extraLayers.insert(name) }
    }

    func confirm(all: Bool = false) {
        work = Task { await settle(all: all) }
    }

    func lookCheck() {
        page = .check
        work = Task { await loadCheck() }
    }

    func look(_ frame: ZumenFrame) {
        guard frame.kakutei, let ichi = frame.ichi else { return }
        current = frame
        checkOrigin = .list
        page = .check
        subject = nil
        check = nil
        aims = []
        work = Task {
            await ensureSubject(ichi: ichi)
            await loadCheck()
        }
    }

    func goField() {
        if page == .done || page == .check { fieldOrigin = page }
        page = .field
        sheet = nil
        lines = nil
        spot = nil
        verdict = nil
        camera = DrawingCamera()
        sheetRevision += 1
        work = Task { await loadFieldPlan() }
    }

    func touch(_ point: PlanarPoint, tolerance: Double) {
        guard let sheet else { return }
        if page == .field {
            guard let hit = ZumenAlignSnap.hit(in: sheet, at: point, tolerance: tolerance) else {
                message = ZumenAlignSnap.miss
                return
            }
            let target = ZumenFieldTarget.ground(fromHit: hit)
            message = ""
            goalEast = target.east
            goalNorth = target.north
            goalName = aims.first { hypot($0.east - target.east, $0.north - target.north) < 0.005 }?.ten
            spot = ZumenFieldTarget.highlight(east: target.east, north: target.north)
            return
        }
        guard let hit = ZumenAlignSnap.hit(in: sheet, at: point, tolerance: tolerance) else {
            message = ZumenAlignSnap.miss
            return
        }
        message = ""
        spot = hit
    }

    func chooseAim(_ aim: ZumenAim) {
        goalEast = aim.east
        goalNorth = aim.north
        goalName = aim.ten
        spot = ZumenFieldTarget.highlight(east: aim.east, north: aim.north)
        message = ""
    }

    var goalDistanceMeters: Double? {
        guard page == .field, let east = goalEast, let north = goalNorth else { return nil }
        guard let sample = currentSample(zone: subject?.kei) else { return nil }
        return hypot(sample.east - east, sample.north - north)
    }

    var canMeasureField: Bool {
        subject?.hasTransform == true && goalEast != nil && goalNorth != nil
    }

    func takeMeasure() {
        guard let spot else { return }
        guard let sample = currentSample() else {
            message = ZumenAlignCopy.needFix
            return
        }
        pairs.append([spot.x, spot.y, sample.east, sample.north])
        if let current {
            draft.hakatta[current.key] = pairs
            saveDraft()
        }
        self.spot = nil
        message = ""
    }

    func dropPair(_ index: Int) {
        guard pairs.indices.contains(index) else { return }
        pairs.remove(at: index)
        if let current {
            draft.hakatta[current.key] = pairs
            saveDraft()
        }
    }

    func fitMeasured() {
        work = Task { await sendMeasured() }
    }

    func takeFieldMeasure() {
        guard let place = subject, place.hasTransform, let east = goalEast, let north = goalNorth else {
            message = "測る点を選んでください。"
            return
        }
        guard let sample = currentSample(zone: place.kei) else {
            message = ZumenAlignCopy.needFix
            return
        }
        guard let pair = ZumenFieldCheck.pair(place: place, east: east, north: north, measuredEast: sample.east, measuredNorth: sample.north) else {
            message = "この図面の位置の式がありません。"
            return
        }
        var kept = (fieldPairsByIchi[place.ichi] ?? []).filter { row in
            guard row.count >= 2, let ground = place.ground(x: row[0], y: row[1]) else { return true }
            return hypot(ground.x - east, ground.y - north) >= 0.001
        }
        kept.append(pair)
        fieldPairsByIchi[place.ichi] = kept
        fieldPairs = kept
        selectNextAim()
        work = Task { await sendTrial() }
    }

    func goMap() {
        close()
        field?.tab = .map
        field?.showDrawing = true
        reloadLocal()
    }

    private func loadTowns() {
        work = Task {
            if ZumenLaunch.mock {
                towns = ["愛知県": ["名古屋市中区", "豊田市"], "沖縄県": ["那覇市"]]
                nearTowns = ["愛知県名古屋市中区"]
                return
            }
            guard let client = await preparedClient() else { return }
            switch await client.towns(includeSurveyor: includeSurveyor) {
            case let .success(list):
                towns = list
                if let position = field?.navigationReading.position {
                    nearTowns = await client.nearTowns(
                        latitude: position.latitudeDegrees,
                        longitude: position.longitudeDegrees,
                        includeSurveyor: includeSurveyor
                    )
                }
            case let .failure(failure):
                message = failure.reason
            }
        }
    }

    private func read() {
        guard let town = draft.shichouson else {
            page = .place
            loadTowns()
            return
        }
        page = .reading
        busy = true
        message = ""
        work = Task {
            if ZumenLaunch.mock {
                if ZumenAlignLaunch.slowRead {
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                } else {
                    try? await Task.sleep(nanoseconds: 120_000_000)
                }
                applyMockFrames()
                busy = false
                advanceAfterRead()
                return
            }
            guard let client = await preparedClient() else {
                busy = false
                return
            }
            switch await client.align(site: site, town: town, includeSurveyor: includeSurveyor) {
            case let .success(found):
                frames = found.waku
                insides = found.zumen
                busy = false
                advanceAfterRead()
            case let .failure(failure):
                busy = false
                message = failure.reason
            }
        }
    }

    private func advanceAfterRead() {
        if let only = ZumenAlignRoute.afterRead(frames, fresh: true) {
            pick(only)
        } else {
            page = .list
        }
    }

    private func openConfirm(_ frame: ZumenFrame) {
        current = frame
        lines = nil
        page = .confirm
        reloadLines()
    }

    private func reloadLines() {
        guard let ichi = current?.ichi else { return }
        work = Task {
            if ZumenLaunch.mock {
                lines = ZumenAlignParse.lines(ZumenMockHTTP.senBody)
                return
            }
            guard let client = await preparedClient() else { return }
            switch await client.lines(site: site, ichi: ichi, layers: Array(extraLayers), includeSurveyor: includeSurveyor) {
            case let .success(found):
                lines = found.0
            case let .failure(failure):
                message = failure.reason
            }
        }
    }

    private func loadSheet(_ frame: ZumenFrame) async {
        if ZumenLaunch.mock {
            sheet = ZumenAlignDraw.document(ZumenAlignParse.lines(ZumenMockHTTP.zuBody)!)
            lines = ZumenAlignParse.lines(ZumenMockHTTP.zuBody)
            camera = DrawingCamera()
            sheetRevision += 1
            return
        }
        guard let client = await preparedClient(), let waku = frame.waku else { return }
        switch await client.sheet(site: site, zumen: frame.zumen, waku: waku, includeSurveyor: includeSurveyor) {
        case let .success(found):
            lines = found
            sheet = ZumenAlignDraw.document(found)
            camera = DrawingCamera()
            sheetRevision += 1
        case let .failure(failure):
            message = failure.reason
        }
    }

    private func sendPoints(name: String, data: Data) async {
        busy = true
        message = ""
        if ZumenLaunch.mock {
            confirmedOnce = true
            applyMockFrames(placed: true)
            busy = false
            advanceAfterRead()
            return
        }
        guard let client = await preparedClient() else {
            busy = false
            return
        }
        let file = ZumenFile(name: name, kind: .coordinate, byteCount: data.count)
        switch await client.put(site: site, file: file, data: data, includeSurveyor: includeSurveyor) {
        case .success:
            busy = false
            read()
        case let .failure(failure):
            busy = false
            message = failure.reason
        }
    }

    private func sendMeasured() async {
        guard let current else { return }
        guard pairs.count >= 2 else { return }
        busy = true
        if ZumenLaunch.mock {
            var frame = current
            frame.ichi = 9
            frame.ima = 9
            frame.houhou = ZumenAlignCopy.measured
            frame.tsukatta = pairs.count
            frame.kiku = pairs.count >= 3 ? nil : "確かめる"
            self.current = frame
            frames = frames.map { $0.key == frame.key ? frame : $0 }
            busy = false
            openConfirm(frame)
            return
        }
        guard let client = await preparedClient() else {
            busy = false
            return
        }
        let kei = current.kei ?? field?.drawing.zone ?? 7
        switch await client.measured(site: site, zumen: current.zumen, waku: current.waku, kei: kei, pairs: pairs, includeSurveyor: includeSurveyor) {
        case let .success(fit):
            var frame = current
            frame.ichi = fit.ichi
            frame.ima = fit.ima
            frame.houhou = ZumenAlignCopy.measured
            frame.tsukatta = pairs.count
            frame.chui = fit.chui
            frame.mikomiZureM = fit.mikomiZureM
            frame.kakunin = nil
            self.current = frame
            busy = false
            if frame.tsukatta >= 2 { openConfirm(frame) }
        case let .failure(failure):
            busy = false
            message = failure.reason
        }
    }

    private func settle(all: Bool) async {
        let targets = all ? ready : [current].compactMap { $0 }
        if targets.isEmpty { return }
        if all {
            if ready.contains(where: ZumenAlignRoute.needsDatum), datum == nil { return }
            if datum == ZumenAlignCopy.oldDatum || datum == ZumenAlignCopy.unknownDatum { return }
        } else if holdReason != nil {
            return
        }
        busy = true
        message = ""
        subject = nil
        check = nil
        aims = []
        if ZumenLaunch.mock {
            for frame in targets {
                frames = frames.map { item in
                    var next = item
                    if next.key == frame.key {
                        next.kakutei = true
                        next.ichi = 7
                        next.ima = 7
                    }
                    return next
                }
                draft.hakatta[frame.key] = nil
            }
            saveDraft()
            pairs = []
            settled = targets.count
            pack = ZumenAlignParse.pack(ZumenMockHTTP.packBody)
            if let key = targets.first?.key {
                current = frames.first { $0.key == key }
            }
            subject = pack?.zumen.first { $0.ichi == current?.ichi }
            persistMockOverlay()
            busy = false
            page = .done
            checkOrigin = .done
            await loadCheck()
            return
        }
        guard let client = await preparedClient() else {
            busy = false
            return
        }
        var count = 0
        for frame in targets {
            guard let ichi = frame.ichi else { continue }
            switch await client.confirm(
                site: site,
                ichi: ichi,
                seen: frame.ima,
                datum: ZumenAlignCopy.worldDatum,
                layers: Array(extraLayers),
                reason: all ? "" : reason.trimmingCharacters(in: .whitespacesAndNewlines),
                includeSurveyor: includeSurveyor
            ) {
            case let .success(ima):
                count += 1
                frames = frames.map { item in
                    var next = item
                    if next.key == frame.key {
                        next.kakutei = true
                        next.ima = ima
                        next.ichi = ima ?? next.ichi
                        next.kiku = nil
                    }
                    return next
                }
                draft.hakatta[frame.key] = nil
                saveDraft()
            case let .failure(failure):
                busy = false
                message = failure.reason
                if count > 0 { await refreshPack(client: client) }
                return
            }
        }
        settled = count
        pairs = []
        await refreshPack(client: client)
        if let key = targets.first?.key {
            current = frames.first { $0.key == key } ?? current
        }
        subject = pack?.zumen.first { $0.ichi == current?.ichi }
        busy = false
        page = .done
        checkOrigin = .done
        await loadCheck()
    }

    private func refreshPack(client: ZumenClient) async {
        await storePack(client: client, held: pack?.han)
    }

    private func refetchPackWithoutHan() async {
        guard let client = await preparedClient() else { return }
        await storePack(client: client, held: nil)
    }

    private func storePack(client: ZumenClient, held: String?) async {
        switch await client.packBody(site: site, held: held, includeSurveyor: includeSurveyor) {
        case let .success(found):
            let fresh = found.0
            if fresh.kawariNashi { break }
            pack = fresh
            if let field, let project = field.drawing.project {
                try? ZumenAlignStore.savePack(found.1, projectName: project.name, at: field.drawing.projectsRoot)
            }
            for place in fresh.zumen {
                if case let .success(found) = await client.lines(site: site, ichi: place.ichi, layers: [], includeSurveyor: includeSurveyor),
                   let field, let project = field.drawing.project {
                    try? ZumenAlignStore.saveLines(found.1, ichi: place.ichi, projectName: project.name, at: field.drawing.projectsRoot)
                }
            }
            reloadLocal()
        case let .failure(failure):
            message = failure.reason
        }
    }

    private func persistMockOverlay() {
        guard let field, let project = field.drawing.project else { return }
        try? ZumenAlignStore.savePack(ZumenMockHTTP.packBody, projectName: project.name, at: field.drawing.projectsRoot)
        try? ZumenAlignStore.saveLines(ZumenMockHTTP.senBody, ichi: 7, projectName: project.name, at: field.drawing.projectsRoot)
        reloadLocal()
    }

    private func loadCheck() async {
        let ichi = subject?.ichi ?? current?.ichi
        guard let ichi else { return }
        await ensureSubject(ichi: ichi)
        if ZumenLaunch.mock {
            check = ZumenAlignParse.checkReply(ZumenMockHTTP.checkBody)?.0
            aims = check?.sokuru ?? []
            return
        }
        guard let client = await preparedClient() else { return }
        switch await client.check(site: site, ichi: ichi, includeSurveyor: includeSurveyor) {
        case let .success(found):
            check = found.0
            aims = found.0.sokuru
            if let position = field?.navigationReading.position {
                let near = await client.aims(
                    site: site,
                    ichi: ichi,
                    latitude: position.latitudeDegrees,
                    longitude: position.longitudeDegrees,
                    includeSurveyor: includeSurveyor
                )
                if !near.isEmpty { aims = near }
            }
        case let .failure(failure):
            message = failure.reason
        }
    }

    private func loadFieldPlan() async {
        await loadCheck()
        fieldPairs = subject.map { fieldPairsByIchi[$0.ichi] ?? [] } ?? []
        selectNextAim()
        if let ichi = subject?.ichi ?? current?.ichi {
            if ZumenLaunch.mock {
                sheet = try? DXFParser.parse(ZumenMockHTTP.oitaDXF)
                camera = DrawingCamera()
                sheetRevision += 1
                return
            }
            guard let client = await preparedClient() else { return }
            if case let .success(data) = await client.placedCopy(site: site, ichi: ichi, includeSurveyor: includeSurveyor),
               let document = try? DXFParser.parse(data) {
                sheet = document
                camera = DrawingCamera()
                sheetRevision += 1
            }
        }
    }

    private func sendTrial() async {
        guard let place = subject else { return }
        if ZumenLaunch.mock {
            verdict = ZumenFieldCheck.compare(place: place, kumi: fieldPairs)
            return
        }
        guard let client = await preparedClient() else { return }
        switch await client.tried(site: site, ichi: place.ichi, pairs: fieldPairs, includeSurveyor: includeSurveyor) {
        case let .success(found):
            verdict = found
        case let .failure(failure):
            message = failure.reason
        }
    }

    private func applyMockFrames(placed: Bool = false) {
        let unplaced = ZumenAlignLaunch.needPoints && !placed && !confirmedOnce
        let first = ZumenFrame(
            zumen: 1,
            na: "試験図面.dxf",
            waku: "全体",
            shurui: "平面図",
            kiku: unplaced ? "合わせる" : nil,
            riyuu: unplaced ? "国家座標でも、座標データの点番号でも置けません" : "",
            kei: 7,
            ichi: unplaced ? nil : 5,
            ima: unplaced ? nil : 5,
            houhou: unplaced ? nil : "図面の座標",
            tsukatta: unplaced ? 0 : 4,
            saidaiZureMm: unplaced ? nil : 3,
            chui: unplaced ? [] : ["測地系は人が決めます"],
            kakunin: unplaced ? nil : ZumenAlignParse.checkReply(ZumenMockHTTP.checkBody)?.0
        )
        if ZumenAlignLaunch.twoSheets {
            let second = ZumenFrame(zumen: 2, na: "縦断.dxf", waku: "全体", shurui: "平面図", kiku: "合わせる", riyuu: "置けません", kei: 7)
            frames = [first, second]
        } else {
            frames = [first]
        }
        insides = ["1": ZumenInside(sou: [ZumenLayer(na: "0", kazu: 4), ZumenLayer(na: "旧線", jotai: "非表示", kazu: 2)], kijunWariai: 0.8)]
    }

    private func ensureSubject(ichi: Int) async {
        if pack?.zumen.contains(where: { $0.ichi == ichi && $0.hasTransform }) != true {
            if ZumenLaunch.mock {
                pack = ZumenAlignParse.pack(ZumenMockHTTP.packBody)
            } else if let client = await preparedClient() {
                await storePack(client: client, held: nil)
            }
        }
        subject = pack?.zumen.first { $0.ichi == ichi }
    }

    private func selectNextAim() {
        guard let place = subject else {
            goalEast = nil
            goalNorth = nil
            goalName = nil
            spot = nil
            return
        }
        let done = fieldPairsByIchi[place.ichi] ?? []
        let here = currentSample(zone: place.kei)
        let next = aims.filter { aim in
            done.allSatisfy { row in
                guard row.count >= 2, let ground = place.ground(x: row[0], y: row[1]) else { return true }
                return hypot(ground.x - aim.east, ground.y - aim.north) >= 0.01
            }
        }.min { left, right in
            guard let here else { return false }
            return hypot(left.east - here.east, left.north - here.north) < hypot(right.east - here.east, right.north - here.north)
        }
        goalEast = next?.east
        goalNorth = next?.north
        goalName = next?.ten
        if let next {
            spot = ZumenFieldTarget.highlight(east: next.east, north: next.north)
        } else {
            spot = nil
        }
    }

    private func currentSample(zone: Int? = nil) -> (east: Double, north: Double)? {
        guard let position = field?.navigationReading.position else { return nil }
        if !ZumenLaunch.mock, position.fixQuality != .rtkFix { return nil }
        let zone = zone ?? current?.kei ?? field?.drawing.zone ?? 7
        guard let plane = PlaneRectangular.forward(
            latitudeDegrees: position.latitudeDegrees,
            longitudeDegrees: position.longitudeDegrees,
            zone: zone
        ) else { return nil }
        return (plane.eastingMeters, plane.northingMeters)
    }

    private func preparedClient() async -> ZumenClient? {
        guard let account else {
            message = ZumenCopy.offline
            page = page == .reading ? .reading : page
            return nil
        }
        if ZumenLaunch.mock {
            site = field?.drawing.project?.id ?? "local"
            return ZumenClient(base: account.base, identity: nil, http: ZumenMockHTTP())
        }
        guard let identity = account.identity else {
            message = "この端末の登録が確かめられません。アプリを開き直してください。"
            return nil
        }
        let surveyor = ZumenSurveyorStore.token
        let client = ZumenClient(
            base: account.base,
            identity: ZumenIdentity(deviceId: identity.deviceId, token: identity.token, surveyorToken: surveyor),
            http: ZumenURLSessionHTTP()
        )
        let me = await client.me(includeSurveyor: surveyor != nil || commanderHint)
        let currentShared = businessSiteID?.hasPrefix("S-") == true ? businessSiteID : {
            if case let .success(info) = me, info.isCommander { return info.siteID }
            return businessSiteID
        }()
        let remembered: String?
        if let field, let project = field.drawing.project {
            remembered = ZumenSentStore.loadDeviceOnlySharedSite(projectName: project.name, at: field.drawing.projectsRoot)
        } else {
            remembered = nil
        }
        let deviceOnly = ZumenDrawingSendMemory.allowDeviceOnly(
            rememberedSharedSiteID: remembered,
            currentSharedSiteID: currentShared
        )
        let choice = ZumenSite.decide(
            me: me,
            surveyorToken: surveyor,
            deviceSiteID: field?.drawing.project?.id ?? "local",
            sharedSiteConnected: currentShared?.hasPrefix("S-") == true,
            allowDeviceOnly: deviceOnly
        )
        switch choice {
        case .child:
            message = ZumenCopy.childNotice
            return nil
        case let .stop(reason, _):
            message = reason
            return nil
        case let .send(resolved, surveyorHeader):
            site = resolved
            includeSurveyor = surveyorHeader
            return client
        }
    }

    private func saveDraft() {
        guard let field, let project = field.drawing.project else { return }
        try? ZumenAlignStore.saveDraft(draft, projectName: project.name, at: field.drawing.projectsRoot)
    }
}

extension ZumenMockHTTP {
    static var senBody: Data {
        Data(#"{"sen":[[136.9021,35.1156,136.9031,35.1156],[136.9021,35.1156,136.9021,35.1166]],"en":[],"ten":[["T-1",136.9021,35.1156]],"habuita":0}"#.utf8)
    }

    static var zuBody: Data {
        Data(#"{"sen":[[0,0,100,0],[100,0,100,80],[100,80,0,80],[0,80,0,0]],"en":[],"ten":[["T-1",0,0],["T-2",100,0],["T-3",100,80]],"habuita":0}"#.utf8)
    }

    static var checkBody: Data {
        let ground = mockGround()
        let place = mockPlace()
        let first = place.drawing(east: ground.east, north: ground.north) ?? PlanarPoint(x: 0, y: 0)
        let second = place.drawing(east: ground.east + 40, north: ground.north) ?? PlanarPoint(x: 0, y: 0)
        let json = """
        {"kakunin":{"matome":"座標データと照らしました。","terashita":[{"nani":"座標データ","kekka":"合った","oita":true,"bun":"4点のうち4点が合いました"}],"mada":["測地系は人が決めます","背景の地図","現地の点"],"sokuru":[{"ten":"T-1","X":\(ground.north),"Y":\(ground.east),"zu":[\(first.x),\(first.y)]},{"ten":"T-2","X":\(ground.north),"Y":\(ground.east + 40),"zu":[\(second.x),\(second.y)]}],"nozoku":[],"yokeru":[],"shirase":[]},"genchi":[]}
        """
        return Data(json.utf8)
    }

    static var packBody: Data {
        let ground = mockGround()
        let json = """
        {"katachi":1,"genba":"g","han":"1","zumen":[{"ichi":7,"zumen":1,"na":"試験図面.dxf","ban":1,"waku":"全体","kei":7,"a":[0,0.5],"b":[\(ground.east),\(ground.north)],"uragaeshi":false,"hani":[]}]}
        """
        return Data(json.utf8)
    }

    static func mockPlace() -> ZumenPlace {
        let ground = mockGround()
        return ZumenPlace(ichi: 7, zumen: 1, na: "試験図面.dxf", kei: 7, a: [0, 0.5], b: [ground.east, ground.north])
    }

    static var oitaDXF: Data {
        let ground = mockGround()
        let east = ground.east
        let north = ground.north
        let body = """
        0
        SECTION
        2
        ENTITIES
        0
        LINE
        8
        0
        10
        \(east)
        20
        \(north)
        11
        \(east + 40)
        21
        \(north)
        0
        LINE
        8
        0
        10
        \(east + 40)
        20
        \(north)
        11
        \(east + 40)
        21
        \(north + 20)
        0
        CIRCLE
        8
        0
        10
        \(east)
        20
        \(north)
        40
        0.4
        0
        TEXT
        8
        0
        10
        \(east)
        20
        \(north)
        40
        1
        1
        T-1
        0
        ENDSEC
        0
        EOF

        """
        return Data(body.utf8)
    }

    static func mockGround() -> (east: Double, north: Double) {
        let plane = PlaneRectangular.forward(latitudeDegrees: 35.1156, longitudeDegrees: 136.9021, zone: 7)
        return (plane?.eastingMeters ?? 0, plane?.northingMeters ?? 0)
    }
}
