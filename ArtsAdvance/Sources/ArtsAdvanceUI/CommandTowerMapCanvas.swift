#if canImport(SwiftUI) && canImport(UIKit) && canImport(MapKit)
import SwiftUI
import MapKit
import UIKit
import ArtsAdvance
import SurveyCore

/// 司令塔の地図。地理院タイルの上に点・子機・基準点を緯度経度で置く。
struct CommandTowerMapCanvas: UIViewRepresentable {
    let store: AdvanceStore
    var plotInsets: CommandPlotInsets
    var fitToken: Int
    var baseMap: BaseMapStyle = .gsiPhoto
    var onSelect: (String) -> Void
    var onMapTap: ((Double, Double) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(onSelect: onSelect, onMapTap: onMapTap) }

    func makeUIView(context: Context) -> MKMapView {
        let map = TowerMapView(frame: .zero)
        map.delegate = context.coordinator
        map.pointOfInterestFilter = .excludingAll
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.showsCompass = false
        map.showsUserLocation = false
        map.isZoomEnabled = true
        map.isScrollEnabled = true
        map.backgroundColor = UIColor(red: 0.80, green: 0.86, blue: 0.78, alpha: 1)
        context.coordinator.installTiles(on: map, style: baseMap)
        context.coordinator.installTap(on: map)
        map.accessibilityIdentifier = "command-tower-map"
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.onSelect = onSelect
        context.coordinator.onMapTap = onMapTap
        context.coordinator.sync(map: map, store: store, insets: plotInsets, fitToken: fitToken, style: baseMap)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var onSelect: (String) -> Void
        var onMapTap: ((Double, Double) -> Void)?
        private var tileOverlay: MKTileOverlay?
        private var marks: [String: TowerAnnotation] = [:]
        private var sketchOverlays: [MKOverlay] = []
        private var edgeMarks: [String: TowerAnnotation] = [:]
        private var sketchSignature = ""
        private var fittedToken = -1
        private var tileFailures = 0
        private var drawing = false
        private var symbolMode = false
        private var tileStyle: BaseMapStyle = .gsiPhoto

        init(onSelect: @escaping (String) -> Void, onMapTap: ((Double, Double) -> Void)?) {
            self.onSelect = onSelect
            self.onMapTap = onMapTap
        }

        func installTap(on map: MKMapView) {
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            tap.cancelsTouchesInView = false
            map.addGestureRecognizer(tap)
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let map = gesture.view as? MKMapView else { return }
            let point = gesture.location(in: map)
            if drawing || symbolMode {
                var bestID: String?
                var bestDistance = CGFloat.greatestFiniteMagnitude
                for annotation in map.annotations {
                    guard let mark = annotation as? TowerAnnotation, mark.kind == .point else { continue }
                    let viewPoint = map.convert(mark.coordinate, toPointTo: map)
                    let distance = hypot(viewPoint.x - point.x, viewPoint.y - point.y)
                    if distance < bestDistance {
                        bestDistance = distance
                        bestID = mark.markID
                    }
                }
                if let bestID, bestDistance <= 56 {
                    onSelect(bestID)
                }
                return
            }
            if map.annotations.contains(where: { annotation in
                guard let view = map.view(for: annotation) else { return false }
                return view.frame.insetBy(dx: -8, dy: -8).contains(point)
            }) { return }
            let coord = map.convert(point, toCoordinateFrom: map)
            onMapTap?(coord.latitude, coord.longitude)
        }

        func installTiles(on map: MKMapView, style: BaseMapStyle) {
            tileStyle = style
            let overlay = GSICommandTileOverlay(style: style)
            overlay.canReplaceMapContent = true
            overlay.onLoadFailed = { [weak self, weak map] in
                DispatchQueue.main.async {
                    guard let self, let map else { return }
                    self.tileFailures += 1
                    if self.tileFailures >= 2 { self.showAppleMap(on: map) }
                }
            }
            tileOverlay = overlay
            map.addOverlay(overlay, level: .aboveLabels)
        }

        private func replaceTiles(on map: MKMapView, style: BaseMapStyle) {
            if let overlay = tileOverlay { map.removeOverlay(overlay) }
            tileFailures = 0
            installTiles(on: map, style: style)
            restackSketches(on: map)
        }

        private func showAppleMap(on map: MKMapView) {
            guard let overlay = tileOverlay, overlay.canReplaceMapContent else { return }
            overlay.canReplaceMapContent = false
            map.removeOverlay(overlay)
            map.addOverlay(overlay, level: .aboveLabels)
            restackSketches(on: map)
        }

        private func restackSketches(on map: MKMapView) {
            for overlay in sketchOverlays {
                map.removeOverlay(overlay)
                map.addOverlay(overlay, level: .aboveLabels)
            }
            sketchSignature = ""
        }

        func sync(map: MKMapView, store: AdvanceStore, insets: CommandPlotInsets, fitToken: Int, style: BaseMapStyle) {
            if style != tileStyle { replaceTiles(on: map, style: style) }
            drawing = store.sketches.isDrawing
            symbolMode = store.sketches.tool == .symbol
            var next: [String: TowerAnnotation] = [:]
            let crs = store.board?.crs ?? store.commander.crs
            for mark in store.planMarks {
                guard let n = mark.northing, let e = mark.easting,
                      let geo = SitePlane.inverse(northing: n, easting: e, crs: crs) else { continue }
                let id = "point-mark-\(mark.name)"
                next[id] = upsert(
                    id: id,
                    coordinate: geo,
                    title: "\(mark.shape.rawValue) \(mark.name)",
                    kind: .point,
                    symbolCode: store.sketches.displaySymbol(for: mark.id),
                    done: mark.shape == .doneDot,
                    colorIndex: mark.colorIndex
                )
            }
            for rover in store.roverMarks {
                let id = "rover-mark-\(rover.roverNo)"
                next[id] = upsert(
                    id: id,
                    coordinate: (rover.latitude, rover.longitude),
                    title: rover.roverNo,
                    kind: .rover,
                    heading: rover.heading ?? 0
                )
            }
            for control in store.controlMarks {
                let id = "control-mark-\(control.name)"
                next[id] = upsert(id: id, coordinate: (control.latitude, control.longitude), title: "▲ \(control.name)", kind: .control)
            }
            let removed = Set(marks.keys).subtracting(next.keys)
            for id in removed {
                if let annotation = marks[id] { map.removeAnnotation(annotation) }
                marks[id] = nil
            }
            for (id, annotation) in next where marks[id] == nil {
                map.addAnnotation(annotation)
                marks[id] = annotation
            }
            for annotation in marks.values {
                annotation.boundView?.isEnabled = !drawing || annotation.kind == .point
            }
            for annotation in edgeMarks.values {
                annotation.boundView?.isEnabled = false
                annotation.boundView?.isUserInteractionEnabled = false
            }
            if fitToken != fittedToken, !next.isEmpty {
                fittedToken = fitToken
                fit(map: map, annotations: Array(next.values), insets: insets)
            }
            syncSketches(map: map, store: store, crs: crs)
            (map as? TowerMapView)?.publishVisibleMarks()
        }

        private func syncSketches(map: MKMapView, store: AdvanceStore, crs: String?) {
            var paths = store.sketchLines + store.sketchAreas
            if let draft = store.sketchDraft { paths.append(draft) }
            let signature = paths.map { path in
                let vertices = path.vertices.map { "\($0.id):\($0.northing):\($0.easting)" }.joined(separator: ",")
                return "\(path.id.uuidString)|\(path.colorCode)|\(path.lineStyleCode)|\(path.closed)|\(vertices)"
            }.joined(separator: ";")
            let rebuild = signature != sketchSignature
            if rebuild {
                for overlay in sketchOverlays { map.removeOverlay(overlay) }
                sketchOverlays = []
                sketchSignature = signature
            }
            var nextEdges: [String: TowerAnnotation] = [:]
            for path in paths {
                let coords = path.vertices.compactMap { vertex -> CLLocationCoordinate2D? in
                    guard let geo = SitePlane.inverse(northing: vertex.northing, easting: vertex.easting, crs: crs) else { return nil }
                    return CLLocationCoordinate2D(latitude: geo.latitude, longitude: geo.longitude)
                }
                guard coords.count >= 2 else { continue }
                if rebuild {
                    var lineCoords = coords
                    if path.closed, let first = coords.first { lineCoords.append(first) }
                    let line = TowerSketchPolyline(coordinates: lineCoords, count: lineCoords.count)
                    line.colorCode = path.colorCode
                    line.lineStyleCode = path.lineStyleCode
                    map.addOverlay(line, level: .aboveLabels)
                    sketchOverlays.append(line)
                    (map as? TowerMapView)?.hideMapChrome()
                }
                let skip = path.edges.count > 8
                for (offset, edge) in path.edges.enumerated() {
                    if skip && offset % 2 == 1 { continue }
                    guard let geo = SitePlane.inverse(northing: edge.midNorthing, easting: edge.midEasting, crs: crs) else { continue }
                    let label = "\(TowerSketchGeometry.edgeLengthText(edge.lengthMeters)) m"
                    let id = "sketch-edge-\(path.id.uuidString)-\(offset)"
                    let coordinate = CLLocationCoordinate2D(latitude: geo.latitude, longitude: geo.longitude)
                    if let existing = edgeMarks[id] {
                        existing.coordinate = coordinate
                        existing.title = label
                        existing.boundView?.apply(existing)
                        existing.boundView?.isHidden = false
                        existing.boundView?.alpha = 1
                        nextEdges[id] = existing
                    } else {
                        let annotation = TowerAnnotation(
                            id: id,
                            coordinate: coordinate,
                            title: label,
                            kind: .edge,
                            heading: 0
                        )
                        map.addAnnotation(annotation)
                        nextEdges[id] = annotation
                    }
                }
            }
            let stale = Set(edgeMarks.keys).subtracting(nextEdges.keys)
            for id in stale {
                if let annotation = edgeMarks[id] { map.removeAnnotation(annotation) }
            }
            edgeMarks = nextEdges
        }

        private func upsert(id: String, coordinate: (latitude: Double, longitude: Double), title: String, kind: TowerAnnotation.Kind, heading: Double = 0, symbolCode: String? = nil, done: Bool = false, colorIndex: Int? = nil) -> TowerAnnotation {
            let coord = CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)
            if let existing = marks[id] {
                if existing.coordinate.latitude != coord.latitude || existing.coordinate.longitude != coord.longitude {
                    existing.coordinate = coord
                }
                existing.title = title
                existing.heading = heading
                existing.symbolCode = symbolCode
                existing.done = done
                existing.colorIndex = colorIndex
                if let view = existing.boundView { view.apply(existing) }
                return existing
            }
            return TowerAnnotation(id: id, coordinate: coord, title: title, kind: kind, heading: heading, symbolCode: symbolCode, done: done, colorIndex: colorIndex)
        }

