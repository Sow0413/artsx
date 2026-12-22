# iPad Advance 3機能 実装手順書

- 対象リポジトリ: `Sow0413/artsx`
- 基準: `main`（確認時点の先頭 `ed89429`「Merge feat/observation-beat」）。PR #19（iPad 司令塔の統合、`08ebc23`）と、その後に入った `feat/bulk-assign`（まとめ割り）・`feat/observation-beat`（観測の音）を含みます。
- 対象機能
  1. RTK測量基準点管理とリアルタイム位置表示の精度向上
  2. 複数端末の接続状況一覧画面（どの端末がどの測点に割り当てられているか）
  3. iPad から iPhone への測量データスナップショット共有
- 書き方: 本書の「現状」は main のコードを読んで確かめた内容です。「新規」と書いたファイル・型はまだ存在せず、名前は案です。工数は実装・試験を含めた目安で、実測値ではありません。

---

## 0. 現状の整理（main で確かめたこと）

### 0.1 関係する場所

| 場所 | 役割 | 本書で使う主な型 |
|---|---|---|
| `ArtsAdvance/Sources/ArtsAdvance/` | 司令塔の中身（画面を持たない） | `Commander`・`Child`・`OfflineQueue`（`Advance.swift`）、`BoardTracker`・`BoardState`・`RoverTile`・`SolutionKind`・`RoverHealth`（`BoardState.swift`）、`PlannedPoint`・`ObservedMark`・`PointProgress`・`PointName`（`PointProgress.swift`）、`ReviewCandidate`・`ReviewLedger`・`ObservationInbox`・`PackRef`（`Review.swift`）、`CommonObservation`・`AccuracyNormalizer`・`QAJudge`（`FieldQA.swift`）、`JoinQR`・`ModePolicy`（`Mode.swift`）、`GatewayClient`（`Gateway.swift`）、`SHA256Hex` |
| `ArtsAdvance/Sources/ArtsAdvance/Store/` | 司令塔の画面用ストア | `AdvanceStore`・`DetailTarget`（`AdvanceStore.swift`）、`AssignmentStore`、`RequestsStore`、`ReviewQueueStore`、`PointListStore`、`JoinQRStore`・`SurveyorLoginStore`・`SiteLifecycleStore`（`RightColumn.swift`）、`SiteHeaderModel`・`RoverRowModel`・`RoverMark`・`PlanMark`・`MapMarks`（`LeftColumn.swift`） |
| `ArtsAdvance/Sources/ArtsAdvanceUI/` | 司令塔の SwiftUI | `AdvanceRootView`、`SidebarView`、`DetailView`、`MarksPreviewCanvas`（`ContentCanvas.swift`）、`PreviewMapProjection`（`MapChrome.swift`） |
| `SurveyApp/` | 本体アプリ | `CommandTowerHost`、`CommandTowerPreview`（合成の現場 `preview.invalid`）、`RTKPositionSession`、`ViDocPositionSource`、`ControlPointLoader`、`BenchmarkPanel`、`NearbyLink`、`FieldModel` |
| `SurveyCore/Sources/SurveyCore/` | 測量の共通ロジック | `ControlPoint`・`ControlPointCatalog`（`ControlPoint.swift`）、`ControlFixSession`・`SiteCoordinateBook`（`ControlFix.swift`）、`BenchmarkRecorder`・`BenchmarkStatistics`（`Benchmark.swift`）、`ControlCorrection`・`CorrectionStore`・`ReturnCheck`・`CampaignComparison`（`BenchmarkCampaign.swift`）、`PrecisionGate`・`KBMCorrection`・`SiteInstrument`（`PrecisionCheck.swift`）、`PlaneRectangular`・`PlaneZone`（`PlaneRectangular.swift`）、`GeodeticPosition`、`CoordinateBookStore`、`FieldObservation`・`FieldObservationLog`、`CoordinateDelivery`・`DeliveryFormat`、`BasicBackup`（`BasicExchange.swift`）、`BucketEnvelope`・`BucketKind`（`Disaster.swift`）、`CommandTowerAccess` |
| `SurveyUITests/` | シミュレーターUI試験 | `CommandTowerLayoutTests.swift`、`MapResponsivenessTests.swift` |
| `測量.swiftpm/` | iPad Swift Playgrounds 用の写し | `scripts/refresh-playground.sh` で `SurveyApp` と `SurveyCore` を写す（`ArtsAdvance` は写さない） |

`ArtsAdvance/Package.swift` では、`ArtsAdvance` は `SurveyCore` に依存していません（依存は `ArtsAdvanceUI` → `ArtsAdvance` だけ）。

