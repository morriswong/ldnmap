import CoreLocation
import MapKit

/// The parked car.
final class ParkedCarPin: MKPointAnnotation {}

/// The car and place pins: the parked car (set from outside, by ParkedModel) and the picked place
/// (`DestinationPin`, set from Navigator) — plus the delegate hook that supplies every pin's view,
/// including the zone-letter and fuel-tag annotations MapOverlays and FuelAnnotations configure.
extension ParkingMapView.Coordinator {
    func applyCar(_ c: CLLocationCoordinate2D?, to mapView: MKMapView) {
        if carPin?.coordinate.latitude == c?.latitude, carPin?.coordinate.longitude == c?.longitude { return }
        if let carPin { mapView.removeAnnotation(carPin) }
        carPin = c.map { let pin = ParkedCarPin(); pin.coordinate = $0; pin.title = "My car"; return pin }
        if let carPin { mapView.addAnnotation(carPin) }
    }

    func applyPin(_ c: CLLocationCoordinate2D?, to mapView: MKMapView) {
        if let pin, let c, pin.coordinate.latitude == c.latitude, pin.coordinate.longitude == c.longitude { return }
        if let pin { mapView.removeAnnotation(pin) }
        pin = nil
        guard let c else { return }
        let new = DestinationPin()
        new.coordinate = c
        mapView.addAnnotation(new)
        pin = new
        // The sheet covers the lower half: bring a freshly picked place up into view.
        Self.liftIntoView(c, in: mapView, animated: mapView.window != nil)
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        if let tag = annotation as? RouteTag { return view(for: tag) }
        if annotation is ParkedCarPin {
            let view = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: nil)
            view.markerTintColor = .brandYellow
            view.glyphTintColor = .black
            view.glyphImage = UIImage(systemName: "car.fill")
            view.displayPriority = .required
            view.isEnabled = false
            return view
        }
        if annotation is DestinationPin {
            let view = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: nil)
            view.markerTintColor = .black
            view.glyphTintColor = .brandYellow
            view.displayPriority = .required
            view.isEnabled = false
            return view
        }
        if let sign = annotation as? StreetSign {
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: StreetSignView.reuseID, for: sign)
            (view as? StreetSignView)?.configure(with: sign)
            return view
        }
        if let label = annotation as? ZoneLabelAnnotation {
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: ZoneLabelAnnotationView.reuseID, for: label)
            (view as? ZoneLabelAnnotationView)?.configure(with: label)
            return view
        }
        guard let fuelAnnotation = annotation as? FuelAnnotation else { return nil }
        let view = mapView.dequeueReusableAnnotationView(withIdentifier: FuelAnnotationView.reuseID, for: fuelAnnotation)
        if let view = view as? FuelAnnotationView {
            view.configure(with: fuelAnnotation)
            view.onActivate = { [weak fuel] in fuel?.selectedID = fuelAnnotation.station.id }
        }
        return view
    }
}
