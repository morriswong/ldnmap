import MapKit

/// Draws every zone of one status. MapKit's own renderer strokes them all as a single path, and works out everywhere it
/// crosses itself: with over a thousand zones on a tile of all London, many seconds. Tiles are drawn one at a time, so
/// until then the streets wait, and the map shows an old tile stretched into a blur, or nothing.
///
/// So zones are drawn one by one, and only those on the tile. How wide and how faint comes from the zoom of the tile, not
/// the map's: then zooming in never asks for the far-out tiles again with street-level lines, the slowest there are.
final class ZoneRenderer: MKOverlayRenderer {
    struct Look: Equatable {
        var color: UIColor
        /// Among single bays, a bold zone edge would look like one of them.
        var isAmongBays = false
    }

    private struct Shape { let box: MKMapRect, path: CGPath }

    /// Set on the main thread, read on MapKit's drawing one.
    private let lock = NSLock()
    private var currentLook = Look(color: .clear)
    private lazy var shapes: [Shape] = (overlay as! ZoneStatusOverlay).polygons.map { Shape(box: $0.boundingMapRect, path: path(of: $0)) }

    var look: Look {
        get { lock.withLock { currentLook } }
        set {
            let isNew = lock.withLock { () -> Bool in
                defer { currentLook = newValue }
                return currentLook != newValue
            }
            if isNew { setNeedsDisplay() }
        }
    }

    init(_ overlay: ZoneStatusOverlay) { super.init(overlay: overlay) }

    /// The zoom, as `MapGeometry.zoomLevel` counts it, of something drawn at `scale` points to a map point.
    static func zoom(of scale: MKZoomScale) -> Double { log2(MKMapSize.world.width * Double(scale) / 256) }

    static func lineWidth(_ look: Look, atZoom zoom: Double) -> CGFloat {
        let width = ParkingMapView.Style.zoneLineWidth(atZoom: zoom)
        return look.isAmongBays ? min(1, width) : width
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        let (look, shapes) = lock.withLock { (currentLook, self.shapes) }
        // MapKit counts a tile's scale in pixels, whatever its header says; zooms and widths are in points.
        let scale = zoomScale / max(contentScaleFactor, 1)
        let zoom = Self.zoom(of: scale), width = Self.lineWidth(look, atZoom: zoom) / scale
        // Lines reach half their width outside their zone, and a little more at sharp corners.
        let reach = mapRect.insetBy(dx: -Double(width) * 3, dy: -Double(width) * 3)
        let near = shapes.filter { $0.box.intersects(reach) }
        guard !near.isEmpty else { return }
        let color = look.color.cgColor

        // Drawn solid, then faded together: zones that share an edge would otherwise be darker along it.
        func faded(_ alpha: CGFloat, _ draw: () -> Void) {
            context.saveGState()
            context.setAlpha(alpha)
            context.beginTransparencyLayer(in: rect(for: mapRect), auxiliaryInfo: nil)
            draw()
            context.endTransparencyLayer()
            context.restoreGState()
        }
        faded(ParkingMapView.Style.zoneFillAlpha(atZoom: zoom)) {
            context.setFillColor(color)
            for shape in near { context.addPath(shape.path); context.fillPath(using: .evenOdd) }
        }
        faded(look.isAmongBays ? 0.3 : 0.6) {
            context.setStrokeColor(color)
            context.setLineWidth(width)
            for shape in near { context.addPath(shape.path); context.strokePath() }
        }
    }

    private func path(of polygon: MKPolygon) -> CGPath {
        let path = CGMutablePath()
        for ring in [polygon] + (polygon.interiorPolygons ?? []) where ring.pointCount > 2 {
            let points = UnsafeBufferPointer(start: ring.points(), count: ring.pointCount)
            path.addLines(between: points.map { point(for: $0) })
            path.closeSubpath()
        }
        return path
    }
}