### 0.2 司令塔が使っている業務口（コードにある呼び出しだけ）

- `GET /v1/sites/<id>/board` … `BoardTracker.ingest` が `rovers[]`（`rover_no`・`device_id`・`at`・`stale`・`assigned`・`done`・`adopted`）と `status`（`lat`・`lon`・`heading`・`fix`・`hacc`・`battery`・`correction.source/age_s/ok`）、`assign_version`・`crs` を読む。
- `GET /v1/sites/<id>/points` … `Commander.loadAssignments()` が点ごとの `pid`・`name`・`rover_no` と割り振りの版を読む。
- `Commander.assign(_:)` … 割り振りの保存（`AssignmentStore.save()` から呼ぶ）。
- `GET /v1/sites/<id>/assignment` … 子機が自分の割り振りと `crs` を取る。
- `GET /v1/sites/<id>/pack` と `/pack/<名前>` … 現場パック。`Child.fetchPack` は各ファイルの `sha256` を `SHA256Hex` で確かめる。
- `POST /v1/sites/<site>/status` … 子機が位置・解・補正の状態を送る（`Child.sendStatus`）。
- `POST /v1/sites/<site>/changesets` … 観測・採否（`Child.recordObservation`、`Commander.adopt`）。`OfflineQueue` が冪等キーで貯めて送る。

### 0.3 3機能に直接かかわる現状

- **司令塔の地図は仮の画です。** `MarksPreviewCanvas`（コメントに「本物の地図・図面を差し込む前の仮の画」）は、子機の緯度経度を `PreviewMapProjection.meters`（`latitude * 10_000`、`longitude * 10_000`。「測量の投影ではない」と明記）で平面に直し、計画点の平面座標（`PlannedPoint.northing/easting`）と同じ画面に置いています。本物の現場の座標系では、子機の印と計画点が正しい位置関係になりません。
- `AdvanceRootView` は `canvas` を差し替えられる作りです（既定は `MarksPreviewCanvas`）。本体の地図・図面を差し込む余地があります。
- 司令塔は今、`CommandTowerPreview` の合成の現場だけで動いています（`CommandTowerHost`）。
- 基準点の検証・補正は本体側にあります。`ControlPointCatalog`（基準点の読み込み）、`BenchmarkRecorder`（基準点での記録）、`ControlCorrection`／`CorrectionStore`（`control-corrections.json`、基準点で求めたずれの補正と古さ・戻りの確認）、`PrecisionGate`（FIX 継続 10 秒、傾き 0.5°、平面 0.020 m、高さ 0.030 m、既知点 3 点以上）などです。`ArtsAdvance` は `SurveyCore` に依存していないため、これらは司令塔側から使われていません。
- 左の列には「子機」の一覧（`RoverRowModel`：解・補正・進み具合・無音秒・電池）と「点」の一覧（`PointListStore`）が別々にあり、割り振りは `AssignmentStore.draft`（点 → 子機）にあります。1画面で「端末ごとに担当の点」を並べる一覧はありません。
- iPad から iPhone へ測量データをまとめて渡す仕組みは main にありません。近い既存の仕組みは、現場パックの配布（上記 pack）、受取手向け書き出し（`CoordinateDelivery`）、ベーシックの控え（`BasicBackup`、`artsx-basic-1`）、近くの端末への中継（`NearbyLink`／`BucketEnvelope`。種類は position・sos・text・site・passage・radio）です。

### 0.4 進行中のブランチ・PR

| 名前 | 状態（確認時点） | 関係 |
|---|---|---|
| PR #19 | マージ済み（`08ebc23`） | iPad 司令塔の統合 |
| PR #20 `p510/ios-qr-connect` | 下書き・未マージ | iPhone 版の接続・QR・権限。PR #19 の上に積んだ変更。QR で現場に参加する流れに関係 |
| `feat/ios-advance-child` | main より 18 コミット先行、遅れ 0 | iPhone 子機の誘導画面（`ChildGuideStore`・`ChildGuideView`）と、PR #20 と同じ接続・QR・権限のファイル（`ArtsAccount`・`ArtsQR`・`ArtsRole` など）を含む |
| `p510/ios-qr-connect` と `feat/ios-advance-child` | 分岐している（前者が 7 先行・14 遅れ） | 同じ QR 関係のファイルを両方に持つため、マージ順と衝突の解消が必要 |

---

## 1. 全体ロードマップ・推奨実装順

### 1.1 先に決めること（着手前）

