import SwiftUI
import SurveyCore
#if canImport(UIKit)
import UIKit
#endif

/// 内蔵 GNSS の画面上の呼び名。iPad では iPhone と出さない。
enum BuiltinGNSSCopy {
    static var deviceName: String {
        #if canImport(UIKit)
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad GPS" : "iPhone GPS"
        #else
        "iPhone GPS"
        #endif
    }

    static var settingsDeviceName: String {
        #if canImport(UIKit)
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #else
        "iPhone"
        #endif
    }
}

/// 地図の上に載せる操作の最小サイズ。RTK ボタンが基準で、これより縮めない。
enum MapChromeMetrics {
    static let tap: CGFloat = 44
}

extension View {
    func mapGlassPlate(corner: CGFloat = 8, fill: Color = SurveyColor.mapGlass) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .stroke(SurveyColor.mapGlassStroke, lineWidth: SurveyColor.mapStrokeWidth)
            )
    }
}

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
                    .font(SurveyType(15, .heavy))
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
        .padding(.horizontal, compact ? 8 : 14)
        .padding(.vertical, compact ? 4 : 12)
        .frame(maxWidth: .infinity, minHeight: compact ? MapChromeMetrics.tap : OutdoorContrast.primaryPoints, alignment: .leading)
        .foregroundStyle(badge.tone.tint)
        .background(
            compact ? AnyShapeStyle(SurveyColor.mapGlass) : AnyShapeStyle(badge.tone.badgeBackground),
            in: RoundedRectangle(cornerRadius: compact ? 10 : 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: compact ? 10 : 16, style: .continuous)
                .stroke(compact ? SurveyColor.mapGlassStroke : SurveyColor.line, lineWidth: compact ? SurveyColor.mapStrokeWidth : SurveyColor.stroke)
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
                    VStack(spacing: 1) {
                        Image(systemName: tab.symbol)
                            .font(SurveyType(16, .semibold))
                        Text(tab.title)
                            .font(SurveyType(11, .bold))
                    }
                    .frame(maxWidth: .infinity, minHeight: MapChromeMetrics.tap)
                    .contentShape(Rectangle())
                    .foregroundStyle(selection == tab ? SurveyColor.text : SurveyColor.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityIdentifier("tab-\(tab.rawValue)")
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        .background(SurveyColor.mapGlass)
        .overlay(alignment: .top) {
            Rectangle().fill(SurveyColor.mapGlassStroke).frame(height: SurveyColor.mapStrokeWidth)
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
    var poleLine: String? = nil
    var poleMeters: Double = 2
    var poleConfirmed = false
    var onPole: ((Double) -> Void)? = nil
    var r10TiltLine: String? = nil
    var onR10Tilt: (() -> Void)? = nil
    var onRecord: (() -> Void)? = nil
    var onGCP: (() -> Void)? = nil
    var gcpEnabled = false
    var rawStatus: String? = nil
    /// 標高の欄。押すと標高を出せる。
    var height: SiteHeightText? = nil
    /// 座標系の注記。渡さなければ、高さの系か日本の下見の文。
    var previewNote: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let position = reading.position, position.isPlottable {
                Text("\(CoordinateText.latitude(position.latitudeDegrees))  \(CoordinateText.longitude(position.longitudeDegrees))")
                    .font(SurveyType(18, .heavy, mono: true))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(CoordinateText.ellipsoidalHeight(position.ellipsoidalHeightMeters))
                        .accessibilityIdentifier("height-ellipsoid")
                    if let height {
                        height
                    } else {
                        Text(CoordinateText.orthometricHeight(nil))
                            .accessibilityIdentifier("height-orthometric")
                    }
                    Text(accuracyText(position))
                }
                .font(SurveyType(14, .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                if let statureNotice {
                    Button(action: { onStature?() }) {
                        Text(statureNotice)
                            .font(SurveyType(16, .heavy))
                            .frame(maxWidth: .infinity, minHeight: MapChromeMetrics.tap, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .disabled(onStature == nil)
                }
                if let poleLine {
                    PoleHeightRow(line: poleLine, meters: poleMeters, confirmed: poleConfirmed, onCommit: onPole)
                }
                if let r10TiltLine {
                    Button(action: { onR10Tilt?() }) {
                        Text(r10TiltLine)
                            .font(SurveyType(13, .heavy))
                            .foregroundStyle(SurveyColor.amber)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .disabled(onR10Tilt == nil)
                    .accessibilityIdentifier("r10-tilt-line")
                }
                if showsLevel {
                    LevelBubble(tiltRadians: levelTilt)
                }
                if let note {
                    Text(note)
                        .font(SurveyType(12, .heavy))
                        .foregroundStyle(SurveyColor.blue)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                if let warning = warningText {
                    Text(warning)
                        .font(SurveyType(13, .bold))
                        .foregroundStyle(SurveyColor.amber)
                }
                if let rawStatus {
                    Text(rawStatus)
                        .font(SurveyType(16, .heavy))
                        .foregroundStyle(SurveyColor.amber)
                        .accessibilityIdentifier("raw-status")
                }
                recordButtons
            } else {
                Text(emptyTitle)
                    .font(SurveyType(16, .heavy))
                Text(emptyDetail)
                    .font(SurveyType(13, .semibold))
                    .foregroundStyle(SurveyColor.amber)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                if let poleLine {
                    PoleHeightRow(line: poleLine, meters: poleMeters, confirmed: poleConfirmed, onCommit: onPole)
                }
                if let r10TiltLine {
                    Text(r10TiltLine)
                        .font(SurveyType(13, .heavy))
                        .foregroundStyle(SurveyColor.amber)
                        .accessibilityIdentifier("r10-tilt-line")
                }
                if showsLevel {
                    LevelBubble(tiltRadians: levelTilt)
                }
                recordButtons
            }
        }
        .foregroundStyle(SurveyColor.text)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mapGlassPlate(corner: 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("location-panel")
        .accessibilityLabel("現在地")
        .accessibilityHint(previewNote ?? height.map { CoordinateText.previewNote(zone: $0.zone) } ?? CoordinateText.previewNote)
    }

    @ViewBuilder
    private var recordButtons: some View {
        if onRecord != nil || onGCP != nil {
            HStack(spacing: 8) {
                Button(action: { onRecord?() }) {
                    Text("記録")
                        .font(SurveyType(16, .heavy))
                        .frame(maxWidth: .infinity, minHeight: MapChromeMetrics.tap)
                        .background(SurveyColor.blue)
                        .foregroundStyle(SurveyColor.onAccent)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("map-record")
                Button(action: { onGCP?() }) {
                    Text("GCP")
                        .font(SurveyType(16, .heavy))
                        .frame(maxWidth: .infinity, minHeight: MapChromeMetrics.tap)
                        .background(gcpEnabled ? SurveyColor.green : Color(white: 0.78))
                        .foregroundStyle(gcpEnabled ? SurveyColor.onAccent : Color(white: 0.42))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!gcpEnabled)
                .accessibilityIdentifier("basic-gcp")
            }
            .padding(.top, 2)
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
            return "\(BuiltinGNSSCopy.settingsDeviceName) の設定で、このアプリの位置情報を許可すると現在地が出ます。"
        case .unavailable:
            return "空の見える場所でもう一度待ってください。"
        case .waiting, .available:
            return "\(BuiltinGNSSCopy.deviceName) の段階0です。数mの下見に使います。"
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

struct AttributionLabel: View {
    var body: some View {
        Text("\(GSITileCatalog.attribution) / \(GSITileCatalog.sourceCredit)")
            .font(SurveyType(10, .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(SurveyColor.outdoor ? Color.black.opacity(0.72) : Color.white.opacity(0.78))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                SurveyColor.outdoor ? Color.white.opacity(0.55) : Color.black.opacity(0.38),
                in: Capsule()
            )
            .accessibilityLabel("\(GSITileCatalog.attribution)。\(GSITileCatalog.sourceCredit)")
    }
}

struct RecenterButton: View {
    let following: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: following ? "location.fill" : "location")
                .font(SurveyType(16, .bold))
                .frame(width: MapChromeMetrics.tap, height: MapChromeMetrics.tap)
                .foregroundStyle(SurveyColor.text)
                .background(SurveyColor.mapGlass, in: Circle())
                .overlay(Circle().stroke(SurveyColor.mapGlassStroke, lineWidth: SurveyColor.mapStrokeWidth))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("現在地へ")
    }
}
