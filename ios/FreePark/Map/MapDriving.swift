import CoreLocation
import MapKit

/// Following a route: the destination pin, the route line(s), and the camera staying ahead of the
/// car while driving — or easing back to an overhead view once a drive ends.
extension ParkingMapView.Coordinator {
    func applyNavigation(to mapView: MKMapView) {
        guard let navigator else { return }
        applyPin(navigator.place?.coordinate, to: mapView)
        applyRoutes(navigator, to: mapView)
        let isDriving = navigator.isDriving
        if isDriving, navigator.isFollowing, let fix = navigator.fix, fix != cameraFix {
            cameraFix = fix
            if navigator.phase == .arrived {
                // The sheet comes up over where the car was: flat, close in, and with the car above it.
                moveCamera(to: fix.coordinate, mapView: mapView, width: AppModel.baySpan * 0.5)
            } else {
                // Look ahead of the car, so it sits below the middle of the screen.
                let ahead = fix.coordinate.moved(120, towards: navigator.bearing)
                mapView.setCamera(MKMapCamera(lookingAtCenter: ahead, fromDistance: 900, pitch: 0, heading: navigator.bearing),
                                  animated: mapView.window != nil)
            }
        }
        if !navigator.isFollowing { cameraFix = nil }     // so Re-centre moves straight away
        if wasDriving, !isDriving {
            cameraFix = nil
            mapView.setCamera(MKMapCamera(lookingAtCenter: mapView.centerCoordinate, fromDistance: 1500, pitch: 0, heading: 0),
                              animated: mapView.window != nil)
        }
        wasDriving = isDriving
    }

    func applyRoutes(_ navigator: Navigator, to mapView: MKMapView) {
        let routes = navigator.phase == .arrived ? [] : navigator.routes     // there now, so it's the parking that matters
        let shown = routes.map(\.id) + [navigator.selectedID].compactMap { $0 }
        let tagged = navigator.phase == .routes ? shown : []     // on its own: a single route looks the same once it's being driven
        if tagged != drawnTags {
            drawnTags = tagged
            applyTags(tagged.isEmpty ? [] : routes, picked: navigator.selectedID, to: mapView)
        }
        guard shown != drawnRoutes else { return }
        let isNew = Set(shown) != Set(drawnRoutes)
        drawnRoutes = shown
        let others = routes.filter { $0.id != navigator.selectedID }
        routeLines = others.map { .make($0.coordinates, .alternateCasing) } + others.map { .make($0.coordinates, .alternate) }
        if !routes.isEmpty, let on = navigator.selected { routeLines += [.make(on.coordinates, .casing), .make(on.coordinates, .line)] }
        showOverlays(on: mapView)
        if isNew, navigator.phase == .routes, let first = routeLines.first {
            let all = routeLines.dropFirst().reduce(first.boundingMapRect) { $0.union($1.boundingMapRect) }
            // On top of the map's own margins, which already clear the buttons and the sheet. This is room for the times.
            mapView.setVisibleMapRect(all, edgePadding: UIEdgeInsets(top: 28, left: 12, bottom: 12, right: 12),
                                      animated: mapView.window != nil)
        }
    }
}