1. **QR・子機ブランチのマージ順**：PR #20 と `feat/ios-advance-child` のどちらを先に main へ入れるかを決める。3機能のうち、機能3 の iPhone 側は子機の画面（`ChildGuideView`）に触れる可能性があるため、この順番で着手位置が変わります。
2. **司令塔を本物の現場につなぐ時期**：今の司令塔は合成の現場だけです。機能1の位置表示と機能2の一覧は、本物のボード（`/board`）と本物の地図につないで初めて現場で意味を持ちます。
3. **スナップショットの運び方**（機能3）：業務口（サーバー）経由か、近くの端末どうし（`NearbyLink`）か、ファイル共有か。サーバー側の口が要るかどうかがここで決まります。

### 1.2 推奨順

| 順 | 作業 | 理由 |
|---|---|---|
| 0 | ブランチ整理（1.1 の 1） | 後の衝突を減らす |
| 1 | 機能2 接続状況一覧 | 既存の `BoardState` と `AssignmentStore` だけで作れ、サーバーの追加が要らない。範囲が小さい |
| 2 | 機能1 基準点管理と位置表示 | 位置表示の座標系の直し（`PreviewMapProjection` の置き換え）が中心。機能2の行から地図の子機へ移る操作と組み合わせられる |
| 3 | 機能3 スナップショット共有 | 運び方の決定とサーバー側の確認が要る。機能1・2で固めた現場データ（基準点・補正・割り振り）を中身に含められる |

機能2と機能1の「基準点の管理」部分は、触るファイルが違うので並行して進められます。

### 1.3 依存関係

- 機能2 → 機能1：機能2の一覧で端末を選ぶと、機能1で直した地図の子機の印を選ぶ、という組み合わせができます（必須ではありません）。
- 機能1 → 機能3：スナップショットに基準点と補正（`ControlCorrection`）を含める場合、機能1で決めた基準点の持ち方に合わせます。
- 機能2 → 機能3：スナップショットに割り振り（点 → 子機）を含める場合、機能2の一覧と同じ `AssignmentStore` の値を使います。
- 3機能とも、`CommandTowerAccess` による司令塔の開ける条件（`enforced`、権利票、StoreKit 2 の `artsx_advance`）はそのまま使います。

### 1.4 共通の進め方

- 中身（計算・状態）は `ArtsAdvance` に置き、画面は `ArtsAdvanceUI` に置きます（既存の分け方に合わせる）。本体と共通にしたい測量の計算は `SurveyCore` にあります。
- `SurveyApp` か `SurveyCore` を変えたら `scripts/refresh-playground.sh` で `測量.swiftpm` へ写します。
- 各段階で CI（`SurveyCore tests (Linux)`、`Unsigned iOS build (macOS)`、`iOS UI (simulator)`、`iPad UI (simulator)`）を通します。PR #20 では iPad の macOS 実行機が取れず中止になった回があるため、中止のときは回し直して結果を確かめます。
- 新しい画面要素には `accessibilityIdentifier` を付けます（既存：`advance-map`、`advance-sidebar`、`advance-detail`、`rover-mark-<番号>`、`point-mark-<名前>` など）。同じ識別子を二重に付けないこと（過去に UI 試験が「Multiple matching elements」で落ちています）。

---

## 2. 機能1：RTK測量基準点管理とリアルタイム位置表示の精度向上

### 2.1 目的

- 司令塔の地図で、子機の今の位置と計画点・基準点を、現場の座標系で正しく重ねて出す。
- 基準点（既知点）の一覧・検証の記録・基準点で求めた補正を、司令塔から見て管理できるようにする。
- 子機の位置に、解の種類・水平精度・受信からの秒数・補正の状態を添えて、古い位置や精度の悪い位置を新しい FIX と同じ見た目にしない。

### 2.2 現状コードとの接続点

