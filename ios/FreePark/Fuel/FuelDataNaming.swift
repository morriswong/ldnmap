import Foundation

/// Tidies the fuel site's station names and addresses for display. Many names are ALL CAPS
/// ("SAINSBURYS LOWER RICHMOND ROAD") or all lower case ("gulf"); addresses have double spaces
/// and stray commas from how they were entered. A name or address that's already sensibly mixed
/// case (most are) is left alone bar whitespace/comma cleanup, since re-casing it could only make
/// it worse.
enum FuelDataNaming {
    static func tidyStationName(_ raw: String) -> String { tidy(raw) ?? raw }

    static func tidyAddress(_ raw: String?) -> String? {
        guard let raw, let tidied = tidy(raw), !tidied.isEmpty else { return nil }
        return tidied
    }

    private static func tidy(_ raw: String) -> String? {
        let segments = raw.split(separator: ",").compactMap { seg -> String? in
            let words = seg.split(separator: " ", omittingEmptySubsequences: true)
            return words.isEmpty ? nil : words.joined(separator: " ")
        }
        guard !segments.isEmpty else { return nil }
        let cleaned = segments.joined(separator: ", ")
        // Only re-case a name/address that's "shouting" throughout (all caps, or all lower case).
        // One that already mixes case is presumed already readable.
        guard isShouting(cleaned) else { return cleaned }
        return segments.map { segment in
            segment.split(separator: " ").map(tidyWord).joined(separator: " ")
        }.joined(separator: ", ")
    }

    private static func isShouting(_ s: String) -> Bool {
        let letters = s.filter { $0.isLetter }
        guard !letters.isEmpty else { return false }
        return letters.allSatisfy(\.isUppercase) || letters.allSatisfy(\.isLowercase)
    }

    /// Title-cases a word, except a number ("A40", "SW3") or a short word with no vowel ("BP",
    /// "MFG", "TGC") — almost never a real English word, almost always an initialism — which is
    /// kept upper case instead.
    private static func tidyWord(_ word: Substring) -> String {
        let letters = word.filter(\.isLetter)
        guard !letters.isEmpty else { return String(word) }
        let hasDigit = word.contains(where: \.isNumber)
        let hasNoVowel = !letters.lowercased().contains(where: { "aeiou".contains($0) })
        if hasDigit || (letters.count <= 4 && hasNoVowel) { return word.uppercased() }
        return word.prefix(1).uppercased() + word.dropFirst().lowercased()
    }
}
