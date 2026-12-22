import Foundation
import SurveyCore

/// 地図に置く印の平面座標。画面への割り付けの前に、メートルで持つ。
public struct MapOverlaySample: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        case rover(String)
        case plan(String)
        case control(String)
    }
    public var id: String
    public var northing: Double
    public var easting: Double
    public var kind: Kind
}

/// 計画点・子機・基準点を、同じ現場の平面に載せる。
public enum MapOverlay {
    public static func samples(
        plan: [PlanMark],
        rovers: [RoverMark],
        controls: [ControlMark]
    ) -> [MapOverlaySample] {
        var out: [MapOverlaySample] = []
        for mark in plan {
            guard let n = mark.northing, let e = mark.easting else { continue }
            out.append(MapOverlaySample(id: "p-\(mark.id)", northing: n, easting: e, kind: .plan(mark.name)))
        }
        for rover in rovers {
            guard let n = rover.northing, let e = rover.easting else { continue }
            out.append(MapOverlaySample(id: "r-\(rover.id)", northing: n, easting: e, kind: .rover(rover.roverNo)))
        }
        for control in controls {
            guard let n = control.northing, let e = control.easting else { continue }
            out.append(MapOverlaySample(id: "c-\(control.id)", northing: n, easting: e, kind: .control(control.name)))
        }
        return out
    }
}

/// 基準点の印。計画点（●◇）とは別。
public struct ControlMark: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var kind: String
    public var latitude: Double
    public var longitude: Double
    public var northing: Double?
    public var easting: Double?
}