| 項目 | 現状 |
|---|---|
| 子機の位置 | `RoverTile.latitude/longitude/heading`（`/board` の `status.lat/lon/heading`）。平面座標は持たない |
| 計画点 | `PlannedPoint.northing/easting`（平面） |
| 地図への配置 | `MarksPreviewCanvas.layout` が `PreviewMapProjection.meters` で子機を置く |
| 現場の座標系 | `BoardState.crs`、`Commander.crs` |
| 投影 | `PlaneRectangular.forward`／`inverse`、`PlaneRectangular.zone(_:)`、`PlaneZone`（`SurveyCore`） |
| 基準点 | `ControlPoint`（`kind`・`grade`・緯度経度・標高・楕円体高・`heightKind`）、`ControlPointCatalog.loadJSON/loadCSV/visible`、`ControlPointLoader`（現場の `control-points.json`／`.csv`、無ければ見本） |
| 基準点での検証 | `BenchmarkRecorder`、`BenchmarkStatistics`、`BenchmarkPanel`（本体の画面） |
| 基準点による補正 | `ControlCorrection`（ずれ・ばらつき・回数・有効）、`CorrectionStore`（`control-corrections.json`）、`CorrectionPolicy`、`ReturnCheck`、`ControlCorrection.workingPosition(from:now:policy:)` |
| 精度の判定 | `PrecisionGate`、`KBMCorrection`、`AccuracyNormalizer`（`artsx-acc/1`）、`QAJudge`、`AccuracyPolicy`、`WorkCatalog` |
| 位置の鮮度・具合 | `BoardTracker`（灰色 30 秒、FIX 喪失 60 秒、通信断 180 秒）、`RoverTile.tone/health/silentSeconds/horizontalAccuracyMeters` |

### 2.3 実装ステップ

**Step 1. 座標系の扱いを決める**
- `BoardState.crs` に入る文字の形（例：平面直角座標系の何系か）を、サーバー側の現場作成（`SiteLifecycleStore.create(caseCode:crs:name:cap:)` の `crs`）と突き合わせて確かめる。
- `crs` から平面直角座標系の系を決める小さな変換を置く（新規。名前案 `SiteCRS`）。決められない `crs` のときは変換しない、と決めておく。

**Step 2. `SurveyCore` の投影・基準点を司令塔から使えるようにする**
- `ArtsAdvance` は `SurveyCore` に依存していないため、次のどちらかを選ぶ。
  - 案A：`ArtsAdvance/Package.swift` に `SurveyCore` への依存を足し、`PlaneRectangular`・`ControlPointCatalog`・`CorrectionStore` をそのまま使う。
  - 案B：依存は足さず、`SurveyApp` 側（`CommandTowerHost`）で緯度経度を平面に直してから司令塔へ渡す。
- Linux の CI（`SurveyCore tests (Linux)`、`ArtsAdvance` の `swift test`）でも通ることを確かめる。

**Step 3. 子機の位置を現場の平面に直す**
- 緯度経度 → 平面の変換を1か所にまとめる（中で `PlaneRectangular.forward` を使う）。
- `RoverMark`（`LeftColumn.swift`）に平面座標を持たせるか、配置の側で変換する。
- `MarksPreviewCanvas.layout` の `PreviewMapProjection.meters` を、この変換に置き換える。`PreviewMapProjection` は合成の現場（緯度経度が 0 付近の仮の数）のためだけに残すか、合成の現場にも `crs` を決めて同じ道を通す。

**Step 4. 基準点を司令塔に読み込む**
- 現場パック（`Child.fetchPack` と同じ `/pack`）に基準点のファイルが入るかを確かめる。本体は `ControlPointLoader` で現場の `control-points.json`／`.csv` を読んでいる。
- 司令塔用に、基準点の一覧を持つストアを足す（新規。名前案 `ControlPointStore`）。読み込みは `ControlPointCatalog.loadJSON/loadCSV` を使う。
- 基準点を地図の印にする（`PlanMark` とは別の印。識別子案 `control-mark-<名前>`）。

**Step 5. 基準点の管理画面**
- `DetailTarget` に基準点の表示を足す（案 `case controlPoints`、`case controlPoint(String)`）。
- `DetailView` に、基準点ごとの種別・等級・高さの種類、検証の記録の有無、補正の有無と古さを出す。
- 検証の計算は本体の `BenchmarkRecorder`／`BenchmarkStatistics` を使い、司令塔で作り直さない。
- 補正は `CorrectionStore` の有効な補正（`active`）と `CorrectionAge`（古さ）を表示するだけにし、補正を掛けるかどうかの判断は本体の `ControlCorrection.applies(to:now:policy:)` に合わせる。

**Step 6. リアルタイム位置の見せ方**
- 子機の印に、`RoverTile.tone`（解と灰色）、`horizontalAccuracyMeters`、`silentSeconds`、`correctionLabel` を添える。
- 灰色（30 秒受信なし）・FIX 喪失・通信断の子機は、最後の位置を「古い位置」と分かる見た目にする（`BoardTracker.view(now:)` の結果を使う）。
- 精度の良し悪しの言い方は、本体の `AccuracyPolicy`／`AccuracyFormat` に合わせる。

