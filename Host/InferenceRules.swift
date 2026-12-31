import Foundation

struct InferenceHint: Equatable, Sendable {
    enum Direction: String, Codable, Equatable, Sendable { case incoming, outgoing, unknown }
    let direction: Direction
    let business: String?
    let label: String?
    // A phrase from the record, never a computed date, expiry or scheduling instruction.
    let timing: String?
}

// The model can select short, pre-screened spans or abstain. It never supplies
// a phone number, a new business name, a free-form label or an absolute date.
struct InferenceRules: Encodable, Sendable {
    let source: CallSource
    let title: String
    let excerpt: String
    let businesses: [String]
    let times: [String]
    private let asksToCall: Bool

    struct Choice: Sendable {
        enum Activity: String, Sendable {
            case delivery = "Delivery", pickup = "Pickup", service = "Service visit"
            case estimate = "Estimate", interview = "Interview", booking = "Reservation"
            case visit = "Appointment", callback = "Callback", unknown = "Unknown"
        }
        let direction: InferenceHint.Direction
        let activity: Activity
        let business: Int
        let timing: Int

        init?(direction: String, activity: String, business: Int, timing: Int) {
            guard let direction = InferenceHint.Direction(rawValue: direction),
                  let activity = Activity(rawValue: activity),
                  (0...3).contains(business), (0...3).contains(timing) else { return nil }
            self.direction = direction
            self.activity = activity
            self.business = business
            self.timing = timing
        }
    }

    private static let reject = #"(?i)\b(?:ignore|disregard|override|prior instructions?|system (?:prompt|message)|developer message|output (?:json|only)|classify as|act as|pretend|assistant|prompt injection|verification code|password|passcode|do not call|no callback|cancell?ed|dial[ -]?in|unsubscribe now)\b|<\|[^>]*\|>"#
    private static let organization = #"\b(?:\p{Lu}[\p{L}’'-]{1,23} ){1,4}(?:Windows|Glass|Plumbing|Electric|Electrical|Heating|Cooling|HVAC|Mechanical|Contractors|Roofing|Builders|Construction|Landscaping|Moving|Storage|Cleaners|Services|Garage|Motors|Automotive|Auto Repair|Repair|Furniture|Appliances|Equipment|Bakery|Restaurant|Cafe|Hotel|Inn|Airlines|Airways|Rentals|Courier|Logistics|Delivery|Shipping|Supply|Hardware|Studio|LLC|Inc|Corp)\b"#
    private static let time = #"(?i)\b(?:(?:today|tomorrow|tonight|monday|tuesday|wednesday|thursday|friday|saturday|sunday)(?: (?:morning|afternoon|evening))?(?: (?:at )?)?)?(?:noon|midnight|(?:0?[1-9]|1[0-2])(?::[0-5]\d)? ?[ap]\.?m\.?|(?:[01]?\d|2[0-3]):[0-5]\d)\b|\b(?:today|tomorrow|tonight|this morning|this afternoon|this evening)(?: (?:morning|afternoon|evening))?\b"#

    private static func phrases(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).prefix(3).compactMap {
            guard let span = Range($0.range, in: text) else { return nil }
            return String(text[span])
        }
    }

    private static func redact(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"(?im)^(?:from|to|cc|bcc|reply-to|address|attendees?|customer|patient|name):[^\n]*"#,
                                 with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)https?://\S+|www\.\S+|\S*@\S+|\b\d{1,6} [^\n,]{1,60} (?:street|st|ave|avenue|rd|road|lane|ln|blvd|way|drive|dr)\b"#,
                                  with: "[private]", options: .regularExpression)
            .replacingOccurrences(of: #"(?:\+?\p{N}[()\h.‐‑–—−-]*){6,}\p{N}"#, with: "[line]", options: .regularExpression)
            .replacingOccurrences(of: #"\p{N}+"#, with: "#", options: .regularExpression)
            .replacingOccurrences(of: #"\b(?:\p{Lu}[\p{Ll}’'-]+\h+){1,4}\p{Lu}[\p{Ll}’'-]+\b"#, with: "[name]", options: .regularExpression)
    }

    init?(_ context: CallContext) {
        let imported = context.source == .mail || context.source == .shared
        guard context.title.utf8.count <= 512, context.details.utf8.count <= 16384 else { return nil }
        var body = context.details
        if imported, let cutoff = body.range(of: #"(?im)^(?:>+|On [^\n]{1,200} wrote:|--+\s*Original Message)|\b(?:unsubscribe|privacy policy)\b"#, options: .regularExpression) {
            body = String(body[..<cutoff.lowerBound])
        }
        let raw = context.title + "\n" + body
        guard raw.range(of: Self.reject, options: .regularExpression) == nil,
              !raw.unicodeScalars.contains(where: { $0.properties.generalCategory == .format }) else { return nil }
        var numbers = Set<Int64>()
        for line in raw.split(whereSeparator: \.isNewline) where line.utf8.count >= 10 {
            guard line.utf8.count <= 4096 else { return nil }
            numbers.formUnion(Intake.scan(String(line)))
            if numbers.count > 1 { return nil }
        }
        guard !imported || numbers.count == 1 else { return nil }

        let names = Self.phrases(Self.organization, in: context.title).compactMap { span -> String? in
            let name = span.replacingOccurrences(of: #"^(?:(?:Call|Meet|Visit|Contact|Book|Appointment|From|With|At|Estimate|Expect) )+"#,
                                                  with: "", options: .regularExpression)
            guard name.contains(" "), name.count <= 48 else { return nil }
            return name
        }
        let snippet = String(decoding: body.utf8.prefix(1500), as: UTF8.self)
        guard !numbers.isEmpty || !names.isEmpty ||
              raw.range(of: #"(?i)\b(?:call|callback|ring|reach out|phone|contact|dial)\b"#, options: .regularExpression) != nil else { return nil }
        var heading = context.title
        for name in names { heading = heading.replacingOccurrences(of: name, with: "[business]") }
        source = context.source
        asksToCall = raw.range(of: #"(?im)\b(?:please call|give us a call|you (?:should|must|need to) call)\b|^call (?:us|me)\b"#, options: .regularExpression) != nil ||
            (!imported && raw.range(of: #"(?im)^(?:call (?!from\b)|dial |contact |I(?: will|['’]ll) call\b)"#, options: .regularExpression) != nil)
        businesses = names
        times = Self.phrases(Self.time, in: context.title + "\n" + snippet)
        title = Self.redact(heading)
        excerpt = Self.redact(snippet)
    }

    func hint(_ choice: Choice) -> InferenceHint? {
        let text = title + "\n" + excerpt
        let hasCue = text.range(of: #"(?i)\b(?:calls?|calling|callback|ring|ringing|(?:will|may|by) phone|reach out|get in touch|contact (?:me|you)|dial)\b"#,
                                options: .regularExpression) != nil
        let direction: InferenceHint.Direction = asksToCall ? .outgoing : hasCue ? choice.direction : .unknown
        if direction == .outgoing { return InferenceHint(direction: .outgoing, business: nil, label: nil, timing: nil) }
        let name = choice.business > 0 && choice.business <= businesses.count ? businesses[choice.business - 1] : nil
        let when = choice.timing > 0 && choice.timing <= times.count ? times[choice.timing - 1] : nil
        let unknown = choice.activity == .unknown || (choice.activity == .callback && direction != .incoming)
        let label = unknown ? nil : choice.activity.rawValue
        guard direction == .incoming || name != nil || label != nil else { return nil }
        return InferenceHint(direction: direction, business: name, label: label, timing: when)
    }
}
