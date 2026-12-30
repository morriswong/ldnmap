import Foundation

/// What DVSA and DVLA say about a car today.
struct PlateRecord: Codable, Equatable, Sendable {
    let registration: String
    var make, model, colour: String?
    var year: Int?
    var taxStatus, taxDue, motStatus, motExpiry: String?     // dates as "2027-02-14"
    // Newer answers only, and any of them can be missing (PlateDetails.swift).
    var fuel: String? = nil, engineSize: Int? = nil, firstUsed: String? = nil, co2: Int? = nil, euro: String? = nil
    var recall: Bool? = nil      // nil when DVSA hasn't said
    var lastTest: MOTTest? = nil

    /// "Volkswagen Golf", "BMW 320D": short names and ones with numbers stay as they are.
    var name: String? {
        let words = [make, model].compactMap { $0 }.joined(separator: " ").split(separator: " ")
        return words.isEmpty ? nil : words.map { $0.count < 4 || $0.contains(where: \.isNumber) ? String($0) : $0.capitalized }.joined(separator: " ")
    }
    /// "AB12 CDE, Red, 2017"
    var about: String { [Plate.spaced(registration), colour?.capitalized, year.map(String.init)].compactMap { $0 }.joined(separator: ", ") }
}

struct PlateLookupError: Error, Equatable {
    let message: String
    static let off = PlateLookupError(message: "Number plate lookup isn’t switched on yet. You can add your dates on the My car page for now.")
    static let down = PlateLookupError(message: "The lookup isn’t answering. Try again later.")      // as our server puts it
    static let offline = PlateLookupError(message: "Couldn’t look up your car. Check your connection.")
}

protocol PlateLooking: Sendable {
    func find(_ plate: String) async throws -> PlateRecord
}

/// Asks our own server, which holds the keys. The plate goes in the body, never the address.
struct PlateLookup: PlateLooking {
    static let url = URL(string: "https://freeparkldn.pages.dev/api/vehicle")!
    var send: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession(configuration: .ephemeral).data(for: $0) }

    func find(_ plate: String) async throws -> PlateRecord {
        var request = URLRequest(url: Self.url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["registration": plate])
        guard let (data, response) = try? await send(request) else { throw PlateLookupError.offline }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200, let found = try? JSONDecoder().decode(PlateRecord.self, from: data) { return found }
        struct Problem: Decodable { let error: String; let off: Bool? }
        // A page instead of an answer means the server doesn't have the lookup yet, unless it's Cloudflare's own error page.
        guard let problem = try? JSONDecoder().decode(Problem.self, from: data) else { throw status >= 500 ? PlateLookupError.down : .off }
        if problem.off == true { throw PlateLookupError.off }
        throw PlateLookupError(message: problem.error)
    }
}

enum Plate {
    /// "ab12 cde" → "AB12CDE", or nil when it can't be a UK plate.
    static func tidy(_ text: String) -> String? {
        let p = text.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        return p.wholeMatch(of: /(?=.*[A-Z])(?=.*[0-9])[A-Z0-9]{2,7}/) == nil ? nil : p
    }
    /// As it's written on the car: "AB12 CDE".
    static func spaced(_ plate: String) -> String {
        plate.wholeMatch(of: /[A-Z]{2}[0-9]{2}[A-Z]{3}/) == nil ? plate : "\(plate.prefix(4)) \(plate.suffix(3))"
    }
}