**Step 7. 本体の地図・図面への差し替え（必要な場合）**
- `AdvanceRootView` の `canvas` に本体の地図（`SurveyMapView` など）を差し込むかを決める。差し込む場合も、Step 3 の平面変換を通した位置を使う。

### 2.4 前提・依存関係

- アプリ側：`ArtsAdvance` から `SurveyCore` を使う方法（Step 2 の案A・案B）。
- サーバー側：`/board` の `crs` の形、`status` に平面座標が含まれるか（今のコードは `lat/lon` だけを読む）、現場パックに基準点のファイルが入るか。
- 基準点の補正を子機の表示位置に掛けるかどうかは、測量の運用の判断です。captain の考えを先に伺ってから決めます。

### 2.5 テストチェックポイント

- **ArtsAdvance／SurveyCore のユニットテスト**
  - `crs` から系を決められる・決められない場合。
  - 緯度経度 → 平面の変換が `PlaneRectangular.forward` と一致すること。既知の点で確かめる。
  - 計画点と、その計画点の緯度経度から戻した子機の位置が、同じ平面で近い位置に来ること。
  - 基準点ファイル（JSON・CSV）の読み込み、壊れたファイルの扱い。
  - 灰色・FIX 喪失・通信断の子機の表示状態。
- **シミュレーターUI確認（`iPad UI (simulator)`）**：13インチ・11インチ、縦・横で、基準点の印、子機の印、詳しい所の基準点画面が重ならないこと。
- **実機・ViDoc/GNSS 検証**：ViDoc を FIX にした子機を既知の基準点に置き、司令塔の地図で子機の印と基準点の印のずれを見る。基準点での検証記録（`BenchmarkStatistics.horizontalDifferenceMeters`）と照らし合わせる。子機の通信を止めて、灰色と「古い位置」の表示に変わることを見る。

### 2.6 見積もり工数（目安）

| 範囲 | 目安 |
|---|---|
| Step 1〜3（座標系・依存・位置表示） | 1.5〜2.5 人日 |
| Step 4〜5（基準点の読み込みと管理画面） | 2〜3 人日 |
| Step 6（位置の見せ方） | 0.5〜1 人日 |
| Step 7（本体地図への差し替え） | 行う場合 2〜4 人日 |
| 実機検証 | 0.5〜1 人日 |
| 合計 | Step 7 なしで 4.5〜7.5 人日、Step 7 ありで 6.5〜11.5 人日 |

---

## 3. 機能2：複数端末の接続状況一覧画面

### 3.1 目的

司令塔で、現場に参加している端末（子機）ごとに、接続の状態（解・補正・受信からの秒数・電池）と、その端末に割り当てられている測点（済み・残り）を1つの一覧で見られるようにする。

### 3.2 現状コードとの接続点

| 項目 | 現状 |
|---|---|
| 端末の状態 | `BoardState.rovers`（`RoverTile`：`roverNo`・`deviceID`・`solution`・`tone`・`health`・`silentSeconds`・`battery`・`correctionLabel`・`assigned`・`done`・`adopted`） |
| 左列の子機の行 | `RoverRowModel.rows(_:selected:)`（`SidebarView` の `Section("子機")`） |
| 割り振り | `AssignmentStore.draft`（点 → 子機）、`points(of:)`、`rover(of:)`、`orphaned`（いない子機に付いた点）、`saved`、`isDirty`、`isBehindServer`、`needsReload` |
| 点の進み具合 | `PointProgress`・`PointRow`・`PointListStore` |
| 参加の申請・台数 | `RequestsStore`（`requests`、`children`、`cap`、`maxRovers = 10`）、`JoinRequest`（`deviceID`・`deviceName`） |
| 詳しい所の切り替え | `DetailTarget`（`reviewQueue`・`rover(String)`・`point(String)`・`joinQR`・`surveyorLogin`・`createSite`・`closeSite`）、`AdvanceStore.show(_:)`・`selectRover(_:)`・`selectPoint(_:)` |

### 3.3 実装ステップ

**Step 1. 一覧の行の型を作る**
- `ArtsAdvance` に、端末1台分の行を作る（新規。名前案 `DeviceAssignmentRow`）。中身は `RoverTile` の状態と、`AssignmentStore.points(of:)` で取った担当の点、各点の済み・残り（`PointProgress.row(named:)`）。
- どの端末にも割り振られていない点と、`orphaned` の点をまとめる行（案「未割当」）を用意する。

