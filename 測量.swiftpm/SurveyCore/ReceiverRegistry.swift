import Foundation

/// 国土地理院に登録された GNSS 測量機。級|登録番号|申請者|機種名。
/// 出典: https://www.gsi.go.jp/common/000255734.pdf （1級、令和8年12月3日更新）
///       https://www.gsi.go.jp/common/000255733.pdf （2級、令和8年1月16日更新）
/// 登録は性能基準の証明で、アーツX につながることは示さない。つながるかは ReceiverProfile が決める。
enum ReceiverRegistry {
    /// 固定局（基準局）専用の機種。測る人が持ち歩く機械ではないので、選ぶ一覧に出さない。
    /// 区分の根拠は「地理院登録_GNSS受信機一覧_区分つき」。用途が分からない機種は外していない。
    static let fixedStations: Set<String> = [
        "gsi-1-253", "gsi-1-237", "gsi-1-222", "gsi-1-217", "gsi-1-213", "gsi-1-202",
        "gsi-1-195", "gsi-1-184", "gsi-1-179", "gsi-1-172", "gsi-1-131", "gsi-1-130",
        "gsi-1-109", "gsi-1-108", "gsi-1-100", "gsi-1-99", "gsi-1-70", "gsi-1-64",
        "gsi-1-63", "gsi-1-60", "gsi-1-51"
    ]

