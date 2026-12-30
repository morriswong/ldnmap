import SwiftUI

/// A photo of a car like the driver's: side-on, facing right, cut out of its background and painted in each colour.
/// Resources/Cars/cars.json lists them; for each version of a model, the first one stands in for any other colour.
struct CarPhoto: Codable, Equatable, Identifiable {
    let file, make, model, colour, author, licence: String
    let from: Int, to: Int?
    /// "Hatchback" or "Saloon", when a version comes as both: the number plate doesn't say which.
    let body: String?
    let page: URL
    var id: String { file }

    static let all: [CarPhoto] = Bundle.freePark.url(forResource: "cars", withExtension: "json")
        .flatMap { try? JSONDecoder().decode([CarPhoto].self, from: Data(contentsOf: $0)) } ?? []

    /// Only ever the right model and version: without one, there's no photo.
    static func of(_ record: PlateRecord, body: String? = nil) -> CarPhoto? {
        let choices = choices(for: record)
        return choices.first { $0.body == body } ?? choices.first
    }

    /// One photo for each body the car could have, in its colour.
    static func choices(for record: PlateRecord) -> [CarPhoto] {
        guard let year = record.year, let make = record.make?.uppercased(), let model = record.model?.uppercased() else { return [] }
        // DVSA writes "3 SPORT", "MAZDA3" or "MAZDA 3 SPORT".
        let name = (model.hasPrefix(make) ? String(model.dropFirst(make.count)) : model).trimmingCharacters(in: .whitespaces) + " "
        let version = all.filter { $0.make == make && name.hasPrefix($0.model + " ") && $0.from <= year && year <= $0.to ?? .max }
        let colour = record.colour?.uppercased() ?? ""
        let bodies = version.map(\.body).reduce(into: [String?]()) { if !$0.contains($1) { $0.append($1) } }
        return bodies.compactMap { body in
            let photos = version.filter { $0.body == body }
            return photos.first { $0.colour == colour } ?? photos.first { $0.colour == nearest[colour] } ?? photos.first
        }
    }

    private static let nearest = ["MAROON": "RED", "CREAM": "WHITE", "BEIGE": "SILVER", "TURQUOISE": "BLUE", "BRONZE": "BROWN", "GOLD": "YELLOW"]

    var image: UIImage? { Bundle.freePark.path(forResource: file, ofType: "heic").flatMap(UIImage.init(contentsOfFile:)) }
    var credit: String { "Photo: \(author), \(licence), edited" }
}