**Step 2. 一覧を組み立てる**
- `AdvanceStore` に、`board`・`assignment`・`points` から一覧を作る計算を足す（案 `deviceOverview`）。
- 保存前の割り振り（`draft`）と保存済み（`saved`）のどちらを見せるかを決める。案：画面の割り振り操作と合わせるため `draft` を見せ、未保存のときは「未保存」と出す。
- 並び順は `PointName.areInIncreasingOrder` に合わせる（`AssignmentStore.roverList` と同じ）。

**Step 3. 画面を作る**
- `DetailTarget` に一覧を足す（案 `case devices`）。
- `DetailView` に一覧の画面を足す。1行に、子機番号、端末（`deviceID`）、状態の色、解、補正、無音秒、電池、担当の点の名前（済み・残りを区別）、進み具合（`progressLabel`）を出す。
- 左列の下のボタン（`BottomButtons`）か「子機」の見出しから開けるようにする（識別子案 `devices-overview`、行は `device-row-<番号>`）。
- 行を押すと既存の `selectRover(_:)` で子機の詳しい所へ移る。点を押すと `selectPoint(_:)` で点の詳しい所へ移る。

**Step 4. 絞り込みと注意表示**
- 「問題のある端末だけ」（灰色・FIX 喪失・通信断、`BoardState.reassignCandidates`）、「残りのある端末だけ」の絞り込み。
- `AssignmentStore.isBehindServer` のとき「サーバーの割り振りが新しい」と出す（既存の `needsReload` と合わせる）。

**Step 5. まとめ割りとの整合**
- `feat/bulk-assign` で入った「残りを均等に割る」（`AdvanceStore.splitRemaining()`、`AssignmentStore.splitEvenly(excluding:)`）、「外す」（`AssignmentStore.unassign`）の後、一覧がすぐ変わることを確かめる。

### 3.4 前提・依存関係

- アプリ側：既存の `BoardState` と `AssignmentStore` だけで作れます。`SurveyCore` への依存は要りません。
- サーバー側：追加の口は要らない見込みです（`/board` と `/points` の既存の値を使う）。ただし `/board` の `assigned`・`done` と、`/points` の点ごとの割り振りが食い違う場合の見せ方は決めておく必要があります。
- iPhone 子機側：この機能は iPad の表示だけなので、PR #20・`feat/ios-advance-child` への依存は小さいです。

### 3.5 テストチェックポイント

- **ArtsAdvance のユニットテスト**（`StoreAssignTests`・`StoreBoardTests` に合わせた形）
  - 端末ごとの担当点が `AssignmentStore.points(of:)` と一致する。
  - 未割当の点、`orphaned` の点が正しい行に出る。
  - 保存前の変更が一覧に出る。割り振りの保存後に一覧が合う。
  - 灰色・FIX 喪失・通信断の端末の絞り込み。
  - 子機が 0 台、点が 0 のとき。
- **シミュレーターUI確認**：一覧を開く・行から子機へ移る・点から点へ移る。縦置きで左列が畳まれたときも開けること。識別子の二重がないこと。
- **実機検証**：iPad 1台と iPhone 子機2台以上で現場に参加し、割り振りを変えたとき一覧の担当点が変わること。1台を圏外にして灰色になること。

### 3.6 見積もり工数（目安）

| 範囲 | 目安 |
|---|---|
| Step 1〜2（型と組み立て） | 0.5〜1 人日 |
| Step 3〜4（画面と絞り込み） | 1〜1.5 人日 |
| Step 5 と試験 | 0.5〜1 人日 |
| 実機検証 | 0.5 人日 |
| 合計 | 2.5〜4 人日 |

---

## 4. 機能3：iPad から iPhone への測量データスナップショット共有

### 4.1 目的

iPad 司令塔のある時点の現場データ（計画点、観測、採否、割り振り、必要なら基準点と補正）をひとまとめにし、iPhone へ渡して、iPhone 側で同じ内容を見られるようにする。受け取った側で中身が欠けたり書き換わったりしていないことを確かめられるようにする。

### 4.2 現状コードとの接続点

