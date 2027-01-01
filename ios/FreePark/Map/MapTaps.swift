import CoreLocation
import MapKit

/// Picking something by touch: a short tap selects a bay, street or zone (or, below street level,
/// zooms into one); a long press drops a pin to get directions. Dragging, pinching or turning by hand lets
/// go of the car while driving (`handleDrag`). A double-tap is MapKit's own, to zoom in, and selects nothing.
extension ParkingMapView.Coordinator {
    @objc func handlePress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, let mapView = gesture.view as? MKMapView, navigator?.isDriving == false, look?.isOpen != true else { return }
        model.mapTouchedAt = Date()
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
        guard gesture.state == .began else { return }
        model.mapTouchedAt = Date()
        if navigator?.phase == .driving { navigator?.isFollowing = false }
    }

    @objc func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, let mapView = gesture.view as? MKMapView else { return }
        model.mapTouchedAt = Date()
        tapSoon(at: mapView.convert(gesture.location(in: mapView), toCoordinateFrom: mapView), in: mapView)
    }

    /// Acts on a tap once there's been time for a second finger-down to make it a double-tap. That's quicker than waiting
    /// for a double-tap recogniser to fail, which takes about a third of a second.
    func tapSoon(at coordinate: CLLocationCoordinate2D, in mapView: MKMapView) {
        pendingTap?.cancel()
        pendingTap = Task { [weak self, weak mapView] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self, let mapView else { return }
            self.tapped(at: coordinate, in: mapView)
        }
    }
    func forgetTap() { pendingTap?.cancel(); pendingTap = nil }

    /// The second finger-down of a double-tap (or of a double-tap and drag, which zooms too) belongs to MapKit: the tap
    /// before it no longer counts, and holding it doesn't drop a pin.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard touch.tapCount > 1 else { return true }
        forgetTap()
        return !(gestureRecognizer is UITapGestureRecognizer || gestureRecognizer is UILongPressGestureRecognizer)
    }

    func tapped(at coordinate: CLLocationCoordinate2D, in mapView: MKMapView) {
        // With routes up or a drive on, a stray tap mustn't throw them away.
        if let navigator, navigator.isDriving || navigator.isGuiding { return }
        // In street view a tap goes there.
        if let look, look.isOpen { look.go(to: coordinate); return }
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
            if zone != nil { moveCamera(to: coordinate, mapView: mapView) }
            return
        }

        let mapPointsPerScreenPoint = mapView.visibleMapRect.size.width / Double(mapView.bounds.width)
        let tolerance = ParkingMapView.tapToleranceScreenPoints * mapPointsPerScreenPoint
        let hadSelection = model.selection != nil
        if let bay = MapGeometry.nearestBay(in: model.bays, near: coordinate, toleranceMapPoints: tolerance) {
            model.selection = .bay(bay)
        } else if let (street, at) = MapGeometry.nearestStreet(in: model.streets, near: coordinate, toleranceMapPoints: tolerance) {
            model.selection = .street(street, at: at)
        } else if let zone {
            model.selection = .zone(zone)
        } else {
            model.selection = nil
        }
        // The sheet comes up to half for the first thing picked, wherever it was. After that it stays where it is, so
        // whatever was tapped is in view already.
        if model.selection != nil, !hadSelection { Self.liftIntoView(coordinate, in: mapView, animated: mapView.window != nil) }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
