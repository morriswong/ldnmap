import CoreLocation
import MapKit

/// Moving the camera: coming in to street level on a search or a tap, and keeping whatever's just
/// been picked clear of the sheet, which covers the lower half of the screen once something's open.
extension ParkingMapView.Coordinator {
    /// `model.cameraTarget`: come in to street level when further out, otherwise just recentre —
    /// then nudge the target up if a half-height sheet would otherwise cover it (`liftIntoView`).
    func moveCamera(to target: CLLocationCoordinate2D, mapView: MKMapView) {
        if mapView.region.span.longitudeDelta >= AppModel.streetSpan {
            let span = MKCoordinateSpan(latitudeDelta: AppModel.streetSpan * 0.4, longitudeDelta: AppModel.streetSpan * 0.4)
            mapView.setRegion(MKCoordinateRegion(center: target, span: span), animated: true)
        } else {
            mapView.setCenter(target, animated: true)
        }
        Self.liftIntoView(target, in: mapView, animated: true)
    }

    /// Nudges `coordinate`'s on-screen position up to about a third from the top, if it's low
    /// enough that a half-height sheet could cover it. Shared by a picked place (`applyPin`, in
    /// MapPins) and a moved camera target, above — the same line `FuelLayer.centreIfNeeded` keeps
    /// a selected fuel station above, which has its own thresholds for the top and side edges too.
    static func liftIntoView(_ coordinate: CLLocationCoordinate2D, in mapView: MKMapView, animated: Bool) {
        let size = mapView.bounds.size
        guard size.height > 0 else { return }
        let at = mapView.convert(coordinate, toPointTo: mapView)
        guard at.y > size.height * 0.45 else { return }
        let liftedScreenPoint = CGPoint(x: size.width / 2, y: size.height / 2 + at.y - size.height * 0.3)
        mapView.setCenter(mapView.convert(liftedScreenPoint, toCoordinateFrom: mapView), animated: animated)
    }
}