        private func fit(map: MKMapView, annotations: [TowerAnnotation], insets: CommandPlotInsets) {
            var rect = MKMapRect.null
            for annotation in annotations {
                let point = MKMapPoint(annotation.coordinate)
                rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
            }
            guard !rect.isNull else { return }
            let pad = UIEdgeInsets(
                top: 88,
                left: max(24, CGFloat(insets.leading) + 16),
                bottom: max(48, CGFloat(insets.bottom) + 8),
                right: max(24, CGFloat(insets.trailing) + 16)
            )
            map.setVisibleMapRect(rect, edgePadding: pad, animated: false)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tiles = overlay as? MKTileOverlay {
                return MKTileOverlayRenderer(tileOverlay: tiles)
            }
            if let line = overlay as? TowerSketchPolyline {
                let renderer = TowerSketchRenderer(polyline: line)
                renderer.strokeColor = TowerSketchPaint.color(line.colorCode)
                renderer.lineWidth = 4
                renderer.lineDashPattern = TowerSketchPaint.dash(line.lineStyleCode)
                renderer.lineCap = .round
                renderer.lineJoin = .round
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let mark = annotation as? TowerAnnotation else { return nil }
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: "tower-mark") as? TowerAnnotationView)
                ?? TowerAnnotationView(annotation: mark, reuseIdentifier: "tower-mark")
            view.annotation = mark
            view.apply(mark)
            if mark.kind == .edge {
                view.isEnabled = false
                view.isUserInteractionEnabled = false
                view.isAccessibilityElement = false
            } else {
                view.isEnabled = !drawing || mark.kind == .point
                view.isUserInteractionEnabled = true
                view.isAccessibilityElement = true
            }
            switch mark.kind {
            case .point, .rover, .edge: view.displayPriority = .required
            case .control: view.displayPriority = .defaultHigh
            }
            view.collisionMode = (mark.kind == .rover || mark.kind == .edge) ? .none : .rectangle
            mark.boundView = view
            return view
        }

        func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
            (mapView as? TowerMapView)?.publishVisibleMarks()
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let mark = view.annotation as? TowerAnnotation else { return }
            if drawing {
                if mark.kind == .point { onSelect(mark.markID) }
            } else if mark.kind != .edge {
                onSelect(mark.markID)
            }
            mapView.deselectAnnotation(mark, animated: false)
        }
    }
}

