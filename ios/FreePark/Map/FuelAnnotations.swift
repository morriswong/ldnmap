import MapKit

/// The stations on the map, each a price.
@MainActor final class FuelLayer {
    func apply(stations: [FuelStation], typical: Double?, selectedID: String?, to mapView: MKMapView) {}
}