| 項目 | 現状 |
|---|---|
| 計画点・観測 | `PointListStore.plan`（`[PlannedPoint]`）、`PointListStore.observations`（`[ObservedMark]`） |
| 採否 | `ReviewQueueStore.ledger`（`ReviewLedger`、追記のみ、ファイルに保存）、`inbox`（`ObservationInbox`） |
| 割り振り | `AssignmentStore.saved/draft`、`Commander.assignVersion` |
| 現場パック | `Commander.loadPack()`、`PackRef`（`version`・`sha256`）、`Child.fetchPack`（ファイルごとの `sha256` 確認） |
| 基準点・補正 | `ControlPoint`、`CorrectionStore`（機能1） |
| 座標簿・観測記録（本体） | `CoordinateBookStore`（`book.sqlite`）、`FieldObservationLog`（`field-observations.json`）、`ProjectStore` |
| 書き出しの形式 | `CoordinateDelivery`・`DeliveryFormat`（SIMA・CSV・DXF・SFC など）、`BasicBackup` |
| 端末間の通信 | `NearbyLink`（`MultipeerConnectivity`）、`LinkFrame`、`BucketEnvelope`（中継、存在時間、経由の上限） |
| 送り損ねの保持 | `OfflineQueue`（冪等キー、送れない物は `held` に残す） |
| 完全性の確認 | `SHA256Hex.of(_:)` |

### 4.3 実装ステップ

**Step 1. 運び方を決める（着手前の確認事項）**
- 案A：業務口（サーバー）経由。iPad がスナップショットを上げ、iPhone が取りに行く。圏外では上げられないが、離れた端末にも届く。サーバー側に新しい口が要るかの確認が必要。
- 案B：近くの端末どうし（`NearbyLink`）。圏外でも近くなら渡せる。`BucketEnvelope` の種類に測量データの種類は無いため、足すかどうかの検討が必要。大きいデータは分けて送る必要がある。
- 案C：ファイルとして書き出し、iOS の共有（共有シート・AirDrop など）で渡す。サーバー不要。受け取りは iPhone 側でファイルを開く操作になる。
- captain の使い方（現場で圏外が多いか、iPhone は子機か単独か）を伺ってから決める。

**Step 2. スナップショットの形式を決める**
- `ArtsAdvance` に形式を置く（新規。名前案 `SurveySnapshot`）。iPhone 側の本体（`SurveyApp`）からも読めるように、置き場所（`ArtsAdvance` か `SurveyCore` か）を決める。
- 見出し：形式名と版（案）、現場 ID・現場番号、`crs`、作った時刻、作った端末、割り振りの版（`assignVersion`）、パックの `PackRef`、中身ごとの `sha256`。
- 中身：計画点、観測、採否の帳面、割り振り。基準点と補正を含めるかは機能1の結果に合わせる。
- 日時は `CommonObservation.isoFormatter` と同じ ISO 8601 にそろえる。

**Step 3. iPad 側で作る**
- `AdvanceStore` から、その時点の計画点・観測・採否・割り振りを集めて `SurveySnapshot` を作る（新規。名前案 `SnapshotBuilder`）。
- 保存前の割り振り（`draft`）を含めるか、保存済み（`saved`）だけにするかを決める。案：保存済みだけ。
- 司令塔の画面に「スナップショットを作る」を足す（識別子案 `snapshot-create`）。作った後、中身の件数と時刻を見せてから送る。

**Step 4. 渡す**
- Step 1 で決めた運び方に合わせて送る・書き出す。
- 送り損ねたときは、既存の `OfflineQueue` の考え方（消さずに残し、画面で人が見る）に合わせる。

**Step 5. iPhone 側で受け取る**
- iPhone 側に受け取りの入口を作る（新規）。子機の画面に置く場合は `feat/ios-advance-child` の `ChildGuideView` との関係を見る。
- 受け取る前に、形式の版、現場、`crs`、`sha256` を確かめる。合わないものは取り込まず、理由を出す（現場パックの `sha256` 確認と同じ考え方）。
- 受け取った内容は、まず見るだけにするか、端末の座標簿（`CoordinateBookStore`）へ入れるかを決める。入れる場合は、同じ名前の点があるときの扱い（上書きしない・別名にする など）を決める。
- 受け取ったスナップショットは、受け取った時刻ごとに残し、後から新しいものと見分けられるようにする。

**Step 6. 現場パックとの関係を整理する**
- 現場パック（`/pack`）がすでに計画点などを配っている場合、スナップショットと役割が重ならないようにする（パック＝配る元データ、スナップショット＝ある時点の進み具合、など）。

### 4.4 前提・依存関係

- アプリ側：機能1（基準点・補正を含める場合）、機能2（割り振りの見せ方）。
- サーバー側：案A の場合、スナップショットを置く・取る口が要るかを確認する必要があります。案B・案C はサーバー不要の見込みです。
- ブランチ：iPhone 側の受け取りは、PR #20・`feat/ios-advance-child` の QR・子機画面と重なる可能性があります。マージ順が決まってから iPhone 側に着手します。
- 近くの端末どうしの通信は、`MeshRepeater` の注記にあるとおり、アプリが前面にないときは続きません。案B ではこの制限を画面で伝えます。