    static let table = """
    1|264|トプコン|HiPer XR
    1|263|トプコン|GRX5
    1|262|小泉測機製作所|V500
    1|261|ジオサーフ|Jupiter
    1|260|ジオサーフ|T100
    1|259|Pix4D|Reach RS3
    1|258|CHC NAVIGATION JAPAN|CHC I89
    1|257|CHC NAVIGATION JAPAN|CHC P2
    1|256|ニコン・トリンブル|Trimble R750-2
    1|255|ジオサーフ|Venus
    1|254|ニコン・トリンブル|Trimble R980
    1|253|CHC NAVIGATION JAPAN|CHC P5
    1|252|TIアサヒ|PENTAX GX2-L
    1|251|TIアサヒ|PENTAX GX2-C
    1|250|TIアサヒ|PENTAX GX2-A
    1|249|ジオサーフ|Mars
    1|248|CHC NAVIGATION JAPAN|CHC I93
    1|247|イネーブラー|DELTA-3S
    1|246|TJMデザイン|TGN-V20T
    1|245|ライカジオシステムズ|GS05
    1|244|ニコン・トリンブル|Trimble R780-2
    1|243|hemitech|ST161
    1|242|ニコン・トリンブル|Trimble R580
    1|241|セプテントリオ|AsteRx SB3 Pro+
    1|240|マイゾックス|GEO WALKER PRO
    1|238|小泉測機製作所|vRTK
    1|237|小泉測機製作所|Vnet8
    1|236|トプコン|HiPer CR
    1|235|ビズステーション|RZS.D
    1|234|セプテントリオ|AsteRx U3
    1|233|ニコン・トリンブル|Trimble BX992 (BD992)
    1|232|ニコン・トリンブル|Trimble R780
    1|231|TIアサヒ|G7N
    1|230|ニコン・トリンブル|Trimble R750
    1|229|グレートスター ジャパン|T300
    1|228|小泉測機製作所|V200
    1|227|ビズステーション|RWX.DC
    1|226|アカサカテック|CS Mate PRO
    1|225|Rika|SURV05
    1|224|ビズステーション|RWP
    1|223|ビズステーション|RWX
    1|222|イネーブラー|AsteRx SB Pro Base
    1|221|カナデビア|NetSurv RE-α
    1|219|hemitech|MG10S
    1|218|hemitech|G970II Pro
    1|217|丸文|PolaRx5e
    1|216|ライカジオシステムズ|GS18
    1|215|ライカジオシステムズ|GS10
    1|213|イネーブラー|AsteRx SB Pro Base
    1|212|トプコン|GRX3
    1|211|トプコン|HiPer VR
    1|210|ニコン・トリンブル|SP85
    1|209|ニコン・トリンブル|Trimble R12i
    1|208|小泉測機製作所|V100-2
    1|207|TIアサヒ|G6J2
    1|206|ライカジオシステムズ|GS18I
    1|204|ニコン・トリンブル|Trimble R12
    1|203|小泉測機製作所|iRTK5x
    1|202|ライカジオシステムズ|GR50
    1|201|ライカジオシステムズ|GS07
    1|200|ニコン・トリンブル|Trimble R10-Model2
    1|199|マゼランシステムズジャパン|MJ-3008-GM4-QZS
    1|198|TIアサヒ|G6J
    1|197|ニコン・トリンブル|Trimble SPS986
    1|196|ニコン・トリンブル|Trimble R4s
    1|195|ニコン・トリンブル|Trimble Alloy
    1|194|ライカジオシステムズ|Viva GNSS GS16
    1|193|ライカジオシステムズ|Viva GNSS GS18T
    1|192|トプコン|HiPer HR
    1|191|トプコン|GCX3
    1|190|イネーブラー|DELTA-3N
    1|189|小泉測機製作所|V100
    1|188|小泉測機製作所|V90 plus
    1|187|TIアサヒ|G6Ni
    1|186|ニコン・トリンブル|SP80
    1|185|ニコン・トリンブル|Trimble R2
    1|184|イネーブラー|PolaRx5
    1|183|イネーブラー|SIGMA-3N
    1|182|トプコン|SokkiaATLAS
    1|181|トプコン|GR-5
    1|180|イネーブラー|AsteRx-U
    1|179|トプコン|GNR5
    1|178|イネーブラー|DELTA-3
    1|177|ニコン・トリンブル|Trimble R9s
    1|176|トプコン|GCX2
    1|175|トプコン|HiPerSR
    1|174|ニコン・トリンブル|Trimble R8s
    1|173|TIアサヒ|G3100-R2
    1|172|トプコン|NET-G5
    1|171|ライカジオシステムズ|Viva GNSS GS14
    1|170|トプコン|GB-3GGDE
    1|169|トプコン|GB-3GDE
    1|168|トプコン|GB-3GD
    1|167|カナデビア|NetSurvRE
    1|166|hemitech|R330
    1|165|hemitech|A325
    1|164|hemitech|S320
    1|163|トプコン|LZ-R5
    1|162|トプコン|LZ-S5
    1|161|トプコン|HiPerV GGDM-D
    1|160|トプコン|HiPerV GDM-D
    1|159|トプコン|GRX2 GGDM-D
    1|158|トプコン|GRX2 GDM-D
    1|157|トプコン|GB-3GGD
    1|156|トプコン|GRX2 GDM
    1|155|トプコン|GRX2 GGD
    1|154|トプコン|GRX2 GD
    1|153|トプコン|HiPerV GDM
    1|152|トプコン|HiPerV GGD
    1|151|トプコン|HiPerV GD
    1|150|トプコン|GRX2 GGDM
    1|149|トプコン|HiPerV GGDM
    1|148|ニコン・トリンブル|Trimble R6-Model4
    1|147|ニコン・トリンブル|Trimble R4-Model3
    1|146|ニコン・トリンブル|Trimble R8-Model4
    1|145|ニコン・トリンブル|Trimble SPS985
    1|144|ニコン・トリンブル|Trimble R10
    1|143|イネーブラー|DELTA-G3D
    1|142|ライカジオシステムズ|Viva GNSS GS08plus
    1|141|ニコン・トリンブル|Trimble SPS855
    1|140|TIアサヒ|G3100-R1
    1|139|TIアサヒ|SMT-888 3G
    1|137|ニコン・トリンブル|Trimble R6-Model3
    1|136|ニコン・トリンブル|Trimble R4-Model2
    1|135|ニコン・トリンブル|Trimble SPS852
    1|134|トプコン|GRS-1GDNT
    1|133|トプコン|GRS-1GGDNT
    1|132|ライカジオシステムズ|Viva GNSS GS08
    1|131|ニコン・トリンブル|NetR9
    1|130|トプコン|NET-G3A
    1|129|ニコン・トリンブル|Trimble SPS882
    1|128|トプコン|HiPerII GGD
    1|127|トプコン|HiPerII GDM
    1|126|トプコン|HiPerII GGDM
    1|125|トプコン|HiPerII GD
    1|124|ライカジオシステムズ|Viva GNSS GS09
    1|123|ライカジオシステムズ|Viva GNSS GS10
    1|122|ライカジオシステムズ|Viva GNSS GS15
    1|121|ニコン・トリンブル|Trimble R5
    1|120|ソキア・トプコン|GRX1 GGD
    1|119|ソキア・トプコン|GRX1 GD
    1|118|ソキア・トプコン|GRX1 GDM
    1|117|ソキア・トプコン|GRX1 GGDM
    1|116|ニコン・トリンブル|Trimble R6-Model2
    1|115|ニコン・トリンブル|Trimble R4
    1|114|ニコン・トリンブル|Trimble R8-Model3
    1|113|トプコン|GRS-1GDN
    1|112|トプコン|GRS-1GGDN
    1|111|ニコン・トリンブル|Trimble SPS881
    1|110|イネーブラー|DELTA-G3T
    1|109|ライカジオシステムズ|GPS1200+ GRX1200+
    1|108|ライカジオシステムズ|GPS1200+ GRX1200+GNSS
    1|107|ライカジオシステムズ|GPS1200+ GX1220+
    1|106|ライカジオシステムズ|GPS1200+ GX1220+GNSS
    1|105|ライカジオシステムズ|GPS1200+ GX1230+
    1|104|ライカジオシステムズ|GPS1200+ GX1230+GNSS
    1|103|ライカジオシステムズ|GPS1200+ ATX1230+GNSS
    1|102|ニコン・トリンブル|Trimble 5700Ⅱ
    1|101|ニコン・トリンブル|Trimble 5800Ⅱ
    1|100|ニコン・トリンブル|NetR8
    1|99|ニコン・トリンブル|NetR5
    1|91|ニコン・トリンブル|Trimble R7 GNSS
    1|87|ニコン・トリンブル|Trimble R8 GNSS
    1|86|ニコン・トリンブル|Trimble R6
    1|84|ライカジオシステムズ|GPS1200 ATX1230GG
    1|83|ライカジオシステムズ|GPS1200 GX1230GG
    1|82|ライカジオシステムズ|GPS1200 ATX1230
    1|79|ライカジオシステムズ|GPS1200 GTX1230
    1|70|ニコン・トリンブル|NetRS (Zephyr)
    1|64|ライカジオシステムズ|GPS1200 GRX1200 Pro
    1|63|ライカジオシステムズ|GPS1200 GRX1200
    1|62|ライカジオシステムズ|GPS1200 GX1220
    1|61|ライカジオシステムズ|GPS1200 GX1230
    1|60|ニコン・トリンブル|NetRS (Zephyr Geodetic)
    1|51|ニコン・トリンブル|NetRS (Choke Ring)
    1|33|DXアンテナ|Ashtech Z-Xtreme
    1|32|DXアンテナ|Ashtech Z-12 CGRS
    1|31|DXアンテナ|Ashtech μZ-CGRS
    1|5|丸文|Mini-Mac TM 2816
    2|61|エアロセンス|AEROBOマーカー (AS-GM01)
    2|59|ニコン・トリンブル|Trimble R8s
    2|58|トプコン|GRX2 GG
    2|57|トプコン|HiPerV GG
    2|54|トプコン|HiPerII GG
    2|53|ライカジオシステムズ|Viva GNSS GS10 (L2なし)
    2|52|ライカジオシステムズ|Viva GNSS GS15 (L2なし)
    2|51|ソキア・トプコン|GRX1 GG
    2|50|ニコン・トリンブル|Trimble 5700Ⅱ L1
    2|49|トプコン|GRS-1GG
    2|48|ライカジオシステムズ|GPS1200+ GX1210+
    2|45|ライカジオシステムズ|GPS1200 GX1210
    2|37|ライカジオシステムズ|GPS1200
    """
}
