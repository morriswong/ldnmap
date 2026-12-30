import Foundation
import UIKit

/// The picture for the driver's car: their own, or one of the same model from Wikimedia Commons, which has to be credited.
struct CarPhoto: Codable, Equatable, Sendable {
    struct Credit: Codable, Equatable, Sendable {
        let text: String
        let page: URL
    }
    let jpeg: Data
    var credit: Credit?      // nil: the driver's own

    /// The driver's own photo, made smaller, which also drops where it was taken.
    init?(own data: Data) {
        guard let image = UIImage(data: data) else { return nil }
        let scale = min(1, 1200 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        guard let jpeg = image.preparingThumbnail(of: size)?.jpegData(compressionQuality: 0.85) else { return nil }
        self.jpeg = jpeg
    }
    init(jpeg: Data, credit: Credit) { self.jpeg = jpeg; self.credit = credit }

    // MARK: On this phone

    private static let file = URL.applicationSupportDirectory.appending(path: "car-photo.plist")
    static func load() -> CarPhoto? { (try? Data(contentsOf: file)).flatMap { try? PropertyListDecoder().decode(CarPhoto.self, from: $0) } }
    static func save(_ photo: CarPhoto?) {
        guard let photo else { try? FileManager.default.removeItem(at: file); return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? PropertyListEncoder().encode(photo).write(to: file, options: [.atomic, .completeFileProtection])
    }
}

protocol CarPhotoFinding: Sendable {
    /// Nil when there's no photo of that model; throws when it's worth trying again later.
    func photo(of car: PlateRecord) async throws -> CarPhoto?
}

/// Looks for the same make, model and year on Wikimedia Commons. It's told those three things, never the number plate.
struct CommonsPhotos: CarPhotoFinding {
    var send: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }

    struct Found: Decodable {
        struct Page: Decodable {
            struct Info: Decodable {
                struct Value: Decodable { let value: String }
                let thumburl, descriptionurl: URL?
                let extmetadata: [String: Value]?
            }
            let title: String
            let index: Int
            let imageinfo: [Info]?
        }
        struct Query: Decodable { let pages: [String: Page] }
        struct Problem: Decodable { let code: String }
        let query: Query?
        let error: Problem?
    }

    func photo(of car: PlateRecord) async throws -> CarPhoto? {
        guard let make = car.make, let model = Self.modelName(car.model) else { return nil }
        for search in [car.year.map { "\($0) \(make) \(model) front" }, "\(make) \(model) front"].compactMap({ $0 }) {
            let pages = try await pages(search)
            guard let title = Self.best(pages.map(\.title), make: make, model: model, year: car.year),
                  let info = pages.first(where: { $0.title == title })?.imageinfo?.first, let url = info.thumburl, let page = info.descriptionurl else { continue }
            let jpeg = try await get(url)
            guard UIImage(data: jpeg) != nil else { continue }
            return CarPhoto(jpeg: jpeg, credit: .init(text: Self.credit(info.extmetadata ?? [:]), page: page))
        }
        return nil
    }

    private func pages(_ search: String) async throws -> [Found.Page] {
        var url = URLComponents(string: "https://commons.wikimedia.org/w/api.php")!
        url.queryItems = ["action": "query", "format": "json", "generator": "search", "gsrsearch": search, "gsrnamespace": "6", "gsrlimit": "20",
                          "prop": "imageinfo", "iiprop": "url|extmetadata", "iiurlwidth": "960", "iiextmetadatafilter": "Artist|LicenseShortName"]
            .map(URLQueryItem.init)
        let found = try JSONDecoder().decode(Found.self, from: try await get(url.url!))
        if found.error != nil { throw URLError(.badServerResponse) }     // usually "search is too busy"
        return (found.query?.pages.values).map { $0.sorted { $0.index < $1.index } } ?? []
    }

    private func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("CanPark/1.0 (iPhone app)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await send(request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    // MARK: Choosing

    /// The part of "GOLF GTD TDI S-A" that names the car: "GOLF". Short or shared words need the next one too: "A 180", "MODEL 3".
    static func modelName(_ model: String?) -> String? {
        let words = (model ?? "").split(separator: " ")
        guard let first = words.first else { return nil }
        let needsMore = first.count < 3 && Int(first) == nil || ["MODEL", "RANGE", "GRAND", "SANTA"].contains(first) || words.dropFirst().first == "SERIES"
        return words.prefix(needsMore ? 2 : 1).joined(separator: " ")
    }

    /// The title nearest the car's year. One that names a year more than four away is another generation, so it's left out.
    static func best(_ titles: [String], make: String, model: String, year: Int?) -> String? {
        let others = ["rear", "back", "interior", "engine", "dashboard", "wheel", "badge", "logo", "police", "taxi", "crash", "wreck", "toy", "cabin", "boot"]
        func words(_ s: String) -> String { " " + s.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " " }
        func score(_ title: String) -> Int? {
            let t = words(title)
            guard t.contains(words(make)), t.contains(words(model)), !others.contains(where: { t.contains(" \($0) ") }) else { return nil }
            let gaps = t.split(separator: " ").compactMap { Int($0) }.filter { (1950...2100).contains($0) }.map { abs($0 - (year ?? $0)) }
            guard let gap = gaps.min() else { return 45 - (t.contains(" front ") ? 5 : 0) }
            return gap > 4 ? nil : gap * 10 - (t.contains(" front ") ? 5 : 0)
        }
        return titles.compactMap { t in score(t).map { (t, $0) } }.min { $0.1 < $1.1 }?.0
    }

    static func credit(_ about: [String: Found.Page.Info.Value]) -> String {
        let artist = about["Artist"]?.value.replacing(/<[^>]+>/, with: "").replacing("&amp;", with: "&").trimmingCharacters(in: .whitespacesAndNewlines)
        return ["Photo: " + (artist.flatMap { $0.isEmpty ? nil : $0 } ?? "Wikimedia Commons"), about["LicenseShortName"]?.value].compactMap { $0 }.joined(separator: ", ")
    }
}
