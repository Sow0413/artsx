# ARTSX Standard / Advance 機能境界定義書

- 対象: \`Sow0413/artsx\` \`main\`（作成時点の先頭 \`ed89429\`、2026-12-21 14:37 JST「観測の音」マージ）
- 前提となる PR: #15「Add StoreKit 2 subscription paywall scaffolding」、#18「Release v1.0」（ロックを有効化）、#19「Integrate the iPad Advance command tower into Universal artsx」
- 対象外: 未マージの PR #20「iPhone版に接続・QR・権限を追加」（\`p510/ios-qr-connect\`）。本書では「main に入っていない変更」として参照だけする
- 表記: **【実装済】** は main にコードがあるもの、**【未実装】** はこれから足すもの、**【要判断】** は captain の判断が要るもの

---

## 0. 結論（要約）

1. プランは 3 つ。無料 / Standard（\`artsx_standard\`、¥2,980/月）/ Advance（\`artsx_advance\`、¥7,980/月）。両方とも同じサブスクリプショングループに入り、14 日間の無料体験（\`P2W\`）が付く。Advance は Standard の機能をすべて含む（\`SubscriptionPlan.rank\`、\`PaywallCopy.advanceIncludesStandard\`「Standard のすべてを含みます。」）。
2. 機能の枠は \`PaidFeature.tier\` で決まる。無料 4 機能、Standard 7 機能、Advance は現状 **\`commander\`（iPad 司令塔）の 1 機能だけ**。
3. 新提案の 3 機能（RTK 基準点管理とリアルタイム位置表示の精度向上、複数端末の接続状況一覧、iPad→iPhone スナップショット共有）は、main には**まだ無い**。本書では 3 つとも Advance 限定とし、\`PaidFeature\` に \`tier == .advance\` の項目として足す方針を示す。
4. 依頼にある \`PaywallGate\` という名前の型は、リポジトリには無い。実際の関門は \`EntitlementController\`（アプリ側では \`BillingController.gate\`）で、iPad 司令塔だけは \`CommandTowerAccess\` が別に判定する。
5. いちばん大きい現状の食い違いは次のとおり。\`enforced = true\` で、権利票の署名検証（\`Ed25519TicketVerifier\` の公開鍵が空）と座席同期（\`UnconfiguredSeatSync\`）がまだつながっていない。このため **Standard の有料機能は、購入しても権利票が入るまで開かない**。一方、**iPad 司令塔だけは StoreKit 2 の \`artsx_advance\` 購読があれば開く**。新機能を足すときは、この非対称をどう扱うかを先に決める必要がある。
6. 端末間の連携は、同じ Apple ID の iPhone / iPad なら StoreKit 2 の \`Transaction.currentEntitlements\` で購読状態がそろう。ただし、これは**司令塔の判定にしか使われていない**。Android（Google Play Billing）のコードはこのリポジトリに無く、ストアをまたぐ連携は、サーバーの権利票（\`store\` 欄に \`app_store\` / \`play\`）と座席の仕組みで行う設計になっているが、まだつながっていない。

---

## 1. プランと商品の定義【実装済】

| 項目 | 無料 | Standard | Advance | 根拠 |
| --- | --- | --- | --- | --- |
| \`SubscriptionPlan\` | \`.free\` | \`.standard\` | \`.advance\` | \`SurveyCore/Sources/SurveyCore/BillingCatalog.swift\` |
| 商品 ID | なし | \`artsx_standard\` | \`artsx_advance\` | \`SubscriptionPlan.productID\` |
| 月額 | ¥0 | ¥2,980 | ¥7,980 | \`priceYen\` / \`priceLabel\` |
| \`rank\` | 0 | 1 | 2 | \`rank\`（「Advance は Standard の機能をすべて含む」） |
| StoreKit レベル | — | 2 | 1（最上位） | \`storeKitLevel\` |
| 無料体験 | — | 14 日（\`P2W\`） | 14 日（\`P2W\`） | \`SubscriptionCatalog.trialDays = 14\`、\`trialPeriod = "P2W"\`、\`.storekit\` の \`introductoryOffer\` |
| 課金周期 | — | 月（\`P1M\`） | 月（\`P1M\`） | \`billingPeriod\` |
| 同時に使える端末 | — | 購入 1 件につき 1 台 | 同じ | \`concurrentDevicesPerPurchase = 1\` |
| 移し替え | — | 30 日に 3 回まで | 同じ | \`transfersPerWindow = 3\`、\`transferWindowDays = 30\` |
| ファミリー共有 | — | しない | しない | \`.storekit\` の \`"familyShareable" : false\` |

サブスクリプショングループの名前は、場所によって書き方が違う。

- \`SubscriptionCatalog.groupID = "artsx_plans"\`
- ローカルの StoreKit 設定 \`SurveyApp/Configuration/ArtsxSubscriptions.storekit\`: \`id\` が \`"ARTSX_PLANS"\`、\`name\` が \`"artsx_plans"\`
- 依頼文の \`ARTSX Plans\` という表示名は、リポジトリの中には出てこない。App Store Connect 上の表示名は、本書では確かめていない

PR #19 の説明にもあるとおり、Standard と Advance を同じグループに置くために、iPad 司令塔は別アプリ（\`arts-ws2\`）ではなく Universal の \`com.artshome.artsx\` に入れている。アップグレードとダウングレードは Apple のサブスクリプション管理で切り替える（\`PaywallCopy.groupRule\`）。

---

## 2. Standard・Advance 共通機能（Standard で使える範囲）

### 2.1 無料の範囲（購読なしでも使える）【実装済】

\`PaidFeature.tier == .free\`。期限切れ・保留・返金・失効のあとでも開ける（\`EntitlementController.allows\` の先頭、\`PaywallCopy.freeTierRule\`）。

| \`PaidFeature\` | rawValue | 画面上の名前 |
| --- | --- | --- |
| \`.builtinGNSS\` | \`builtin_gnss\` | 端末の GNSS |
| \`.mapPositionAccuracy\` | \`map_position_accuracy\` | 地図・位置・精度 |
| \`.siteCoordinateBook\` | \`site_coordinate_book\` | 現場と座標簿の閲覧 |
| \`.csvBackup\` | \`csv_backup\` | CSV の書き出し・読み込みとバックアップ |

### 2.2 Standard の範囲（Standard と Advance の両方で使える）【実装済】

\`PaidFeature.tier == .standard\`。\`SubscriptionPlan.includes\` は Standard と Advance のどちらでも true を返す。

| \`PaidFeature\` | rawValue | 画面上の名前 | 主な入口（ロックの確認箇所） |
| --- | --- | --- | --- |
| \`.externalReceiver\` | \`external_receiver\` | 外部受信機 | カタログ上の区分のみ（画面での個別の確認は見当たらない） |
| \`.ntripRTK\` | \`ntrip_rtk\` | NTRIP / RTK | \`MapTabView\` の \`openPaid(.ntripRTK)\`、\`MeasureLogView\` の \`RTKEntryButton\` |
| \`.drawingsOverlay\` | \`drawings_overlay\` | 図面の重ね | \`MapTabView.openDrawing\`、「出す」の図面・縮尺（\`ExportTabView.paidFeature(for:)\`） |
| \`.localization\` | \`localization\` | ローカライズ | 「出す」のローカライズ |
| \`.cadStakeout\` | \`cad_stakeout\` | CAD 測設 | \`MapTabView\` の \`openPaid(.cadStakeout)\`、「出す」の CAD・座標 |
| \`.sima\` | \`sima\` | SIMA | \`ExportTabView\` の書き出し、\`BasicDesk\` の SIMA |
| \`.server\` | \`server\` | サーバー機能 | カタログ上の区分のみ（画面での個別の確認は見当たらない） |

\`.storekit\` の Standard の説明文も同じ範囲を書いている。「外部受信機、NTRIP/RTK、図面の重ね、ローカライズ、CAD測設、SIMA、サーバー。購入1件につき同時に使える端末は1台。14日間の無料体験。」

### 2.3 新提案 3 機能のうち、Standard に残す部分【要判断】

境界をはっきりさせるため、既存の機能を Standard から取り上げないことを原則にする。

- **基準点**: 近くの基準点の表示、同じ点を既定 3 回置く検証、補正値の算出、戻り点検（\`Benchmark\` / \`BenchmarkCampaign\`、\`ControlPoint\`、RTK FIX のあいだだけ記録する \`ControlFixSession\`）は、いまの Standard の機能として残す。Advance にするのは、3 章の「現場全体の基準点の管理」と「精度の向上」の部分だけにする。
- **端末の状態**: 単独の端末で自分の解（FIX / FLOAT / 単独 / CLAS）と精度を見ることは Standard のまま。Advance にするのは、複数の端末をまとめて見る一覧だけにする。
- **データ受け渡し**: 座標簿の CSV 書き出し・読み込みとバックアップは無料の範囲（\`.csvBackup\`）。Advance にするのは、iPad から iPhone へその場でスナップショットを渡す機能だけにする。

---

## 3. Advance 限定機能

### 3.1 既存: iPad 司令塔（\`commander\`）【実装済】

- 区分: \`PaidFeature.commander\`（rawValue \`commander\`）だけが \`tier == .advance\`。画面上の名前は「指揮」。
- 入口: iPad のときだけ地図に「司令塔」ボタンが出る（\`MapTabView\`: \`UIDevice.current.userInterfaceIdiom == .pad\`）。\`SurveyApp.swift\` の \`AppShell.openCommandTower()\` が \`billing.allowsCommander()\` を見て、開けなければ \`PaywallView\` を出す。購入で \`storePlan == .advance\` になると、iPad ではペイウォールを閉じて司令塔を開く。
- 中身: \`ArtsAdvance\` パッケージ（\`ArtsAdvance\` と \`ArtsAdvanceUI\`）。
  - モード: \`Mode.swift\` の \`AppMode\`（standalone / commander / child / locked）。モードはサーバーの \`/v1/me\` で決まり、iPhone は司令塔にならない（\`ModePolicy.decide\` が \`idiom == .pad\` を確かめる）。
  - 司令塔の画面: 測量士ログイン（QR）、現場作成、参加 QR（\`artsx-join:v1:...\`）、参加申請の承認、割り振り、ボード、採否、現場を閉じる（\`Screen\`）。
  - 画面の構成: 左＝現場・子機・申請・点、中＝地図と図面、右＝詳細（\`AdvanceRootView\`）。3 秒ごとにボードを取り、1 秒ごとに灰色表示を進める（\`AdvanceStore\`）。
  - ボード: 子機ごとの札 \`RoverTile\`（R番号、deviceID、緯度経度、方位、解、水平精度、電池、補正元、補正の遅れ、30 秒で灰色、FIX 喪失 60 秒、通信断 180 秒、割当・済み・採用の数）。再割当の候補 \`reassignCandidates\`（\`BoardState.swift\`）。
  - 割り振り: \`AssignmentStore\`。1 つの点は 1 台だけに割り当てる。残りを均等に割る \`splitEvenly\`、移す \`move\`、外す \`unassign\`。保存は版つきで、409 のときは自動で上書きしない。
  - 子機: \`Child\`（コメントに「iPhone・Android と同じ API」とある）。送れなかった観測は \`OfflineQueue\` に貯める。
- 現状の制約: 同梱しているのは合成の現場だけ（\`CommandTowerPreview\`、\`preview.invalid\`）。本番の司令塔サーバーにはまだつながっていない（PR #19 の説明）。

### 3.2 新提案 1: RTK 測量基準点管理とリアルタイム位置表示の精度向上【未実装・Advance 限定】

- ねらい: 司令塔（iPad）で現場の基準点をまとめて管理し、各子機の基準点点検の結果を集めて、現場全体の座標のずれ（補正量）を決める。決めた補正量を子機へ配り、子機とボードのリアルタイム位置表示を現場の基準にそろえる。
- 使う既存の部品: \`ControlPoint\` / \`ControlPointCatalog\`（基準点の型）、\`BenchmarkCampaign\`（複数回の設置の平均・ずれ・収束）、\`ControlFixSession\`（FIX のあいだだけ記録）、\`Commander.adopt\`（計画点の投入と採用）、\`Commander.publishManifest\` / \`loadPack\`（現場パックの版。\`FieldQA.swift\`）、ボードの \`RoverTile.latitude/longitude/horizontalAccuracyMeters\`。
- 境界: 単独端末での基準点検証は Standard のまま（2.3）。複数端末の点検結果を集める、現場全体の補正量を決める、子機へ配る、の 3 つを Advance にする。
- 精度の数値目標は、本書では決めていない【要判断】。

### 3.3 新提案 2: 複数端末の接続状況一覧画面【未実装・Advance 限定】

- ねらい: 「どの端末（R番号・端末名）がどの測点に割り当てられ、いまどの状態か」を 1 画面で見る。
- 使う既存の部品: ボードの \`RoverTile\`（接続の状態、解、補正、割当数・済み数）、\`AssignmentStore.draft\` / \`saved\`（点 → R番号）、\`points(of:)\`、\`orphaned\`（外された子機に付いたままの点）、\`PointListStore\`。いまの司令塔は、左の子機の一覧と点の一覧、割り振りの画面に分かれている。これを端末と測点の対応表（端末 × 受け持ち測点 × 状態）として 1 つにまとめる。
- 境界: Advance 限定。iPad の司令塔の中に置く。

### 3.4 新提案 3: iPad から iPhone への測量データスナップショット共有【未実装・Advance 限定】

- ねらい: 司令塔（iPad）のある時点の現場の状態（計画点、割り振り、観測、採否、基準点の補正量）を 1 つのまとまり（スナップショット）にして、子機の iPhone へ渡す。圏外でも同じ内容を見られるようにする。
- 使う既存の部品: 司令塔サーバー経由の受け渡し（現場パックの版 \`PackRef\`、\`/v1/...\` の API）、近距離の \`NearbyLink\`（MultipeerConnectivity。いまは無線・位置共有・転倒・SOS 用で、測量データの受け渡しには使っていない）、共有シート（README にある iOS 標準の共有）。
- 経路（サーバー経由か、近距離か、ファイル共有か）は未定【要判断】。
- 境界: 送る側（iPad 司令塔）は Advance。受け取る側（iPhone 子機）の扱い【要判断】。子機は自分の契約で現場に参加するので、受け取りまで Advance にすると Standard の子機が受け取れなくなる。案としては、送る操作だけを Advance にし、受け取りは現場に参加している子機なら可とする。

### 3.5 境界の一覧

| 機能 | 無料 | Standard | Advance | main の状態 |
| --- | --- | --- | --- | --- |
| 端末の GNSS、地図・位置・精度、座標簿の閲覧、CSV・バックアップ | ○ | ○ | ○ | 実装済 |
| 外部受信機、NTRIP / RTK、図面の重ね、ローカライズ、CAD 測設、SIMA、サーバー機能 | — | ○ | ○ | 実装済（ロックの確認は一部の入口のみ） |
| 単独端末での基準点検証 | 2.3 のとおり Standard の範囲 | ○ | ○ | 実装済 |
| iPad 司令塔（\`commander\`） | — | — | ○（iPad のみ） | 実装済（合成の現場のみ） |
| RTK 基準点管理とリアルタイム位置表示の精度向上 | — | — | ○ | 未実装 |
| 複数端末の接続状況一覧 | — | — | ○ | 未実装 |
| iPad → iPhone スナップショット共有 | — | — | ○（送る側） | 未実装 |

---

## 4. 機能ロックによる境界の強制

### 4.1 現状の実装【実装済】

**名前について**: 依頼にある \`PaywallGate\` という型は main に無い。関門にあたるのは次の 2 つ。

1. \`EntitlementController\`（\`SurveyCore/Sources/SurveyCore/EntitlementController.swift\`）。アプリでは \`BillingController.gate\` として持つ。
2. \`CommandTowerAccess\`（\`SurveyCore/Sources/SurveyCore/CommandTowerAccess.swift\`）。iPad 司令塔専用。

**\`enforced\`**

- \`EntitlementController.enforced\` の既定は \`true\`（コメント「v1 の既定は \`enforced = true\`」）。PR #15 の時点では既定が \`false\` だったが、その後の v1 リリース（#18）で \`true\` になっている。
- アプリ側は \`BillingController.releaseEnforced\` で決める。Release は常に \`true\`。Debug で起動引数 \`-surveyUITest\` があるときだけ \`false\`（画面試験用）。

**\`EntitlementController.allows(_ feature:at:)\` の判定順**

1. \`feature.tier == .free\` なら true。
2. \`enforced == false\` なら true。
3. 権利票が無い、または \`ticket.grantsPaidAccess(at:)\` が false なら false。
4. \`ticket.plan.includes(feature)\` が false なら false。
5. 権利票の \`features\` が空なら true。空でなければ \`features\` に含まれるときだけ true。

**権利票 \`EntitlementTicket\`**（\`EntitlementTicket.swift\`）

- 欄: \`ver\` \`kid\` \`seat_id\` \`device_id\` \`tenant_id\` \`plan\` \`features\` \`status\` \`store\` \`iat\` \`exp\` \`grace_until\` \`server_time\`。
- \`status\`: active / grace / expired / on_hold / refunded / revoked。active は \`exp\` まで、猶予があれば \`grace_until\` まで開ける。grace は \`grace_until\`（無ければ \`exp\`）まで。
- \`store\`: \`app_store\` / \`play\` / \`none\`。
- 検証: \`Ed25519TicketVerifier\`（CryptoKit）。公開鍵は起動時に渡す作りで、\`BillingController\` は \`rawPublicKeys: [:]\` を渡している。鍵が空なので常に \`.rejected(.verifierNotConfigured)\` になり、**main では権利票が入らない**。
- 座席同期: \`SeatSyncing\` / \`UnconfiguredSeatSync\`。\`refreshTicket()\` は常に \`.notConfigured\` になり、「座席の同期は、サーバー仕様が決まってから接続します。」と出る。
- 時計: \`ServerClockGuard\`。端末の時計が戻ったときはロックせず、\`refreshRequired\` だけを立てる。

**\`CommandTowerAccess.allows(enforced:ticketAllowsCommander:storePlan:)\`**

- \`enforced == false\` なら true。
- \`ticketAllowsCommander\`（= \`gate.allows(.commander)\`）なら true。
- それ以外は \`storePlan == .advance\` のときだけ true。
- 試験 \`EntitlementTests.testCommandTowerOpensForAdvanceStoreKitWhenTicketsAreNotReady\` が、Standard・free・購読なしでは開かないことを確かめている。

**StoreKit 2 側 \`BillingController.storePlan\`**

- \`Transaction.currentEntitlements\` を読み、検証済み・取り消されていない・期限前の取引のうち、いちばん高いプランを入れる。
- コメントのとおり「有料機能を開けるかは権利票側。ここでの購読表示は、Apple ID の状態を見せるだけ」。例外は司令塔だけ。
- 購入は \`product.purchase(options: [.appAccountToken(appAccountToken)])\`。\`appAccountToken\` はインストールごとの UUID（\`InstallTokenStore\`、キーチェーン \`jp.oshiro.survey.entitlement\`、\`ThisDeviceOnly\`）。
- 復元は \`AppStore.sync()\`、管理は \`AppStore.showManageSubscriptions(in:)\`。

### 4.2 現状の食い違い（重要）

| 対象 | 購入後に開くか（権利票がつながっていない現状） | 理由 |
| --- | --- | --- |
| Standard の有料機能 | **開かない** | \`allows\` は権利票だけで判定する。購入後の表示は「購入を受け付けました。権利票の検証ができるまで、有料機能は開きません。」 |
| iPad 司令塔 | **開く**（\`artsx_advance\` の購読があれば） | \`CommandTowerAccess\` が \`storePlan == .advance\` を許す |
| ロックの確認が無い入口 | — | \`.externalReceiver\` と \`.server\` は、画面で \`gate.allows\` を呼んでいる箇所が見当たらない |

このため、いま TestFlight / Sandbox で Advance を買った iPad は司令塔を開けるが、Standard の RTK などは開けない。新機能を足す前に、Standard 側も司令塔と同じく StoreKit の購読で開けるようにするか、権利票の接続を先に済ませるかを決める必要がある【要判断】。

### 4.3 Advance 限定機能を安全に守るための拡張方針【未実装】

1. **機能の追加**: \`PaidFeature\` に次の 3 つを足し、\`tier\` を \`.advance\` にする。
   - \`rtkControlManagement = "rtk_control_management"\`（3.2）
   - \`deviceOverview = "device_overview"\`（3.3）
   - \`snapshotShare = "snapshot_share"\`（3.4）
   - \`PaywallCopy.featureName\` と日本語・英語の名前、\`auditText\` にも足す。権利票の \`features\` は知らない文字列を読み飛ばす（\`compactMap\`）ので、古いアプリは新しい項目を無視するだけで壊れない。
2. **判定を 1 か所にまとめる**: \`CommandTowerAccess\` を、Advance 限定機能すべてに使える \`AdvanceAccess\`（仮の名前）へ広げる。
   - 入力は \`enforced\`、\`gate.allows(feature)\`、\`storePlan\`、機能。
   - \`feature.tier == .advance\` のときは、権利票が Advance を許すか、または \`storePlan == .advance\` のときだけ true。
   - Standard の機能についても、同じ考え方で \`storePlan\` が \`.standard\` か \`.advance\` なら許すかを決め、4.2 の食い違いをなくす。
   - 権利票がつながったあとは、サーバーの判断（権利票）を優先し、StoreKit の購読は権利票が取れないときの控え（オフラインの猶予つき）にする。
3. **画面だけでなく処理の入口でも止める**: ボタンを隠すだけでは、別の経路（ディープリンク、起動引数、子機からの要求）から入れる。次の 3 段で止める。
   - 入口: iPad の「司令塔」ボタンと同じく、押したときに判定してペイウォールを出す。
   - 画面の根: \`CommandTowerHost\` を出す直前にもう一度判定する。
   - 処理: 保存・送信・共有の処理（割り振りの保存、補正量の配信、スナップショットの送信）の直前に判定し、権利が無ければ何も送らない。
4. **サーバー側でも確かめる**: 司令塔の API は、サーバーが席と契約を見て 403 を返す作り（\`Mode.swift\` の \`.forbidden\`、「端末の契約（スタンダード）が無い」）。新しい Advance 機能のサーバー処理も、同じようにサーバー側で Advance を確かめる。
5. **有料機能を開ける別の道を作らない**: 自前のコードや QR で有料機能を開ける仕組みは置かない（Apple 3.1.1。PR #20 の説明にも同じ方針がある）。
6. **試験**: \`EntitlementTests\` に次を足す。
   - 新しい 3 機能が \`tier == .advance\` であること。
   - Standard の権利票・Standard の購読では開かないこと。
   - Advance の権利票、または Advance の購読で開くこと。
   - \`enforced == false\` の Debug 画面試験では開くこと。
   - iPad UI 試験（\`SurveyUITests/CommandTowerLayoutTests.swift\`）と同じ形で、一覧画面とスナップショットの入口の表示を確かめる。

---

## 5. iPhone・iPad・Android 間のサブスクリプション状態の連携

### 5.1 前提となる決まり【実装済の文言】

- 「購入1件につき、同時に使える端末は1台です。」（\`deviceRule\`、\`concurrentDevicesPerPurchase = 1\`）。コメントに「ローバーの台数ではない」とある。
- 「端末やストアをまたぐ移し替えは、30日につき3回までです。」（\`transferRule\`）。
- 「Standard と Advance は同じサブスクリプショングループです。…Apple のサブスクリプション管理で切り替えます。」（\`groupRule\`）。
- 支払いは App Store の中だけで完結し、ほかの支払い先へは案内しない（\`paymentRule\`）。

### 5.2 iPhone と iPad（同じ Apple ID）【一部実装済】

- StoreKit 2 は、同じ Apple ID の端末どうしで \`Transaction.currentEntitlements\` をそろえる。\`BillingController.refreshStorePlan()\` がこれを読むので、iPhone で買った Advance は iPad の \`storePlan\` にも出る【実装済】。
- ただし \`storePlan\` を使うのは、ペイウォールの「この Apple ID の購読」の表示と、\`CommandTowerAccess\` だけ。Standard の機能の判定には使われない（4.2）。
- 起動時にはストアへ問い合わせない（署名なしの UI 試験でサインインを出さないため）。読み込みは、ペイウォールを開いたとき（\`PaywallView\` の \`.task\` → \`activate()\`）と、iPad で司令塔を開こうとしたとき（\`openCommandTower()\`）だけ。\`Transaction.updates\` の監視も、このとき初めて始まる。そのため、起動しただけでは別端末での購入や解約が反映されないことがある。
- \`appAccountToken\` はインストールごとで、\`ThisDeviceOnly\` のため iCloud キーチェーンでも同期されない。iPhone と iPad は別の token を持つ。座席を端末に結びつけるサーバー側では、同じ契約者の別端末として扱う必要がある。
- 「同時に 1 台」の決まりを端末どうしで守る仕組み（座席の取り合い）は、\`SeatSyncing\` がまだつながっていないので動いていない。

### 5.3 Android（Google Play Billing）【未実装】

- このリポジトリに Android のアプリや Google Play Billing のコードは無い。\`ArtsAdvance\` の \`Child\` に「子機（iPhone・Android と同じ API）」というコメントがあり、Android は子機として同じサーバー API を使う想定だと読める。
- 権利票には \`store: play\` があり、サーバーが Play の購入を確かめて同じ形の権利票を出す設計になっている。
- \`BillingCatalog.swift\` の冒頭に「App Store / Play で同じ ID を使う購読カタログ」とあるので、Play でも \`artsx_standard\` / \`artsx_advance\` を使う想定と読める。Play 側の商品設定は本書では確かめていない。

### 5.4 サーバー側の検証と座席【設計のみ・未接続】

想定されている流れ（コードにある部品から読める範囲）:

1. アプリが \`appAccountToken\`（インストールごとの UUID）を付けて購入する。
2. アプリが \`SeatSyncRequest\`（\`appAccountToken\`、\`deviceId\`、\`seatId\`、\`tenantId\`、\`store\`）で \`SeatSyncing.fetchTicket\` を呼ぶ。
3. サーバーがストアの購入を確かめ、座席を割り当て、Ed25519 で署名した権利票を返す。
4. アプリが \`Ed25519TicketVerifier\` で署名を確かめ、\`EntitlementController.ingest\` で入れる。
5. 以後は権利票の \`plan\` / \`features\` / \`status\` で機能を判定する。

現状は、2 が \`UnconfiguredSeatSync\`、4 の公開鍵が空なので、この流れはどこも動いていない。

未マージの PR #20 は、この部分を次のように変える内容になっている（説明文による。main には入っていない）。

- 購入時の \`appAccountToken\` に、サーバーから受け取った契約者の印を付ける。
- 購入後に Apple の署名つき取引（JWS）をサーバーへ送る。
- 購入を復元したときは席を移し替える。圏外でも 7 日間は使える。
- 立場の帯（お試し、スタンダード、アドバンス、社員、管理者、席なし）をサーバーの値で出す。
- 説明には「利用券には署名がありません」ともあり、main の Ed25519 署名つき権利票の設計とは方式が違う。どちらにそろえるかは決める必要がある【要判断】。

### 5.5 場合ごとの扱いと、いまの差

| 場合 | 望ましい扱い | main の現状 | 今後の対応 |
| --- | --- | --- | --- |
| iPhone で Standard、iPad で司令塔（同じ Apple ID） | iPad が Advance なら司令塔を開ける | Advance なら開ける（\`storePlan\`） | そのまま。権利票がつながったら権利票を優先 |
| iPhone と iPad を同時に使う | 購入 1 件につき同時 1 台 | 同時利用を制限する仕組みが無い | サーバーの座席で、使う端末を 1 台に決める |
| iPad を機種変更 | 移し替えは 30 日に 3 回まで | 数える仕組みが無い | サーバーで移し替えの回数を数える |
| Apple で買った契約を Android で使う / その逆 | ストアをまたいで同じプランを使える。移し替えの上限は同じ | Android 側のコードが無い。権利票の \`store\` 欄だけ用意されている | サーバーで Apple と Play の購入を 1 つの契約者にまとめ、同じ権利票を出す |
| Android の子機が現場に参加 | 子機は自分の契約で参加する | 子機 API のクライアント（\`Child\`）はある。課金は無い | Android アプリ側で Play Billing と権利票の受け取りを作る |
| 圏外 | 権利票の期限と猶予のあいだは使える | 権利票が無いので、Standard の有料機能は開かない。司令塔は StoreKit の控えで開ける | 権利票を端末に保存し、期限と猶予で判定する |
| 解約・返金・保留 | 有料機能を閉じ、無料の範囲は残す | 権利票の \`status\` で判定する設計。StoreKit 側は \`revocationDate\` と期限を見る | サーバー通知（App Store Server Notifications / Play RTDN）で権利票を更新する |

### 5.6 連携の確認項目【未実装】

- 同じ Apple ID の iPhone で Advance を買い、iPad で司令塔が開くこと。逆向きも同じ。
- Standard を買った iPad で、司令塔と新しい 3 機能が開かないこと。
- アップグレード（Standard → Advance）の直後に、Advance の機能が開くこと。ダウングレードの予約中は、期間の終わりまで Advance のままであること。
- 失効・返金のあと、Advance の機能が閉じ、無料の範囲（座標簿の閲覧、CSV）が残ること。
- 権利票がつながったあと、2 台目の端末が座席を取ろうとしたときの表示。

---

## 6. 見つかった実装上の差（まとめ）

1. \`PaywallGate\` という型は無い。関門は \`EntitlementController\` と \`CommandTowerAccess\`。
2. 権利票の検証鍵が空で、座席同期も未接続。\`enforced = true\` なので、**Standard の有料機能は購入しても開かない**。
3. iPad 司令塔だけは StoreKit 2 の \`artsx_advance\` で開く。Standard と Advance で判定のしかたがそろっていない。
4. \`PaidFeature\` の Advance は \`commander\` だけ。新しい 3 機能の項目はまだ無い。
5. \`.externalReceiver\` と \`.server\` は、画面でロックを確かめている箇所が見当たらない。
6. 起動時にはストアへ問い合わせず、\`Transaction.updates\` の監視もペイウォールか司令塔を開くまで始まらない。
7. \`appAccountToken\` はインストールごとで、端末どうしで共有されない。
8. Android / Google Play Billing のコードはこのリポジトリに無い。
9. 司令塔は合成の現場だけで、本番のサーバーにはつながっていない。
10. サブスクリプショングループの表記が \`artsx_plans\` / \`ARTSX_PLANS\` で揺れている。App Store Connect の表示名は未確認。
11. \`project.yml\` の \`PRODUCT_BUNDLE_IDENTIFIER\` は \`jp.oshiro.survey\` だが、CI は既定で \`com.artshome.artsx\` を使う。本書の主題ではないが、配信の確認のときに注意する。

## 7. captain に決めていただきたいこと

1. 権利票がつながるまでのあいだ、Standard の機能も StoreKit の購読で開けるようにするか（4.2）。
2. 新しい 3 機能を Advance 限定とすることでよいか。とくに、スナップショットを受け取る iPhone 子機に Advance を求めるか（3.4）。
3. 権利票の方式を、main の Ed25519 署名つき権利票と、PR #20 の署名なしの利用券のどちらにそろえるか（5.4）。
4. 基準点管理と位置表示の「精度向上」の数値目標（3.2）。