### 4.5 テストチェックポイント

- **ArtsAdvance／SurveyCore のユニットテスト**
  - 作ったスナップショットを書き出して読み戻すと、同じ内容になる（往復）。
  - 中身を1バイト変えると `sha256` の確認で弾く。
  - 形式の版が違う、現場が違う、`crs` が違うときの拒否と理由。
  - 同じスナップショットを2回受け取っても二重にならない。
  - 同じ名前の点があるときの扱い。
- **シミュレーターUI確認**：iPad で作る → 件数と時刻の確認 → 送る、の流れ。iPhone で受け取り、確認の画面が出ること。
- **実機検証**：iPad と iPhone の実機で、決めた運び方で渡す。圏外（案B・案C）、途中で通信が切れた場合、大きいデータ（点の数が多い現場）での所要時間と失敗時の表示を見る。iPhone 側で受け取った点の座標が iPad と同じ値であることを、座標の数字で照らし合わせる。

### 4.6 見積もり工数（目安）

| 範囲 | 目安 |
|---|---|
| Step 1（運び方の確認） | 0.5 人日 |
| Step 2〜3（形式と iPad 側） | 1.5〜2.5 人日 |
| Step 4（渡す） | 案C 1 人日、案B 2〜3 人日、案A 1.5〜2.5 人日（サーバー側は含まない） |
| Step 5（iPhone 側） | 2〜3 人日 |
| Step 6 と試験・実機検証 | 1〜1.5 人日 |
| 合計 | 6〜10.5 人日（サーバー側の作業は含まない） |

---

## 5. 工数のまとめ（目安）

| 機能 | 目安 |
|---|---|
| 機能2 接続状況一覧 | 2.5〜4 人日 |
| 機能1 基準点管理と位置表示 | 4.5〜7.5 人日（本体地図への差し替えを行う場合 6.5〜11.5 人日） |
| 機能3 スナップショット共有 | 6〜10.5 人日（サーバー側は含まない） |
| 合計 | 13〜22 人日（機能1で差し替えを行う場合 15〜26 人日） |

---

## 6. リスク・ブロッカーと確認事項

1. **PR #20 と `feat/ios-advance-child` のマージ順**：両方に接続・QR・権限のファイル（`ArtsAccount`・`ArtsQR`・`ArtsRole` など）があり、互いに分岐しています。先に入れる方を決め、後の方で衝突を解消する必要があります。機能3の iPhone 側は、この後に着手するのが安全です。
2. **司令塔が合成の現場だけで動いている**：`CommandTowerHost` は `CommandTowerPreview` の合成の現場を開きます。本物の現場・本物の子機とつなぐ作業の時期を決める必要があります。
3. **地図が仮の画**：`MarksPreviewCanvas` と `PreviewMapProjection` は合成プレビュー用です。機能1の位置表示は、ここの置き換えが中心になります。
4. **`ArtsAdvance` と `SurveyCore` の依存**：`ArtsAdvance` は `SurveyCore` に依存していないため、投影・基準点・補正の型を使うには依存を足すか、本体側で変換して渡すかを決める必要があります。
5. **座標系の情報**：`/board` の `crs` の文字の形と、子機の状態に平面座標が含まれるかは、サーバー側の仕様で確かめる必要があります。
6. **スナップショットの運び方とサーバー側の口**：案A を選ぶ場合、サーバー側に新しい口が要るかを確認する必要があります。
7. **基準点の補正を表示に掛けるか**：測量の運用にかかわるため、captain の考えを先に伺います。
8. **CI の iPad 実行機**：PR #20 では iPad の macOS 実行機が取れず中止になった回があります。UI 試験の結果が出ないときは回し直して確かめます。
9. **QR テストの範囲**：PR #20 の単体テストは通っていますが、iPhone・iPad のシミュレーター UI 試験は実行機の都合で中止になった回があります。QR での現場参加を前提にする機能は、UI 試験と実機での確認を別に行います。
10. **`測量.swiftpm` の写し**：`SurveyApp`・`SurveyCore` を変えたら `scripts/refresh-playground.sh` で写します。

## 7. captain に伺いたいこと

- 3機能の優先順は、本書の推奨（機能2 → 機能1 → 機能3）でよいか。
- スナップショットは、サーバー経由・近くの端末どうし・ファイル共有のどれが現場に合うか。
- 基準点で求めた補正を、司令塔の子機の位置表示に掛けるか。
- 受け取ったスナップショットを、iPhone の座標簿に入れてよいか、見るだけにするか。