/// タイルの下位ビューは読み上げの木に出さない。点・子機・基準点の印だけを残す。
/// 木が大きいと、iPad の画面試験が問い合わせの途中で止まる。
final class TowerMapView: MKMapView {
    private var exposedMarks: [UIView] = []

    override var accessibilityIdentifier: String? {
        get { "command-tower-map" }
        set {}
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        hideMapChrome()
    }

    /// 線を足すと地図の描画ビューが増える。印以外は読み上げの木から外す。
    func hideMapChrome() {
        hideChrome(in: self)
    }

    private func hideChrome(in view: UIView) {
        for subview in view.subviews {
            if let mark = subview as? TowerAnnotationView {
                let edge = (mark.annotation as? TowerAnnotation)?.kind == .edge
                if mark.accessibilityElementsHidden != edge {
                    mark.accessibilityElementsHidden = edge
                }
                continue
            }
            if subview.accessibilityElementsHidden { continue }
            subview.accessibilityElementsHidden = true
            hideChrome(in: subview)
        }
    }

    override var accessibilityElements: [Any]? {
        get { exposedMarks }
        set {}
    }

    /// 読み上げの問い合わせ中は地図を触らない。印の一覧は表示が変わったときにだけ作り直す。
    func publishVisibleMarks() {
        let next = annotations.compactMap { annotation -> UIView? in
            guard let mark = annotation as? TowerAnnotation,
                  mark.kind != .edge,
                  let view = view(for: annotation),
                  !view.isHidden,
                  view.alpha > 0.01,
                  view.isAccessibilityElement else { return nil }
            return view
        }
        let nextIDs = next.map { $0.accessibilityIdentifier ?? "" }
        let currentIDs = exposedMarks.map { $0.accessibilityIdentifier ?? "" }
        hideMapChrome()
        if nextIDs == currentIDs { return }
        exposedMarks = next
    }
}

