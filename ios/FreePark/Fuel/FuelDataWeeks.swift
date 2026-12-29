import Foundation

/// Picks the live weekly-prices CSV from gov.uk's content API and parses it. The CSV's own
/// address changes weekly (a fresh upload each week), so the app finds it by asking the content
/// API for the statistics page's attachments rather than hard-coding a URL.
enum FuelDataWeeks {
    /// Only a download from the government's own asset host is ever trusted, whatever the
    /// content API says its attachments' URLs are.
    static let trustedHost = "assets.publishing.service.gov.uk"

    /// `details.attachments[].title` covering "2018 to <year>" — never the superseded
    /// "2003 to 2017" file, and never the Excel/XML attachments that live alongside it.
    static func csvURL(fromContentAPI data: Data) throws -> URL {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let details = obj["details"] as? [String: Any],
              let attachments = details["attachments"] as? [[String: Any]]
        else { throw FuelDataError.decode }

        guard let match = attachments.first(where: { ($0["title"] as? String)?.contains("2018 to") == true }),
              let urlString = match["url"] as? String,
              let url = URL(string: urlString)
        else { throw FuelDataError.decode }

        guard url.scheme == "https", url.host == trustedHost else { throw FuelDataError.badHost(url.host) }
        return url
    }

    /// Oldest first; unparseable rows are skipped. `minRows` guards against a truncated or
    /// wrongly-shaped download silently replacing a good saved copy: the real file has hundreds
    /// of weeks, so anything far short of that is treated as a decode failure, not partial data.
    static func parse(_ data: Data, minRows: Int = 50) throws -> [FuelWeek] {
        guard let text = String(data: data, encoding: .utf8) else { throw FuelDataError.decode }
        let stripped = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let lines = stripped.split(whereSeparator: \.isNewline)
        guard lines.count > 1 else { throw FuelDataError.decode }

        let formatter = DateFormatter()
        formatter.dateFormat = "dd/MM/yyyy"
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.locale = Locale(identifier: "en_GB_POSIX")

        var weeks: [FuelWeek] = []
        for line in lines.dropFirst() {
            let cols = line.components(separatedBy: ",")
            guard cols.count >= 3,
                  let date = formatter.date(from: cols[0].trimmingCharacters(in: .whitespaces)),
                  let petrol = Double(cols[1].trimmingCharacters(in: .whitespaces)),
                  let diesel = Double(cols[2].trimmingCharacters(in: .whitespaces))
            else { continue }
            weeks.append(FuelWeek(date: date, petrol: petrol, diesel: diesel))
        }
        guard weeks.count >= minRows else { throw FuelDataError.decode }
        return weeks.sorted { $0.date < $1.date }
    }
}
