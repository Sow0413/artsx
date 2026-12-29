// 地図の上に浮かす印とボタン。RTK ボタンの大きさは既存の入口と同じで、変えない。
#if canImport(SwiftUI)
import SwiftUI

/// 司令塔の見た目。縦横と明暗のどちらでも同じ濃い板にする。
enum CommandTowerTheme {
    static let panel = Color(red: 16 / 255, green: 20 / 255, blue: 26 / 255).opacity(0.94)
    static let panelSolid = Color(red: 16 / 255, green: 20 / 255, blue: 26 / 255)
    static let ink = Color.white
    /// 不透明の薄い灰。濃い板の上で 4.5:1 を超える。caption2 でも薄くならない。
    static let secondary = Color(red: 0.86, green: 0.88, blue: 0.90)
    static let line = Color.white.opacity(0.34)
    static let leave = Color(red: 0.62, green: 0.82, blue: 1)
    static let danger = Color(red: 1, green: 0.58, blue: 0.58)
    static let selected = Color(red: 1, green: 0.62, blue: 0.16)
    static let selectedInk = Color(red: 0.12, green: 0.08, blue: 0.02)
    static let warn = Color(red: 1, green: 0.78, blue: 0.32)
    static let chip = Color(red: 16 / 255, green: 20 / 255, blue: 26 / 255).opacity(0.94)
}

/// 既存の RTK 入口ボタンの寸法。文字は footnote / heavy（14pt 指定が載るスタイル）、
/// 左右 10・上下 4・角 8・線 1。対話ボタンの下限であり基準。この数値は変えない。
enum RTKControlMetrics {
    static let font: Font = .footnote.weight(.heavy)
    static let horizontalPadding: CGFloat = 10
    static let verticalPadding: CGFloat = 4
    static let cornerRadius: CGFloat = 8
    static let lineWidth: CGFloat = 1
    /// 屋内のカード色。大きさには効かない。RTK ボタンだけがこの不透明色を使う。
    static let card = Color(red: 23 / 255, green: 26 / 255, blue: 31 / 255)
    static let cardInk = Color(red: 245 / 255, green: 247 / 255, blue: 250 / 255)
    static let cardLine = Color(red: 42 / 255, green: 47 / 255, blue: 55 / 255)
}

/// 出典の文字。対話しないので RTK ボタンより小さく、薄くてよい。
enum GSIAttributionMetrics {
    static let font: Font = .system(size: 11, weight: .semibold)
    static let inkOpacity: Double = 0.92
}

extension View {
    /// iOS 16 の `onChange(perform:)` と iOS 17 の `(old, new)` の両方で組む。
    @ViewBuilder
    func onChangeCompat<V: Equatable>(of value: V, perform action: @escaping (V) -> Void) -> some View {
        if #available(iOS 17.0, macOS 14.0, *) {
            self.onChange(of: value) { _, newValue in action(newValue) }
        } else {
            self.onChange(of: value, perform: action)
        }
    }

    /// RTK ボタンと同じ字と余白。これより小さくしない。
    func rtkControlChrome(prominent: Bool = false, destructive: Bool = false) -> some View {
        modifier(RTKControlChromeModifier(prominent: prominent, destructive: destructive))
    }
}

/// 詳しい所の薄い板の上でも、ボタンの字が屋外で読める濃さ。
private struct RTKControlChromeModifier: ViewModifier {
    var prominent: Bool
    var destructive: Bool
    func body(content: Content) -> some View {
        content
            .font(RTKControlMetrics.font)
            .foregroundStyle(prominent ? CommandTowerTheme.selectedInk : (destructive ? CommandTowerTheme.danger : CommandTowerTheme.ink))
            .padding(.horizontal, RTKControlMetrics.horizontalPadding)
            .padding(.vertical, RTKControlMetrics.verticalPadding)
            .background {
                RoundedRectangle(cornerRadius: RTKControlMetrics.cornerRadius, style: .continuous)
                    .fill(prominent ? CommandTowerTheme.selected : CommandTowerTheme.panelSolid)
            }
            .overlay(
                RoundedRectangle(cornerRadius: RTKControlMetrics.cornerRadius, style: .continuous)
                    .stroke(prominent ? CommandTowerTheme.selected : CommandTowerTheme.line, lineWidth: prominent ? 2 : RTKControlMetrics.lineWidth)
            )
            .fixedSize()
    }
}

private struct CommandReadableChromeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var commandReadableChrome: Bool {
        get { self[CommandReadableChromeKey.self] }
        set { self[CommandReadableChromeKey.self] = newValue }
    }
}

