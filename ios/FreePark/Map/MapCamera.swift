import CoreLocation
import MapKit

extension MKMapView {
    /// The map on the whole screen, or from the top of it to `part` of the way down. `region` and `visibleMapRect` leave
    /// out the layout margins, so what's behind the clock and the map buttons isn't in them.
    func screenRect(downTo part: Double = 1) -> MKMapRect {
        let w = bounds.width, h = bounds.height * part
        return [CGPoint(x: 0, y: 0), CGPoint(x: w, y: 0), CGPoint(x: 0, y: h), CGPoint(x: w, y: h)]
            .map { MKMapRect(origin: MKMapPoint(convert($0, toCoordinateFrom: self)), size: .init(width: 0, height: 0)) }
            .reduce(.null) { $0.union($1) }
    }
    func screenBox(downTo part: Double = 1) -> GeoBox { GeoBox(MKCoordinateRegion(screenRect(downTo: part))) }
}

/// Moving the camera: coming in to street level on a search or a tap, and keeping whatever's just
/// been picked clear of the sheet, which covers the lower half of the screen once something's open.
extension ParkingMapView.Coordinator {
    /// Where a place is put, as a part of the way down the screen.
    static let focusHeight = 0.34
    /// The same under a street photo, where it's the spot the photo is of.
    var spotHeight: Double { look?.isOpen == true ? StreetLook.spotHeight : Self.focusHeight }

    /// `model.cameraTarget`: come in to street level when further out, and put the place a third of the way down,
    /// clear of a half-height sheet. One worked-out move: measuring the screen mid-animation gives the wrong spot.
    /// No move at all if it's as good as there. `width`, in degrees, asks for a zoom of its own.
    func moveCamera(to target: CLLocationCoordinate2D, mapView: MKMapView, width: Double? = nil) {
        let span = mapView.region.span, size = mapView.bounds.size
        if width == nil, span.longitudeDelta < AppModel.streetSpan,
           Self.isInPlace(mapView.convert(target, toPointTo: mapView), size: size) { return }
        show(Self.rect(showing: target, from: mapView.visibleMapRect, span: span, size: size, width: width, height: spotHeight), on: mapView)
    }

    /// `full` is the whole screen's worth of map, what's under the sheet included.
    func show(_ full: MKMapRect, on mapView: MKMapView) {
        // MapKit fits what it's given inside the layout margins, so give it only the part between them.
        let m = mapView.layoutMargins, scale = full.width / max(1, mapView.bounds.width)
        let inner = MKMapRect(x: full.minX + m.left * scale, y: full.minY + m.top * scale,
                              width: full.width - (m.left + m.right) * scale, height: full.height - (m.top + m.bottom) * scale)
        let isAnimated = mapView.window != nil
        headingFor = isAnimated ? full : nil
        mapView.setVisibleMapRect(inner, animated: isAnimated)
    }

    // MARK: Fuel

    /// How many stations the fuel map opens with, and how far off one can be and still be worth showing, in metres.
    static let stationsToShow = 3, stationReach = 15_000.0

    /// The map `from` is, pulled back (never in) until the nearest few stations are in the part that's clear of the sheet
    /// and the buttons, along with the spot they're near. nil when there are enough there already, or none for miles.
    static func rect(showing stations: [CLLocationCoordinate2D], from: MKMapRect, size: CGSize, top: CGFloat) -> MKMapRect? {
        guard size.width > 0 else { return nil }
        let clear = stationArea(size: size, top: top), now = from.width / size.width
        let spot = MKMapPoint(x: from.midX, y: from.minY + from.height * focusHeight), none = MKMapSize(width: 0, height: 0)
        let inView = MKMapRect(x: from.minX + clear.minX * now, y: from.minY + clear.minY * now, width: clear.width * now, height: clear.height * now)
        let points = stations.map(MKMapPoint.init)
        guard points.filter(inView.contains).count < stationsToShow else { return nil }
        let near = points.map { (at: $0, metres: $0.distance(to: spot)) }
            .filter { $0.metres <= stationReach }.sorted { $0.metres < $1.metres }.prefix(stationsToShow)
        guard !near.isEmpty else { return nil }
        let box = near.reduce(MKMapRect(origin: spot, size: none)) { $0.union(MKMapRect(origin: $1.at, size: none)) }
        let scale = max(now, box.width / clear.width, box.height / clear.height)
        return MKMapRect(x: box.midX - clear.midX * scale, y: box.midY - clear.midY * scale, width: size.width * scale, height: size.height * scale)
    }

    /// Where a station's price tag can be read, on a screen with the sheet half way up: half a tag in from the left, and
    /// from the map buttons on the right. The tag stands above its station.
    static func stationArea(size: CGSize, top: CGFloat) -> CGRect {
        let above = top + 36, below = size.height * (1 - SheetHeight.halfFraction) - 12
        return CGRect(x: 40, y: above, width: max(1, size.width - 40 - 102), height: max(1, below - above))
    }

    /// Close enough to where `moveCamera` would put it that moving would only be a twitch: a new reading of where the
    /// phone is, a few metres from the last one.
    static func isInPlace(_ at: CGPoint, size: CGSize) -> Bool {
        size.width > 0 && abs(at.x - size.width / 2) <= 40 && abs(at.y - size.height * focusHeight) <= 40
    }

    static func rect(showing target: CLLocationCoordinate2D, from visible: MKMapRect, span: MKCoordinateSpan, size: CGSize,
                     width degrees: Double? = nil, height part: Double? = nil) -> MKMapRect {
        let isFar = span.longitudeDelta >= AppModel.streetSpan
        let wanted: Double? = degrees ?? (isFar ? AppModel.streetSpan * 0.4 : nil)
        let width = wanted.map { MKMapSize.world.width / 360 * $0 } ?? visible.width
        let height = size.width > 0 ? width * size.height / size.width : width
        let p = MKMapPoint(target)
        return MKMapRect(x: p.x - width / 2, y: p.y - height * (part ?? focusHeight), width: width, height: height)
    }

    /// Nudges `coordinate`'s on-screen position up to just above the middle of the map left showing, if it's low
    /// enough that a half-height sheet could cover it. For a picked place (`applyPin`, in
    /// MapPins) and a tapped bay, street or zone (MapTaps): the same line `FuelLayer.centreIfNeeded` keeps
    /// a selected fuel station above, which has its own thresholds for the top and side edges too.
    static func liftIntoView(_ coordinate: CLLocationCoordinate2D, in mapView: MKMapView, animated: Bool) {
        let size = mapView.bounds.size
        guard size.height > 0 else { return }
        let at = mapView.convert(coordinate, toPointTo: mapView)
        guard at.y > size.height * (0.95 - SheetHeight.halfFraction) else { return }
        let liftedScreenPoint = CGPoint(x: size.width / 2, y: size.height / 2 + at.y - size.height * 0.6 * (1 - SheetHeight.halfFraction))
        mapView.setCenter(mapView.convert(liftedScreenPoint, toCoordinateFrom: mapView), animated: animated)
    }
}
