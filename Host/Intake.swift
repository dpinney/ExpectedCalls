import Foundation

extension Entry {
    var expiry: Date { Date(timeIntervalSince1970: Double(until)) }
    var phone: String { Intake.formatted(number) }
    func contains(_ query: String) -> Bool {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || label.localizedStandardContains(text) { return true }
        let digits = text.filter(\.isNumber)
        return !digits.isEmpty && !text.contains(where: \.isLetter) && String(number).contains(digits)
    }
}

enum Intake {
    // Public number grammar remains in Rules.c. Here we locate candidate spans for human review.
    private static let phone = try! NSRegularExpression(pattern:
        #"(?<![A-Za-z0-9+])(?:\+?1[ .-]?)?(?:\([2-9]\d\d\)|[2-9]\d\d)[ .-]?[2-9]\d\d[ .-]?\d{4}(?![A-Za-z0-9])"#)
    private static let nonPhone = try! NSRegularExpression(pattern:
        #"(?i)(?:\b(?:order|invoice|confirmation|reservation|tracking|ref|account|acct|fax|booking|claim|id|zip|code|ticket)(?:\s+(?:number|no\.?|id))?\s*[:#=-]?\s*|\+\d{1,3}[\s.-]+|[0-9][.-])$"#)
    private static let ext = try! NSRegularExpression(pattern:
        #"(?i)^\s*(?:(?:ext(?:ension)?\.?|x|#|;ext=)\s*:?\s*\d|[.-]\d)"#)
    private static let tag = try! NSRegularExpression(pattern:
        #"(?i)(?:\b(?:tel|phone|call|contact|mobile|cell|office|direct|callback|telephone|text|main|desk|t|m|p))\s*[:=-]?\s*$"#)

    static func formatted(_ n: Int64) -> String {
        String(format: "+1 (%03lld) %03lld-%04lld", n / 10000000 % 1000, n / 10000 % 1000, n % 10000)
    }

    static func strict(_ text: String) -> Int64? {
        guard text.utf8.count <= 4096, !text.utf8.contains(0) else { return nil }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).withCString { ec_parse($0) }
        return value > 0 ? value : nil
    }

    static func scan(_ text: String) -> [Int64] {
        guard text.utf8.count <= 4096, !text.utf8.contains(0) else { return [] }
        let input = text.replacingOccurrences(of: #"[‐‑–—−]"#, with: "-", options: .regularExpression)
            .replacingOccurrences(of: #"[\p{Zs}\t]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var found: [Int64] = []
        for line in input.components(separatedBy: .newlines) {
            let source = line as NSString
            for match in phone.matches(in: line, range: NSRange(location: 0, length: source.length)) {
                let before = source.substring(to: match.range.location)
                let after = source.substring(from: NSMaxRange(match.range))
                let digits = source.substring(with: match.range)
                let lead = NSRange(location: 0, length: (before as NSString).length)
                if nonPhone.firstMatch(in: before, range: lead) != nil ||
                    ext.firstMatch(in: after, range: NSRange(location: 0, length: (after as NSString).length)) != nil { continue }
                if digits.allSatisfy(\.isNumber), digits != line.trimmingCharacters(in: .whitespaces),
                   tag.firstMatch(in: before, range: lead) == nil { continue }
                if let n = strict(digits), !found.contains(n) { found.append(n) }
            }
        }
        return found
    }

    static func title(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let invalid = CharacterSet.controlCharacters.union(.newlines)
        guard (1...48).contains(text.count), text.utf8.count <= 256,
              text.rangeOfCharacter(from: invalid) == nil else { return nil }
        return text
    }
}

enum Edit {
    case refresh, clear, remove(Entry), put(Entry, replacing: Entry?)

    case automatic([Entry])

    enum Problem: LocalizedError {
        case existing, stale, invalid, full
        var errorDescription: String? {
            switch self {
            case .existing: "That number already has a label. Tap the saved entry to edit it."
            case .stale: "This entry changed or expired. Close the editor and try again."
            case .invalid: "Check the number, label and future expiry."
            case .full: "Remove a number first. The limit is 256 active labels."
            }
        }
    }

    func applying(to rows: [Entry], at time: Int64) throws -> [Entry] {
        var next = rows.filter { $0.until > time }
        func index(_ old: Entry) throws -> Int {
            guard let i = next.firstIndex(where: { $0.number == old.number }),
                  next[i] == old else { throw Problem.stale }
            return i
        }
        switch self {
        case .refresh: break
        case .clear: next = []
        case .automatic(let proposed):
            // Rebuild only the automatic subset. Always give manual labels priority.
            next.removeAll { $0.automatic == true }
            var occupied = Set(next.map(\.number))
            for entry in proposed where entry.until > time && next.count < 256 {
                guard entry.automatic == true, entry.label.hasPrefix("Likely "),
                      Intake.strict(String(entry.number)) == entry.number,
                      Intake.title(entry.label) == entry.label else { throw Problem.invalid }
                if occupied.insert(entry.number).inserted { next.append(entry) }
            }
        case .remove(let old): next.remove(at: try index(old))
        case .put(let entry, let old):
            guard entry.automatic != true, entry.until > time, Intake.strict(String(entry.number)) == entry.number,
                  Intake.title(entry.label) == entry.label else { throw Problem.invalid }
            if let old { next.remove(at: try index(old)) }
            guard !next.contains(where: { $0.number == entry.number }) else { throw Problem.existing }
            guard next.count < 256 else { throw Problem.full }
            next.append(entry)
        }
        return next.sorted { $0.number < $1.number }
    }
}