extension View {
    /// 薄い詳しい所の上で、文字と数値の後ろだけ少し濃くする。
    func commandReadablePlate() -> some View {
        padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(CommandTowerTheme.panelSolid, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// 地図の RTK ボタン。寸法は RTKControlMetrics のまま。半透明にはしない。
struct RTKEntryButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("RTK")
                .font(RTKControlMetrics.font)
                .foregroundStyle(RTKControlMetrics.cardInk)
                .padding(.horizontal, RTKControlMetrics.horizontalPadding)
                .padding(.vertical, RTKControlMetrics.verticalPadding)
                .background(RTKControlMetrics.card)
                .overlay(
                    RoundedRectangle(cornerRadius: RTKControlMetrics.cornerRadius, style: .continuous)
                        .stroke(RTKControlMetrics.cardLine, lineWidth: RTKControlMetrics.lineWidth)
                )
                .clipShape(RoundedRectangle(cornerRadius: RTKControlMetrics.cornerRadius, style: .continuous))
                .fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("RTK 設定")
        .accessibilityIdentifier("rtk-entry")
    }
}

/// 地理院タイルの出典。地図の邪魔をしない大きさ。
struct GSIAttributionLabel: View {
    var body: some View {
        Text("地理院タイル / 出典：国土地理院")
            .font(GSIAttributionMetrics.font)
            .foregroundStyle(CommandTowerTheme.ink)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: true)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(CommandTowerTheme.chip, in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("gsi-attribution")
            .accessibilityLabel("地理院タイル。出典：国土地理院")
    }
}

/// 側欄・詳しい所のボタン。RTK ボタンと同じ字と余白まで下げ、それより小さくしない。
struct CommandButton: View {
    var title: String
    var role: ButtonRole? = nil
    var identifier: String? = nil
    var prominent = false
    var isDisabled = false
    var action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            Text(title).rtkControlChrome(prominent: prominent, destructive: role == .destructive)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.7 : 1)
        .modifier(OptionalAccessibilityID(identifier: identifier))
    }
}

extension View {
    /// 列の見出しを1行にする。macOS の SwiftUI にはこの修飾が無い。
    @ViewBuilder
    func commandInlineNavigationTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// 地図の列からナビバーを外す。`navigationBar` は macOS では使えない。
    @ViewBuilder
    func commandHiddenNavigationBar() -> some View {
        #if os(iOS)
        self.toolbar(.hidden, for: .navigationBar)
        #else
        self
        #endif
    }
}

extension TextField {
    /// 点名は大文字で入れる。macOS の TextField にはこの修飾が無い。
    @ViewBuilder
    func commandPointQuery() -> some View {
        #if os(iOS)
        self.textInputAutocapitalization(.characters)
        #else
        self
        #endif
    }
}

extension View {
    /// 入力欄の字と、空のときの案内を、濃い板の上で読める色にする。
    func commandFieldChrome() -> some View {
        foregroundStyle(CommandTowerTheme.ink)
            .tint(CommandTowerTheme.ink)
    }
}

func commandPrompt(_ title: String) -> Text {
    // Text を返す foregroundStyle は macOS 14 から。macOS 13 では foregroundColor を使う。
    Text(title).foregroundColor(CommandTowerTheme.secondary)
}

struct OptionalAccessibilityID: ViewModifier {
    var identifier: String?
    func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}

/// 地図の印を、浮いている左右の板から離す余白。
public struct CommandPlotInsets: Equatable, Sendable {
    public var leading: Double
    public var trailing: Double
    public var bottom: Double
    public init(leading: Double = 12, trailing: Double = 12, bottom: Double = 48) {
        self.leading = leading
        self.trailing = trailing
        self.bottom = bottom
    }
}

private struct CommandPlotInsetsKey: EnvironmentKey {
    static let defaultValue = CommandPlotInsets()
}

extension EnvironmentValues {
    var commandPlotInsets: CommandPlotInsets {
        get { self[CommandPlotInsetsKey.self] }
        set { self[CommandPlotInsetsKey.self] = newValue }
    }
}

/// 以前の合成プレビュー用。測量の投影ではない。司令塔の地図は `SitePlane` を使う。
@available(*, deprecated, message: "測量の投影ではない。SitePlane を使う。")
public enum PreviewMapProjection {
    public static let metersPerDegree: Double = 10_000
    public static func meters(latitude: Double, longitude: Double) -> (northing: Double, easting: Double) {
        (latitude * metersPerDegree, longitude * metersPerDegree)
    }
}
#endif
