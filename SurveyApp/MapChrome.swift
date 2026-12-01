import SwiftUI
import SurveyCore

struct AccuracyBadgeView: View {
    let badge: AccuracyBadgeModel
    var stage: PositionStage?
    var compact = false

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(badge.tone.mark)
                .frame(width: compact ? 14 : 16, height: compact ? 14 : 16)
            if compact {
                Text(compactLine)
                    .font(SurveyType(22, .heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(badge.solutionLabel)
                            .font(SurveyType(15, .heavy))
                            .foregroundStyle(chipInk)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(badge.tone.mark, in: Capsule())
                        if let stage {
                            Text("段階\(stage.rawValue)")
                                .font(SurveyType(13, .heavy))
                                .foregroundStyle(SurveyColor.muted)
                        }
                    }
                    Text(badge.text)
                        .font(SurveyType(20, .heavy))
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    if !badge.caution.isEmpty {
                        Text(badge.caution)
                            .font(SurveyType(13, .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !badge.guidance.isEmpty {
                        Text(badge.guidance)
                            .font(SurveyType(14, .heavy))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, compact ? 12 : 14)
        .padding(.vertical, compact ? 6 : 12)
        .frame(maxWidth: .infinity, minHeight: compact ? 0 : OutdoorContrast.primaryPoints, alignment: .leading)
        .foregroundStyle(badge.tone.tint)
        .background(badge.tone.badgeBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(SurveyColor.line, lineWidth: SurveyColor.stroke)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("accuracy-badge")
        .accessibilityLabel(badge.accessibilityText)
    }

    /// 解の名前は一度だけ。例: FLOAT 約12cm 段階1
    private var compactLine: String {
        let raw = badge.text.split(separator: "　", maxSplits: 1, omittingEmptySubsequences: false)
        let magnitude = raw.count > 1 ? String(raw[1]) : badge.text
        let name = badge.solutionLabel == "—" ? "" : badge.solutionLabel
        let body: String
        if name.isEmpty || magnitude.hasPrefix(name) {
            body = magnitude
        } else {
            body = "\(name) \(magnitude)"
        }
        guard let stage else { return body }
        return "\(body) 段階\(stage.rawValue)"
    }

    /// 黄地は黒文字。赤と緑の原色地は白文字。
    private var chipInk: Color {
        switch badge.tone {
        case .amber, .yellow: return SurveyColor.color(OutdoorContrast.black)
        case .red, .green, .grey: return SurveyColor.onAccent
        }
    }
}

struct SurveyTabBar: View {
    @Binding var selection: FieldTab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(FieldTab.bar) { tab in
                Button {
                    selection = tab
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.symbol)
                            .font(SurveyType(24, .semibold))
                        Text(tab.title)
                            .font(SurveyType(14, .bold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 68)
                    .foregroundStyle(selection == tab ? SurveyColor.text : SurveyColor.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityIdentifier("tab-\(tab.rawValue)")
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        .background(SurveyColor.bar)
        .overlay(alignment: .top) {
            Rectangle().fill(SurveyColor.line).frame(height: SurveyColor.stroke)
        }
    }
}

struct PlaceholderTabView: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(SurveyType(28, .heavy))
            Text(message)
                .font(SurveyType(18, .semibold))
                .foregroundStyle(SurveyColor.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SurveyColor.background)
    }
}

struct LocationPanel: View {
    let reading: PositionReading
    var note: String? = nil
    var statureNotice: String? = nil
    var onStature: (() -> Void)? = nil
    var showsLevel = false
    var levelTilt: Double? = nil
    var onRecord: (() -> Void)? = nil
    var onGCP: (() -> Void)? = nil
    var gcpEnabled = false
    var rawStatus: String? = nil
    /// 記録の途中（下レーザーの距離待ち）。ボタンを止めて「測っています」を出す。
    var recording = false
    /// 記録の前に見せる「現場・系・受信機・高さ」。
    var setup: RecordSetup.Line? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("現在地")
                .font(SurveyType(13, .heavy))
                .foregroundStyle(SurveyColor.muted)
            if let position = reading.position, position.isPlottable {
                Text("\(CoordinateText.latitude(position.latitudeDegrees))  \(CoordinateText.longitude(position.longitudeDegrees))")
                    .font(SurveyType(20, .heavy, mono: true))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(CoordinateText.ellipsoidalHeight(position.ellipsoidalHeightMeters))
                        .accessibilityIdentifier("height-ellipsoid")
                    Text(CoordinateText.orthometricHeight(nil))
                        .accessibilityIdentifier("height-orthometric")
                    Text(accuracyText(position))
                }
                .font(SurveyType(16, .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                if let statureNotice {
                    Button(action: { onStature?() }) {
                        Text(statureNotice)
                            .font(SurveyType(22, .heavy))
                            .frame(maxWidth: .infinity, minHeight: OutdoorContrast.primaryPoints, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .disabled(onStature == nil)
                }
                if showsLevel {
                    LevelBubble(tiltRadians: levelTilt)
                }
                if let note {
                    Text(note)
                        .font(SurveyType(13, .heavy))
                        .foregroundStyle(SurveyColor.blue)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Text("\(CoordinateText.previewNote)　\(CoordinateText.storageNote)")
                    .font(SurveyType(12, .medium))
                    .foregroundStyle(SurveyColor.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let warning = warningText {
                    Text(warning)
                        .font(SurveyType(15, .bold))
                        .foregroundStyle(SurveyColor.amber)
                }
                if let rawStatus {
                    Text(rawStatus)
                        .font(SurveyType(22, .heavy))
                        .foregroundStyle(SurveyColor.amber)
                        .accessibilityIdentifier("raw-status")
                }
                recordButtons
            } else {
                Text(emptyTitle)
                    .font(SurveyType(22, .heavy))
                Text(emptyDetail)
                    .font(SurveyType(16, .semibold))
                    .foregroundStyle(SurveyColor.amber)
                    .fixedSize(horizontal: false, vertical: true)
                if showsLevel {
                    LevelBubble(tiltRadians: levelTilt)
                }
                recordButtons
            }
        }
        .foregroundStyle(SurveyColor.text)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SurveyColor.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(SurveyColor.line, lineWidth: SurveyColor.stroke)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("location-panel")
    }

    @ViewBuilder
    private var recordButtons: some View {
        if let setup, onRecord != nil {
            Text(setup.text)
                .font(SurveyType(13, .heavy))
                .foregroundStyle(setup.caution ? SurveyColor.amber : SurveyColor.muted)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .accessibilityIdentifier("record-setup")
        }
        if onRecord != nil || onGCP != nil {
            HStack(spacing: 8) {
                Button(action: { onRecord?() }) {
                    Text(recording ? "測っています…" : "記録")
                        .font(SurveyType(18, .heavy))
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .background(SurveyColor.blue)
                        .foregroundStyle(SurveyColor.onAccent)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(recording)
                .accessibilityIdentifier("map-record")
                Button(action: { onGCP?() }) {
                    Text("GCP")
                        .font(SurveyType(18, .heavy))
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(gcpEnabled ? SurveyColor.green : Color(white: 0.78))
                        .foregroundStyle(gcpEnabled ? SurveyColor.onAccent : Color(white: 0.42))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!gcpEnabled)
                .accessibilityIdentifier("basic-gcp")
            }
            .padding(.top, 4)
        }
    }

    private func accuracyText(_ position: GeodeticPosition) -> String {
        guard position.hasValidHorizontalAccuracy else { return "精度不明" }
        return CoordinateText.accuracyMeters(position.horizontalAccuracyMeters)
    }

    private var warningText: String? {
        switch reading.availability {
        case .available:
            return nil
        case .waiting:
            return "位置を取得しています"
        case .denied:
            return "位置情報を許可してください"
        case .unavailable:
            return "直前の位置です"
        }
    }

    private var emptyTitle: String {
        switch reading.availability {
        case .denied:
            return "位置情報を許可してください"
        case .unavailable:
            return "位置を取得できません"
        case .waiting, .available:
            return "位置を取得中"
        }
    }

    private var emptyDetail: String {
        switch reading.availability {
        case .denied:
            return "iPhone の設定で、このアプリの位置情報を許可すると現在地が出ます。"
        case .unavailable:
            return "空の見える場所でもう一度待ってください。"
        case .waiting, .available:
            return "iPhone GPS の段階0です。数mの下見に使います。"
        }
    }
}

struct DownloadBar: View {
    let message: String
    let isDownloading: Bool
    let onSave: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(action: onSave) {
                    Text(isDownloading ? message : "この範囲を保存")
                        .font(SurveyType(18, .heavy))
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .padding(.horizontal, 12)
                        .background(isDownloading ? SurveyColor.card : SurveyColor.blue)
                        .foregroundStyle(SurveyColor.text)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isDownloading)
                .accessibilityLabel(isDownloading ? message : "この範囲を保存")
                if isDownloading {
                    Button(action: onCancel) {
                        Text("中止")
                            .font(SurveyType(18, .heavy))
                            .frame(minWidth: 88, minHeight: 64)
                            .background(SurveyColor.card)
                            .foregroundStyle(SurveyColor.text)
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(SurveyColor.line, lineWidth: 2)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("保存を中止")
                }
            }
            if !isDownloading {
                Text(message)
                    .font(SurveyType(14, .semibold))
                    .foregroundStyle(message.contains("広すぎ") || message.contains("できません") ? SurveyColor.amber : SurveyColor.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// 地理院タイルの出典。利用規約で表示は要るが、測量の邪魔をしない大きさに固定する（屋外表示の拡大を受けない）。
struct AttributionLabel: View {
    var body: some View {
        Text("\(GSITileCatalog.attribution)｜\(GSITileCatalog.sourceCredit)")
            .font(.system(size: 9, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(Color.black.opacity(0.75))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(Color.white.opacity(0.6), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
            .accessibilityLabel("\(GSITileCatalog.attribution)。\(GSITileCatalog.sourceCredit)")
    }
}

struct RecenterButton: View {
    let following: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: following ? "location.fill" : "location")
                .font(SurveyType(22, .bold))
                .frame(width: 60, height: 60)
                .background(Color.white, in: Circle())
                .foregroundStyle(Color.black)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("現在地へ")
    }
}
