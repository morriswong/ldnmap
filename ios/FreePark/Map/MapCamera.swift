import CoreLocation
import MapKit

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
        let full = Self.rect(showing: target, from: mapView.visibleMapRect, span: span, size: size, width: width, height: spotHeight)
        // MapKit fits what it's given inside the layout margins, so give it only the part between them.
        let m = mapView.layoutMargins, scale = full.width / max(1, mapView.bounds.width)
        let inner = MKMapRect(x: full.minX + m.left * scale, y: full.minY + m.top * scale,
                              width: full.width - (m.left + m.right) * scale, height: full.height - (m.top + m.bottom) * scale)
        mapView.setVisibleMapRect(inner, animated: mapView.window != nil)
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
