import Foundation
import SurveyCore

@MainActor
final class ZumenChildSession: ObservableObject {
    @Published var open = false
    @Published var pack: ZumenPack?
    @Published var message = ""
    @Published var busy = false

    private weak var field: FieldModel?
    private var account: ArtsAccount?
    private var site = ""

    var isChild: Bool {
        ZumenLaunch.childPreview || UserDefaults.standard.bool(forKey: "arts.child.joined")
    }

    func attach(field: FieldModel, account: ArtsAccount, businessSiteID: String?) {
        self.field = field
        self.account = account
        let next: String
        if ZumenLaunch.mock, isChild {
            next = (businessSiteID?.hasPrefix("S-") == true ? businessSiteID : nil) ?? "S-0123456789ab"
        } else {
            next = businessSiteID?.hasPrefix("S-") == true ? businessSiteID! : ""
        }
        if !isChild || next.isEmpty {
            ZumenChildStore.keepOnly(site: nil, at: field.siteDirectory)
            field.applyChildOverlay([])
            site = ""
            pack = nil
            return
        }
        if site != next {
            ZumenChildStore.keepOnly(site: next, at: field.siteDirectory)
            site = next
        }
        pack = loadPack()
        field.applyChildOverlay(ZumenChildStore.overlayPaths(site: site, at: field.siteDirectory))
    }

    func show() {
        open = true
        refresh()
    }

    func close() {
        open = false
    }

    func refresh() {
        busy = true
        message = ""
        Task { await receive() }
    }

    func seeMap() {
        close()
        field?.tab = .map
        field?.showDrawing = true
        if let field, !site.isEmpty {
            field.applyChildOverlay(ZumenChildStore.overlayPaths(site: site, at: field.siteDirectory))
        }
    }

    func verify(ichi: Int, pairs: [[Double]]) async -> ZumenVerdict? {
        if ZumenLaunch.mock {
            return ZumenVerdict(hantei: "合った", bun: "測った点は図面の位置と合っています。", zureMm: [8])
        }
        guard let client = client() else { return nil }
        switch await client.tried(site: site, ichi: ichi, pairs: pairs, includeSurveyor: false) {
        case let .success(verdict): return verdict
        case let .failure(failure):
            message = failure.reason
            return nil
        }
    }

    private func receive() async {
        defer { busy = false }
        guard let field else { return }
        if site.isEmpty {
            message = "共有の現場に入ってから見てください。"
            return
        }
        if ZumenLaunch.mock {
            let packData = ZumenMockHTTP.packBody
            try? ZumenChildStore.savePack(packData, site: site.isEmpty ? "S-0123456789ab" : site, at: field.siteDirectory)
            try? ZumenChildStore.saveLines(ZumenMockHTTP.senBody, site: site.isEmpty ? "S-0123456789ab" : site, ichi: 7, at: field.siteDirectory)
            if site.isEmpty { site = "S-0123456789ab" }
            pack = ZumenAlignParse.pack(packData)
            field.applyChildOverlay(ZumenChildStore.overlayPaths(site: site, at: field.siteDirectory))
            return
        }
        guard let client = client() else {
            message = "この端末の登録が確かめられません。アプリを開き直してください。"
            return
        }
        switch await client.pack(site: site, held: pack?.han, includeSurveyor: false) {
        case let .failure(failure):
            message = childReason(failure.reason)
        case let .success(fresh):
            if fresh.kawariNashi { return }
            pack = fresh
            if let data = try? JSONSerialization.data(withJSONObject: [
                "katachi": fresh.katachi, "genba": fresh.genba, "han": fresh.han,
                "zumen": fresh.zumen.map { ["ichi": $0.ichi, "zumen": $0.zumen, "na": $0.na, "ban": $0.ban, "kei": $0.kei] },
            ]) {
                try? ZumenChildStore.savePack(data, site: site, at: field.siteDirectory)
            }
            for place in fresh.zumen {
                switch await client.lines(site: site, ichi: place.ichi, layers: [], includeSurveyor: false) {
                case let .success(found):
                    try? ZumenChildStore.saveLines(found.1, site: site, ichi: place.ichi, at: field.siteDirectory)
                case let .failure(failure):
                    message = childReason(failure.reason)
                }
            }
            field.applyChildOverlay(ZumenChildStore.overlayPaths(site: site, at: field.siteDirectory))
        }
    }

    private func childReason(_ reason: String) -> String {
        if reason.contains("403") { return reason }
        return reason
    }

    private func client() -> ZumenClient? {
        guard let account, let identity = account.identity else { return nil }
        return ZumenClient(
            base: account.base,
            identity: ZumenIdentity(deviceId: identity.deviceId, token: identity.token),
            http: ZumenLaunch.mock ? ZumenMockHTTP() : ZumenURLSessionHTTP()
        )
    }

    private func loadPack() -> ZumenPack? {
        guard let field, !site.isEmpty else { return nil }
        let url = ZumenChildStore.root(at: field.siteDirectory).appendingPathComponent(site).appendingPathComponent("pack.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return ZumenAlignParse.pack(data)
    }
}
