import CoreLocation
import MapKit

/// Picking something by touch: a short tap selects a bay, street or zone (or, below street level,
/// zooms into one); a long press drops a pin to get directions. Dragging or pinching by hand lets
/// go of the car while driving (`handleDrag`).
extension ParkingMapView.Coordinator {
    @objc func handlePress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, let mapView = gesture.view as? MKMapView, navigator?.isDriving == false else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        pressed(at: mapView.convert(gesture.location(in: mapView), toCoordinateFrom: mapView))
    }

    func pressed(at c: CLLocationCoordinate2D) {
        guard let navigator, !navigator.isDriving else { return }
        Task { await navigator.pick(c) }
        model.selection = nil
        fuel?.selectedID = nil
    }

    @objc func handleDrag(_ gesture: UIGestureRecognizer) {
        if gesture.state == .began, navigator?.phase == .driving { navigator?.isFollowing = false }
    }

    @objc func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, let mapView = gesture.view as? MKMapView else { return }
        tapped(at: mapView.convert(gesture.location(in: mapView), toCoordinateFrom: mapView), in: mapView)
    }

    func tapped(at coordinate: CLLocationCoordinate2D, in mapView: MKMapView) {
        // With routes up or a drive on, a stray tap mustn't throw them away.
        if let navigator, navigator.isDriving || navigator.phase == .routes { return }
        navigator?.closePlace()

        if fuel?.isOn == true {
            // Fuel mode has its own tap target (a tag or dot): never a parking street/zone/bay,
            // never a zoom-into-zone. A tap that lands on nothing clears the selection.
            let mapPointsPerScreenPoint = mapView.visibleMapRect.size.width / Double(mapView.bounds.width)
            let tolerance = ParkingMapView.tapToleranceScreenPoints * mapPointsPerScreenPoint
            fuel?.selectedID = fuelLayer.nearestStation(to: coordinate, toleranceMapPoints: tolerance)
            return
        }

        let zone = MapGeometry.zone(containing: coordinate, in: model.zones)

        // The same test the model uses to load streets, so whatever shows streets can be tapped.
        if mapView.region.span.longitudeDelta >= AppModel.streetSpan {
            // Below street level the site only zooms in on a zone, never selects it.
            if zone != nil {
                let span = MKCoordinateSpan(latitudeDelta: AppModel.streetSpan * 0.6, longitudeDelta: AppModel.streetSpan * 0.6)
                mapView.setRegion(MKCoordinateRegion(center: coordinate, span: span), animated: mapView.window != nil)
            }
            return
        }

        let mapPointsPerScreenPoint = mapView.visibleMapRect.size.width / Double(mapView.bounds.width)
        let tolerance = ParkingMapView.tapToleranceScreenPoints * mapPointsPerScreenPoint
        if let bay = MapGeometry.nearestBay(in: model.bays, near: coordinate, toleranceMapPoints: tolerance) {
            model.selection = .bay(bay)
        } else if let (street, at) = MapGeometry.nearestStreet(in: model.streets, near: coordinate, toleranceMapPoints: tolerance) {
            model.selection = .street(street, at: at)
        } else if let zone {
            model.selection = .zone(zone)
        } else {
            model.selection = nil
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
