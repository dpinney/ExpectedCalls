import Foundation

enum BusinessQuery {
    // A title is never the query. Suggest a short name only for recognizable
    // businesses. Personal names, long prose and ambiguous subjects stay blank.
    private static let businessWords = Set("""
        llc inc corp company co ltd garage auto automotive repair motors tires collision
        plumbing heating cooling hvac electric electrical roofing construction contractors
        supply hardware appliances flooring landscaping cleaning movers moving storage
        paint glass locksmith oil energy power water utilities cable internet communications
        courier express shipping delivery freight logistics transport taxi rental rentals
        hotel inn resort spa salon gym studio fitness cleaners store market furniture
        restaurant kitchen grill pizza cafe café bakery bar bank insurance credit union
        dental dentistry clinic hospital health medical pharmacy care veterinary
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    static func seed(_ value: String) -> String {
        guard value.utf8.count <= 256, value.rangeOfCharacter(from: .controlCharacters) == nil else { return "" }
        var name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip a leading task and any trailing explanation. Never try to
        // extract identifiers, appointment times, addresses or names of people.
        name = name.replacingOccurrences(
            of: #"(?i)^(?:(?:\w+ ){0,2}(?:appointment|appt|estimate|delivery|service|visit|interview|pickup|reservation|repair|quote|callback|call) (?:at|with|from|by)|call(?: back)?|callback|contact|confirm|appointment|appt|estimate|delivery|pickup|reservation|quote)\b[ :–—-]+"#,
            with: "", options: .regularExpression)
        if let tail = name.range(of: #"(?i)(?:[·|:;(–—]|\s+-\s+|\s+(?:about|appointment|appt|callback|called|confirmed|delivery|estimate|for|interview|pickup|quote|reservation|service visit|today|tomorrow|visit|will)\b)"#, options: .regularExpression) {
            name = String(name[..<tail.lowerBound])
        }
        let parts = name.split(whereSeparator: \.isWhitespace)
        guard (2...6).contains(parts.count),
              let last = parts.last?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")),
              businessWords.contains(last),
              name.range(of: #"(?i)\b(?:account|at|back|birthday|call|case|code|dad|doctor|dr|email|family|from|home|id|invoice|meeting|mom|my|order|patient|personal|phone|private|reminder|test|the|to|with|your)\b"#,
                         options: .regularExpression) == nil,
              name.allSatisfy({ $0.isLetter || " .&'’,-".contains($0) }),
              parts.first?.contains(where: \.isLetter) == true else { return "" }
        return Intake.title(parts.joined(separator: " ")) ?? ""
    }

    // Used for both the preview and MKLocalSearch. Reject invisible controls
    // and pasted blocks that cannot be reviewed in the two fields.
    static func preview(name: String, area: String) -> String? {
        let terms = [name, area].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard terms.allSatisfy({ term in
            term.utf8.count <= 256 && term.count <= 80 &&
            term.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil &&
            term.contains(where: { $0.isLetter || $0.isNumber })
        }) else { return nil }
        return terms.joined(separator: ", ")
    }
}

struct BusinessListing: Identifiable {
    var id: Int64 { number }
    let number: Int64
    let name: String
    let address: String

    init?(name: String?, address: String?, phone: String?, country: String?) {
        guard let phone, phone.utf8.count <= 128, let name,
              let label = Intake.title(String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))) else { return nil }
        let digits = phone.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{200E}\u{200F}")))
            .replacingOccurrences(of: #"[‐‑–—−]"#, with: "-", options: .regularExpression)
            .replacingOccurrences(of: #"\p{Zs}"#, with: " ", options: .regularExpression)
        // Never turn an international local number into a plausible US one.
        guard digits.hasPrefix("+1") || ["US", "CA", "PR", "VI", "GU", "AS", "MP"].contains(country ?? ""),
              digits.allSatisfy({ $0.isNumber || "+ ().-".contains($0) }),
              let normalized = Intake.strict(digits) else { return nil }
        self.name = label
        self.number = normalized
        self.address = address?.split(whereSeparator: \.isNewline).joined(separator: ", ") ?? ""
    }

    static func unique(_ listings: [BusinessListing]) -> [BusinessListing] {
        var seen = Set<Int64>()
        return listings.filter { seen.insert($0.number).inserted }
    }
}