final class TowerAnnotation: NSObject, MKAnnotation {
    enum Kind { case point, rover, control, edge }
    let markID: String
    dynamic var coordinate: CLLocationCoordinate2D
    var title: String?
    var kind: Kind
    var heading: Double
    var symbolCode: String?
    var done: Bool
    var colorIndex: Int?
    weak var boundView: TowerAnnotationView?

    init(id: String, coordinate: CLLocationCoordinate2D, title: String, kind: Kind, heading: Double, symbolCode: String? = nil, done: Bool = false, colorIndex: Int? = nil) {
        self.markID = id
        self.coordinate = coordinate
        self.title = title
        self.kind = kind
        self.heading = heading
        self.symbolCode = symbolCode
        self.done = done
        self.colorIndex = colorIndex
    }
}

final class TowerSketchPolyline: MKPolyline {
    var colorCode: String = TowerSketchCodes.defaultColor
    var lineStyleCode: String = TowerSketchCodes.defaultLineStyle
}

enum TowerSketchPaint {
    static func color(_ code: String) -> UIColor {
        switch TowerSketchCodes.displayColor(code) {
        case "red": return .systemRed
        case "green": return .systemGreen
        case "orange": return .systemOrange
        case "purple": return .systemPurple
        case "black": return .black
        default: return .systemOrange
        }
    }

