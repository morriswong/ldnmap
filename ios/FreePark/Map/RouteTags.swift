import CoreLocation
import MapKit

/// How long a route takes, written on it.
final class RouteTag: MKPointAnnotation { var isPicked = false }

/// Where the times go: on each route where it's furthest from the others, clear of the other labels and the pin. A route
/// that only shares its roads gets none, as it would look like another's; the list has its time. The picked one always
/// gets one, as it's drawn over the rest.
enum RouteTags {
    struct Spot { let id: UUID; let at: CLLocationCoordinate2D }

    static func spots(for routes: [RoutePlan], picked: UUID?) -> [Spot] {
        let box = routes.flatMap(\.coordinates).reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1), size: .init(width: 0, height: 0))) }
        guard let end = routes.first?.coordinates.last, !box.isNull else { return [] }
        let across = max(box.width, box.height * 0.9)     // about the width of the screen, once the routes fill it
        let metres = across * MKMetersPerMapPointAtLatitude(end.latitude)
        let gap = metres * 0.05, half = metres * 0.12      // one you can see, and half a label's width
        var taken = [MKMapPoint(end)], spots: [Spot] = []
        func touches(_ c: CLLocationCoordinate2D) -> Bool {
            let p = MKMapPoint(c)
            return taken.contains { abs($0.x - p.x) < across * 0.27 && abs($0.y - p.y) < across * 0.13 }
        }
        for route in routes.filter({ $0.id != picked }) + routes.filter({ $0.id == picked }) {
            let others = routes.filter { $0.id != route.id }, isPicked = route.id == picked
            // Along the middle two thirds, away from where they all start and end.
            let tries = (0...48).compactMap { route.coordinate(at: route.length * (1 / 6 + 2 / 3 * Double($0) / 48)) }.map { c in
                // A grey route's label never touches the picked one, which has its own.
                (at: c, gap: others.compactMap { o in o.position(of: c).map { $0.offset - (o.id == picked ? half - gap : 0) } }.min() ?? .infinity, touches: touches(c))
            }
            let free = tries.filter { !$0.touches && $0.gap >= gap }
            let best = others.isEmpty ? tries[safe: tries.count / 2]
                : free.max { $0.gap < $1.gap } ?? (isPicked ? tries.filter { !$0.touches }.max { $0.gap < $1.gap } ?? tries.max { $0.gap < $1.gap } : nil)
            guard let best else { continue }
            taken.append(MKMapPoint(best.at))
            spots.append(Spot(id: route.id, at: best.at))
        }
        return spots
    }
}

extension ParkingMapView.Coordinator {
    func applyTags(_ routes: [RoutePlan], picked: UUID?, to mapView: MKMapView) {
        mapView.removeAnnotations(mapView.annotations.filter { $0 is RouteTag })
        for spot in RouteTags.spots(for: routes, picked: picked) {
            guard let route = routes.first(where: { $0.id == spot.id }) else { continue }
            let tag = RouteTag()
            tag.coordinate = spot.at; tag.title = DriveText.duration(route.expectedTime); tag.isPicked = route.id == picked
            mapView.addAnnotation(tag)
        }
    }

    func view(for tag: RouteTag) -> MKAnnotationView {
        let view = MKAnnotationView(annotation: tag, reuseIdentifier: nil), label = UILabel()
        label.text = tag.title
        label.font = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
        label.font = label.font.fontDescriptor.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: 0) } ?? label.font
        label.textAlignment = .center
        label.textColor = tag.isPicked ? .black : .label
        label.backgroundColor = tag.isPicked ? .brandYellow : .systemBackground
        let text = label.intrinsicContentSize
        label.frame = CGRect(x: 0, y: 0, width: text.width + 20, height: text.height + 10)
        label.layer.cornerRadius = label.frame.height / 2
        label.layer.borderWidth = tag.isPicked ? 2 : 1
        label.layer.borderColor = (tag.isPicked ? UIColor.black : .systemGray).cgColor
        label.clipsToBounds = true
        view.addSubview(label)
        view.frame = label.frame
        view.displayPriority = .required
        view.zPriority = tag.isPicked ? .max : .defaultSelected
        view.isEnabled = false      // a tap goes to the list
        return view
    }
}

private extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }
