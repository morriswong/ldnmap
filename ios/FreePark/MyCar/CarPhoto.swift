import SwiftUI

/// A photo of a car like the driver's, cut out of its background. Resources/Cars/cars.json lists them; for each version
/// of a model, the first one is for the colours there's no photo of.
struct CarPhoto: Codable, Equatable, Identifiable {
    let file, make, model, colour, author, licence: String
    let from: Int, to: Int?
    let page: URL
    var id: String { file }

    static let all: [CarPhoto] = Bundle.freePark.url(forResource: "cars", withExtension: "json")
        .flatMap { try? JSONDecoder().decode([CarPhoto].self, from: Data(contentsOf: $0)) } ?? []

    /// Only ever the right model and version: without one, there's no photo.
    static func of(_ record: PlateRecord) -> CarPhoto? {
        guard let year = record.year, let make = record.make?.uppercased(), let model = record.model?.uppercased() else { return nil }
        // DVSA writes "3 SPORT", "MAZDA3" or "MAZDA 3 SPORT".
        let name = (model.hasPrefix(make) ? String(model.dropFirst(make.count)) : model).trimmingCharacters(in: .whitespaces) + " "
        let version = all.filter { $0.make == make && name.hasPrefix($0.model + " ") && $0.from <= year && year <= $0.to ?? .max }
        let colour = record.colour?.uppercased() ?? ""
        return version.first { $0.colour == colour } ?? version.first { $0.colour == nearest[colour] } ?? version.first
    }

    private static let nearest = ["SILVER": "GREY", "GREY": "SILVER", "MAROON": "RED", "CREAM": "WHITE", "TURQUOISE": "BLUE"]

    var image: UIImage? { Bundle.freePark.path(forResource: file, ofType: "heic").flatMap(UIImage.init(contentsOfFile:)) }
    var credit: String { "Photo: \(author), \(licence), background removed" }
}