    static func dash(_ code: String) -> [NSNumber]? {
        switch TowerSketchCodes.displayLineStyle(code) {
        case "dashed": return [8, 6]
        case "dotted": return [2, 4]
        case "dash_dot": return [10, 4, 2, 4]
        case "dash_dot_dot": return [10, 4, 2, 4, 2, 4]
        default: return nil
        }
    }

    static func markColor(_ index: Int?) -> UIColor {
        let colors: [UIColor] = [.systemBlue, .systemOrange, .systemPurple, .systemPink, .systemTeal, .brown, .systemIndigo, .systemMint, .systemCyan, .systemRed, .gray]
        guard let index else { return .darkGray }
        return colors[min(max(index, 0), colors.count - 1)]
    }
}

final class TowerAnnotationView: MKAnnotationView {
    private let label = UILabel()
    private let arrow = UIImageView()
    private let glyph = TowerSymbolGlyph()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = false
        collisionMode = .rectangle
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .white
        label.backgroundColor = UIColor(red: 0.06, green: 0.08, blue: 0.10, alpha: 0.94)
        label.layer.cornerRadius = 6
        label.layer.masksToBounds = true
        label.layer.borderWidth = 1
        label.layer.borderColor = UIColor.white.withAlphaComponent(0.85).cgColor
        label.textAlignment = .center
        arrow.image = UIImage(systemName: "location.north.fill")
        arrow.tintColor = .white
        arrow.backgroundColor = UIColor(red: 0.05, green: 0.28, blue: 0.72, alpha: 1)
        arrow.layer.cornerRadius = 9
        arrow.layer.borderWidth = 1.5
        arrow.layer.borderColor = UIColor.white.cgColor
        arrow.clipsToBounds = true
        arrow.contentMode = .scaleAspectFit
        addSubview(glyph)
        addSubview(arrow)
        addSubview(label)
        glyph.isAccessibilityElement = false
        arrow.isAccessibilityElement = false
        label.isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { nil }

