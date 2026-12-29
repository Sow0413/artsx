#if canImport(SwiftUI) && canImport(UIKit) && canImport(MapKit)
import SwiftUI
import MapKit
import UIKit
import ArtsAdvance

/// 司令塔の地図。地理院タイルの上に点・子機・基準点を緯度経度で置く。
struct CommandTowerMapCanvas: UIViewRepresentable {
    let store: AdvanceStore
    var plotInsets: CommandPlotInsets
    var fitToken: Int
    var onSelect: (String) -> Void
    var onMapTap: ((Double, Double) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(onSelect: onSelect, onMapTap: onMapTap) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.delegate = context.coordinator
        map.pointOfInterestFilter = .excludingAll
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.showsCompass = false
        map.showsUserLocation = false
        map.isZoomEnabled = true
        map.isScrollEnabled = true
        map.backgroundColor = UIColor(red: 0.80, green: 0.86, blue: 0.78, alpha: 1)
        context.coordinator.installTiles(on: map)
        context.coordinator.installTap(on: map)
        map.accessibilityIdentifier = "command-tower-map"
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.onSelect = onSelect
        context.coordinator.onMapTap = onMapTap
        context.coordinator.sync(map: map, store: store, insets: plotInsets, fitToken: fitToken)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var onSelect: (String) -> Void
        var onMapTap: ((Double, Double) -> Void)?
        private var tileOverlay: MKTileOverlay?
        private var marks: [String: TowerAnnotation] = [:]
        private var fittedToken = -1
        private var tileFailures = 0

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
            if map.annotations.contains(where: { annotation in
                guard let view = map.view(for: annotation) else { return false }
                return view.frame.insetBy(dx: -8, dy: -8).contains(point)
            }) { return }
            let coord = map.convert(point, toCoordinateFrom: map)
            onMapTap?(coord.latitude, coord.longitude)
        }

        func installTiles(on map: MKMapView) {
            let overlay = GSICommandTileOverlay()
            overlay.canReplaceMapContent = true
            tileOverlay = overlay
            map.addOverlay(overlay, level: .aboveLabels)
        }

        func sync(map: MKMapView, store: AdvanceStore, insets: CommandPlotInsets, fitToken: Int) {
            var next: [String: TowerAnnotation] = [:]
            let crs = store.board?.crs ?? store.commander.crs
            for mark in store.planMarks {
                guard let n = mark.northing, let e = mark.easting,
                      let geo = SitePlane.inverse(northing: n, easting: e, crs: crs) else { continue }
                let id = "point-mark-\(mark.name)"
                next[id] = upsert(id: id, coordinate: geo, title: "\(mark.shape.rawValue) \(mark.name)", kind: .point)
            }
            for rover in store.roverMarks {
                let id = "rover-mark-\(rover.roverNo)"
                next[id] = upsert(
                    id: id,
                    coordinate: (rover.latitude, rover.longitude),
                    title: "\(rover.roverNo) \(rover.mapCaption)",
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
            if fitToken != fittedToken, !next.isEmpty {
                fittedToken = fitToken
                fit(map: map, annotations: Array(next.values), insets: insets)
            }
        }

        private func upsert(id: String, coordinate: (latitude: Double, longitude: Double), title: String, kind: TowerAnnotation.Kind, heading: Double = 0) -> TowerAnnotation {
            let coord = CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)
            if let existing = marks[id] {
                existing.coordinate = coord
                existing.title = title
                existing.heading = heading
                if let view = existing.boundView { view.apply(existing) }
                return existing
            }
            return TowerAnnotation(id: id, coordinate: coord, title: title, kind: kind, heading: heading)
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
                bottom: 48,
                right: max(24, CGFloat(insets.trailing) + 16)
            )
            map.setVisibleMapRect(rect, edgePadding: pad, animated: false)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tiles = overlay as? MKTileOverlay {
                return MKTileOverlayRenderer(tileOverlay: tiles)
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let mark = annotation as? TowerAnnotation else { return nil }
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: "tower-mark") as? TowerAnnotationView)
                ?? TowerAnnotationView(annotation: mark, reuseIdentifier: "tower-mark")
            view.annotation = mark
            view.apply(mark)
            mark.boundView = view
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let mark = view.annotation as? TowerAnnotation else { return }
            onSelect(mark.markID)
            mapView.deselectAnnotation(mark, animated: false)
        }
    }
}

final class TowerAnnotation: NSObject, MKAnnotation {
    enum Kind { case point, rover, control }
    let markID: String
    dynamic var coordinate: CLLocationCoordinate2D
    var title: String?
    var kind: Kind
    var heading: Double
    weak var boundView: TowerAnnotationView?

    init(id: String, coordinate: CLLocationCoordinate2D, title: String, kind: Kind, heading: Double) {
        self.markID = id
        self.coordinate = coordinate
        self.title = title
        self.kind = kind
        self.heading = heading
    }
}

final class TowerAnnotationView: MKAnnotationView {
    private let label = UILabel()
    private let arrow = UIImageView()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = false
        collisionMode = .rectangle
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .black
        label.backgroundColor = UIColor.white.withAlphaComponent(0.92)
        label.layer.cornerRadius = 6
        label.layer.masksToBounds = true
        label.textAlignment = .center
        arrow.image = UIImage(systemName: "location.north.fill")
        arrow.tintColor = .systemBlue
        arrow.contentMode = .scaleAspectFit
        addSubview(arrow)
        addSubview(label)
    }

    required init?(coder: NSCoder) { nil }

    func apply(_ mark: TowerAnnotation) {
        accessibilityIdentifier = mark.markID
        accessibilityLabel = mark.title
        isAccessibilityElement = true
        label.text = " \(mark.title ?? "") "
        label.sizeToFit()
        let width = max(label.bounds.width + 8, 36)
        let height: CGFloat = mark.kind == .rover ? 34 : 22
        bounds = CGRect(x: 0, y: 0, width: width, height: height)
        if mark.kind == .rover {
            arrow.isHidden = false
            arrow.frame = CGRect(x: (width - 14) / 2, y: 0, width: 14, height: 14)
            arrow.transform = CGAffineTransform(rotationAngle: CGFloat(mark.heading) * .pi / 180)
            label.frame = CGRect(x: 0, y: 14, width: width, height: 18)
        } else {
            arrow.isHidden = true
            label.frame = CGRect(x: 0, y: 0, width: width, height: 22)
        }
        centerOffset = CGPoint(x: 0, y: -height / 2)
    }
}

/// 地理院の標準地図。取れなければ失敗を返し、地図は無地のまま動き続ける。
final class GSICommandTileOverlay: MKTileOverlay {
    init() {
        super.init(urlTemplate: "https://cyberjapandata.gsi.go.jp/xyz/std/{z}/{x}/{y}.png")
        minimumZ = 5
        maximumZ = 18
        tileSize = CGSize(width: 256, height: 256)
        canReplaceMapContent = true
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        var request = URLRequest(url: url(forTilePath: path))
        request.setValue("SurveyField/0.1 (iOS; GSI tile cache)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12
        URLSession.shared.dataTask(with: request) { data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let data, code == 200, !data.isEmpty {
                result(data, nil)
            } else {
                result(nil, error ?? URLError(.cannotLoadFromNetwork))
            }
        }.resume()
    }
}
#endif
