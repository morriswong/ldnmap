import SwiftUI
import WidgetKit
import XCTest

/// Draws the widgets and the Lock Screen card. WIDGET_PICTURES=<folder> also saves them to look at.
@MainActor final class ParkedWidgetTests: XCTestCase {
    func testDrawing() throws {
        let now = Date()
        func car(_ minutes: Double, _ kind: ParkedKind, start: ParkedKind = .free) -> ParkedCar {
            ParkedCar(latitude: 51.5, longitude: 0, place: "Hampstead High Street", area: "Zone CA-H", parkedAt: now, start: start,
                      rules: [ParkedStep(date: now.addingTimeInterval(minutes * 60), kind: kind)])
        }
        let sizes: [(WidgetFamily, CGSize)] = [(.systemSmall, .init(width: 158, height: 158)), (.systemMedium, .init(width: 338, height: 158)), (.accessoryRectangular, .init(width: 160, height: 72)), (.accessoryCircular, .init(width: 72, height: 72))]
        let all = VStack(alignment: .leading, spacing: 14) {
            ForEach(Array([nil, car(42, .permit), car(900, .noParking), car(-5, .maxStay)].enumerated()), id: \.offset) { _, c in
                HStack(spacing: 14) {
                    ForEach(sizes, id: \.0) { family, size in
                        let isHome = family == .systemSmall || family == .systemMedium
                        ParkedWidgetView(entry: ParkedEntry(date: now, car: c), drawnAs: family)
                            .padding(isHome ? 16 : 0).frame(width: size.width, height: size.height)
                            .background(isHome ? Color(red: 1, green: 0.82, blue: 0) : .gray).clipShape(RoundedRectangle(cornerRadius: isHome ? 22 : 8))
                    }
                }
            }
            ForEach(Array([car(91, .free, start: .pay), car(42, .permit), car(-5, .maxStay)].enumerated()), id: \.offset) { _, c in
                CountdownView(car: c, isStale: false).frame(width: 370).background(.black).clipShape(RoundedRectangle(cornerRadius: 24))
            }
        }
        .padding(20).background(.white)
        let renderer = ImageRenderer(content: all)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage)
        XCTAssertGreaterThan(image.size.height, 500)
        if let folder = ProcessInfo.processInfo.environment["WIDGET_PICTURES"] {
            try image.pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("widgets.png"))
        }
    }
}