    func apply(_ mark: TowerAnnotation) {
        accessibilityIdentifier = mark.markID
        accessibilityLabel = mark.title
        isAccessibilityElement = true
        if mark.kind == .edge {
            isHidden = false
            alpha = 1
            isEnabled = false
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            accessibilityElementsHidden = true
            glyph.isHidden = true
            arrow.isHidden = true
            label.font = .systemFont(ofSize: 11, weight: .bold)
            label.text = " \(mark.title ?? "") "
            label.sizeToFit()
            let width = max(label.bounds.width + 8, 36)
            bounds = CGRect(x: 0, y: 0, width: width, height: 18)
            label.frame = bounds
            // 線の上に重ねず、少し上へずらして辺長を読めるようにする。
            centerOffset = CGPoint(x: 0, y: -16)
            return
        }
        accessibilityElementsHidden = false
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        let name = mark.kind == .point ? (mark.title?.split(separator: " ").last.map(String.init) ?? mark.title ?? "") : (mark.title ?? "")
        let status = mark.kind == .point ? (mark.done ? "●" : "◇") : ""
        label.text = mark.kind == .point ? " \(status) \(name) " : " \(mark.title ?? "") "
        label.sizeToFit()
        let showGlyph = mark.kind == .point && mark.symbolCode != nil
        glyph.isHidden = !showGlyph
        if showGlyph {
            glyph.symbolCode = mark.symbolCode
            glyph.filled = mark.done
            glyph.ink = TowerSketchPaint.markColor(mark.colorIndex)
            glyph.setNeedsDisplay()
        }
        let glyphW: CGFloat = showGlyph ? 18 : 0
        let width = max(label.bounds.width + 8 + glyphW, 36)
        let height: CGFloat = mark.kind == .rover ? 38 : 22
        bounds = CGRect(x: 0, y: 0, width: width, height: height)
        if mark.kind == .rover {
            arrow.isHidden = false
            arrow.frame = CGRect(x: (width - 18) / 2, y: 0, width: 18, height: 18)
            arrow.transform = CGAffineTransform(rotationAngle: CGFloat(mark.heading) * .pi / 180)
            label.frame = CGRect(x: 0, y: 19, width: width, height: 18)
        } else {
            arrow.isHidden = true
            if showGlyph {
                glyph.frame = CGRect(x: 2, y: 2, width: 18, height: 18)
                label.frame = CGRect(x: 20, y: 0, width: width - 20, height: 22)
            } else {
                label.frame = CGRect(x: 0, y: 0, width: width, height: 22)
            }
        }
        centerOffset = CGPoint(x: 0, y: -height / 2)
    }
}

/// 図面記号。対応表のコードだけを描き、SF Symbols 名は使わない。
final class TowerSymbolGlyph: UIView {
    var symbolCode: String?
    var filled = false
    var ink: UIColor = .darkGray

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ rect: CGRect) {
        guard let code = TowerSketchCodes.displaySymbol(symbolCode) else { return }
        let box = rect.insetBy(dx: 2, dy: 2)
        ink.setStroke()
        ink.setFill()
        let path = UIBezierPath()
        path.lineWidth = 1.6
        switch code {
        case "circle":
            path.append(UIBezierPath(ovalIn: box))
        case "double_circle":
            path.append(UIBezierPath(ovalIn: box))
            path.append(UIBezierPath(ovalIn: box.insetBy(dx: 3, dy: 3)))
        case "triangle":
            path.move(to: CGPoint(x: box.midX, y: box.minY))
            path.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
            path.addLine(to: CGPoint(x: box.minX, y: box.maxY))
            path.close()
        case "square", "square_x":
            path.append(UIBezierPath(rect: box))
            if code == "square_x" {
                path.move(to: CGPoint(x: box.minX, y: box.minY))
                path.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
                path.move(to: CGPoint(x: box.maxX, y: box.minY))
                path.addLine(to: CGPoint(x: box.minX, y: box.maxY))
            }
        case "diamond":
            path.move(to: CGPoint(x: box.midX, y: box.minY))
            path.addLine(to: CGPoint(x: box.maxX, y: box.midY))
            path.addLine(to: CGPoint(x: box.midX, y: box.maxY))
            path.addLine(to: CGPoint(x: box.minX, y: box.midY))
            path.close()
        case "cross":
            path.move(to: CGPoint(x: box.minX, y: box.minY))
            path.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
            path.move(to: CGPoint(x: box.maxX, y: box.minY))
            path.addLine(to: CGPoint(x: box.minX, y: box.maxY))
        case "plus":
            path.move(to: CGPoint(x: box.midX, y: box.minY))
            path.addLine(to: CGPoint(x: box.midX, y: box.maxY))
            path.move(to: CGPoint(x: box.minX, y: box.midY))
            path.addLine(to: CGPoint(x: box.maxX, y: box.midY))
        default:
            break
        }
        if filled && ["circle", "triangle", "square", "diamond", "double_circle"].contains(code) {
            ink.withAlphaComponent(0.28).setFill()
            path.fill()
        }
        path.stroke()
    }
}

