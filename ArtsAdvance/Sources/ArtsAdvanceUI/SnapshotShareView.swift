#if canImport(SwiftUI)
import SwiftUI
import ArtsAdvance

/// 司令塔でスナップショットを作り、件数と時刻を見てから共有シートで渡す。
struct SnapshotShareView: View {
    let store: AdvanceStore
    @EnvironmentObject private var vm: AdvanceViewModel

    var body: some View {
        let _ = vm.track()
        VStack(alignment: .leading, spacing: 8) {
            Text("今の現場データをひとまとめにして、ファイルで渡します。圏外でも共有シートと AirDrop が使えます。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            CommandButton(title: "スナップショットを作る", identifier: "snapshot-create") {
                store.createSnapshot()
            }
            if let snap = store.lastSnapshot {
                VStack(alignment: .leading, spacing: 4) {
                    Text("作りました").font(.subheadline.weight(.semibold))
                    Text(snap.summaryText).font(.caption)
                        .accessibilityIdentifier("snapshot-summary")
                    Text("作成 \(snap.createdAt)").font(.caption2).foregroundStyle(.secondary)
                        .accessibilityIdentifier("snapshot-created-at")
                    Text("現場 \(snap.siteID) · \(snap.crs)").font(.caption2).foregroundStyle(.secondary)
                    Text("割り振りは保存済みだけです。下書きは入れていません。")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("snapshot-ready")
                if let url = store.lastSnapshotURL {
                    ShareLink(item: url) {
                        Text("共有する").rtkControlChrome(prominent: true)
                    }
                    .accessibilityIdentifier("snapshot-share")
                }
            }
            if let message = store.snapshotMessage {
                Text(message).font(.caption).foregroundStyle(.red)
                    .accessibilityIdentifier("snapshot-error")
            }
            CommandButton(title: "採否へ戻る", identifier: "snapshot-back") { store.show(.reviewQueue) }
        }
        .padding(8)
        .commandReadablePlate()
        .navigationTitle("スナップショット")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("snapshot-panel")
        // 親の詳しい所が識別子を持つと、この入れ物の名前が試験から消える。同じ名前を内側にも置く。
        .background {
            Color.clear
                .accessibilityElement()
                .accessibilityIdentifier("snapshot-panel")
        }
    }
}
#endif