/// 線の下に白い縁取りを置き、明るい地図でも航空写真でも色が見えるようにする。
final class TowerSketchRenderer: MKPolylineRenderer {
    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let ink = strokeColor
        let width = lineWidth
        strokeColor = UIColor.white
        lineWidth = width + 3.5
        super.draw(mapRect, zoomScale: zoomScale, in: context)
        strokeColor = ink
        lineWidth = width
        super.draw(mapRect, zoomScale: zoomScale, in: context)
    }
}

/// 地理院タイル。z18 までを取り、それより寄った画面は親タイルを切り出して拡大する。
final class GSICommandTileOverlay: MKTileOverlay {
    var onLoadFailed: (() -> Void)?
    private let lock = NSLock()
    private var parentCache: [String: Data] = [:]
    private let style: BaseMapStyle
    /// 画面に出る枚数を一度に取り、黒い欠けが残らないようにする。
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 8
        config.timeoutIntervalForRequest = 12
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    init(style: BaseMapStyle) {
        self.style = style
        super.init(urlTemplate: GSITileCatalog.urlTemplate(for: style))
        minimumZ = 5
        maximumZ = 21
        tileSize = CGSize(width: 256, height: 256)
        canReplaceMapContent = true
    }

    override func url(forTilePath path: MKTileOverlayPath) -> URL {
        let resolved = MapTileOverzoom.resolve(z: path.z, x: path.x, y: path.y, style: style)
        return GSITileCatalog.url(for: resolved.source)
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let resolved = MapTileOverzoom.resolve(z: path.z, x: path.x, y: path.y, style: style)
        let key = "\(style.rawValue)/\(resolved.source.z)/\(resolved.source.x)/\(resolved.source.y)"
        lock.lock()
        let cached = parentCache[key]
        lock.unlock()
        if let cached {
            finish(cached, crop: resolved, result: result)
            return
        }
        fetch(GSITileCatalog.url(for: resolved.source), key: key, crop: resolved, attempt: 0, result: result)
    }

    private func fetch(
        _ url: URL,
        key: String,
        crop: OverzoomedTile,
        attempt: Int,
        result: @escaping (Data?, Error?) -> Void
    ) {
        var request = URLRequest(url: url)
        request.setValue(GSITileCatalog.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12
        Self.session.dataTask(with: request) { [weak self] data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let data, code == 200, !data.isEmpty {
                guard let self else {
                    result(nil, URLError(.cancelled))
                    return
                }
                self.lock.lock()
                self.parentCache[key] = data
                self.lock.unlock()
                self.finish(data, crop: crop, result: result)
                return
            }
            if attempt < 2 {
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    guard let self else {
                        result(nil, URLError(.cancelled))
                        return
                    }
                    self.fetch(url, key: key, crop: crop, attempt: attempt + 1, result: result)
                }
                return
            }
            self?.onLoadFailed?()
            result(nil, error ?? URLError(.cannotLoadFromNetwork))
        }.resume()
    }

    private func finish(_ data: Data, crop: OverzoomedTile, result: @escaping (Data?, Error?) -> Void) {
        if let shown = Self.overzoom(data, crop: crop) {
            result(shown, nil)
        } else {
            onLoadFailed?()
            result(nil, URLError(.cannotDecodeContentData))
        }
    }

    /// 親タイルの一区画を 256px まで拡大する。
    static func overzoom(_ data: Data, crop: OverzoomedTile) -> Data? {
        guard crop.usesParent else { return data }
        guard let image = UIImage(data: data), crop.cropSize > 0 else { return nil }
        let scale = CGFloat(MapTileOverzoom.tilePixels) / CGFloat(crop.cropSize)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format)
        let enlarged = renderer.image { _ in
            image.draw(in: CGRect(
                x: -CGFloat(crop.cropX) * scale,
                y: -CGFloat(crop.cropY) * scale,
                width: image.size.width * scale,
                height: image.size.height * scale
            ))
        }
        return enlarged.pngData()
    }
}
#endif
