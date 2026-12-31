import Foundation

enum CallSource: String, Codable, CaseIterable, Sendable {
    case calendar, reminder, mail, shared
}

struct CallContext: Sendable {
    let source: CallSource
    let title: String
    let details: String
    let date: Date?
    let end: Date?
    var timed = true
    var hint: InferenceHint? = nil
}

struct CallSuggestion: Identifiable, Sendable {
    var id: Int64 { number }
    let number: Int64
    var label: String
    let title: String
    let sources: [CallSource]
    var reason: String
    let date: Date?
    let expiry: Date
    var score: Int
    var business: String? = nil
    var timing: String? = nil
    var analyzed = false
}

// Keep a small set of facts for imports. Original text and event titles are never serialized.
struct CallEvidence: Codable, Equatable, Sendable {
    let source: CallSource
    let number: Int64
    let date: Date?
    let expiry: Date
    var topics: ContextTopics = .empty
    fileprivate let activity: Activity
    let inbound: Bool
    // Only a grounded direction and allowlisted category may persist with imports.
    var modelDirection: InferenceHint.Direction? = nil
    var modelLabel: String? = nil
    var singleLineNumber: Bool? = nil
    var modelIncoming: Bool { modelDirection == .incoming }
    fileprivate let direct: Bool
    var label: String { activity == .unknown && inbound ? "Callback" : activity.rawValue }

    func repeats(_ other: CallEvidence) -> Bool {
        source == other.source && number == other.number && topics == other.topics &&
            activity == other.activity && inbound == other.inbound && direct == other.direct &&
            singleLineNumber == other.singleLineNumber
    }
}

fileprivate enum Activity: String, Codable, Sendable {
    case delivery = "Delivery", pickup = "Pickup", visit = "Service visit", quote = "Estimate"
    case interview = "Interview", reservation = "Reservation", appointment = "Appointment"
    case unknown = "Expected call"
}

enum SuggestionEngine {
    private struct Pattern {
        private let regex: NSRegularExpression
        init(_ text: String) { regex = try! NSRegularExpression(pattern: text, options: .caseInsensitive) }
        func matches(_ text: String) -> Bool { first(text) != nil }
        func first(_ text: String) -> Range<String.Index>? {
            let range = NSRange(text.startIndex..., in: text)
            guard let result = regex.firstMatch(in: text, range: range) else { return nil }
            return Range(result.range, in: text)
        }
    }

    private static let activities: [(Pattern, Activity)] = [
        (Pattern(#"\b(?:deliver(?:y|ies|ing)?|courier|driver|dispatch|shipment|drop[ -]?off)\b"#), .delivery),
        (Pattern(#"\b(?:pick[ -]?up|ride|taxi|transfer service)\b"#), .pickup),
        (Pattern(#"\b(?:quote|estimate|bid)\b"#), .quote),
        (Pattern(#"\b(?:repair|installation|installer|service (?:visit|window|appointment)|technician|plumber|electrician|contractor|inspection)\b"#), .visit),
        (Pattern(#"\b(?:interview|recruiter|phone screen)\b"#), .interview),
        (Pattern(#"\b(?:reservation|booking|check[ -]?in)\b"#), .reservation),
        (Pattern(#"\b(?:appt|appointment|consult(?:ation)?|follow[ -]?up|telehealth|dentist|clinic)\b"#), .appointment)
    ]
    private static let incoming = Pattern(#"\b(?:callback|call(?:ing)? (?:you|from)|(?:will|may|might|should|ll) (?:be )?(?:call(?:ing)?|ring)|(?:expect(?:ing)?|receive|await(?:ing)?|wait(?:ing)? for) (?:\w+ ){0,3}call|return (?:my|your) call|incoming call)\b"#)
    private static let outgoing = Pattern(#"(?m)(?:^\s*(?:please )?(?:call|contact|text) |\b(?:please call|need to call|call (?:me|us|them|back)|reach us|give us a call|contact us|customer (?:support|service))\b)"#)
    private static let selfCall = Pattern(#"\b(?:I (?:will|should|might)|I['’]ll) (?:be )?call(?:ing)?\b"#)
    private static let tagged = Pattern(#"\b(?:phone|tel|mobile|cell|direct|office|desk|callback|contact)\b"#)
    private static let ignore = Pattern(#"\b(?:cancell?ed|cancell?ation(?! policy)|do not call|don['’]t call|won['’]t call|will not call|not expecting (?:a )?call|no (?:phone )?calls?|no callback|no longer needed|spam|scam|phishing|lottery|gift cards?|verification code|one[ -]time (?:password|code)|security alert|limited[ -]time offer|promo code|shop now|special offer)\b"#)
    private static let conference = Pattern(#"\b(?:(?:dial|call)[ -]in|conference (?:id|code|call|bridge)|meeting (?:id|passcode)|join (?:by |via )?phone|one tap mobile|passcode|zoom|meet\.google|teams\.microsoft|teams meeting|webex|google meet)\b"#)
    private static let recipient = Pattern(#"\b(?:your (?:phone|mobile|number)|customer (?:phone|number)|(?:call|text|reach|contact)(?:ing)? you (?:at|on)|fax|text only)\b"#)
    private static let footer = Pattern(#"(?m)\b(?:unsubscribe|manage (?:your )?(?:email )?preferences|view (?:this email )?in (?:a |your )?browser|privacy policy|all rights reserved)\b|^\s*(?:>+|On [^\n]{1,200} wrote:|--+\s*Original Message)"#)

    static func usefulForLookup(_ context: CallContext) -> Bool {
        let text = context.title + "\n" + context.details
        return context.hint?.direction != .outgoing && !ignore.matches(text) && !conference.matches(text) &&
            !outgoing.matches(text) && !selfCall.matches(text) &&
            (incoming.matches(text) || activities.contains { $0.0.matches(text) } || context.hint?.business != nil)
    }

    static func explicitIncoming(_ context: CallContext) -> Bool {
        let raw = context.title + "\n" + context.details
        let conflicting = raw.replacingOccurrences(of: #"(?im)^\s*call from\b"#, with: "", options: .regularExpression)
        return !outgoing.matches(conflicting) && !selfCall.matches(raw) &&
            raw.range(of: #"(?i)\b(?:might|may|should|could|missed|voicemail|previously|call back|call them|return their call|if needed|if necessary)\b"#, options: .regularExpression) == nil
    }

    private static let hour: TimeInterval = 3600
    private static func expiry(_ context: CallContext, now: Date) -> Date? {
        let time = context.date ?? now
        switch context.source {
        case .calendar:
            guard context.date != nil, time <= now + 168 * hour else { return nil }
            return min(max(time, context.end ?? time), now + 168 * hour) + 4 * hour
        case .reminder:
            guard time >= now - 24 * hour, time <= now + 168 * hour else { return nil }
            return context.end ?? (time + 24 * hour)
        case .mail, .shared:
            guard time <= now + 300 else { return nil }
            return time + 72 * hour
        }
    }

    static func evidence(_ context: CallContext, now: Date) -> [CallEvidence] {
        guard let until = expiry(context, now: now), until > now else { return [] }
        let imported = context.source == .mail || context.source == .shared
        let title = String(decoding: context.title.utf8.prefix(512), as: UTF8.self)
        var text = title + "\n" + String(decoding: context.details.utf8.prefix(16384), as: UTF8.self)
        guard text.utf8.filter({ (48...57).contains($0) }).count >= 10 else { return [] }
        if imported, let cutoff = footer.first(text) { text = String(text[..<cutoff.lowerBound]) }
        guard !ignore.matches(text), !conference.matches(text), imported || !selfCall.matches(text) else { return [] }

        // Avoid assigning one callback cue to every phone in an email signature.
        var hits: [(number: Int64, line: String)] = []
        for piece in text.split(whereSeparator: { $0.isNewline }) {
            let line = String(piece)
            guard line.utf8.count >= 10, line.utf8.contains(where: { (48...57).contains($0) }),
                  !recipient.matches(line), !line.contains("://") else { continue }
            let numbers = Intake.scan(line)
            guard numbers.count == 1, let number = numbers.first else { continue }
            hits.append((number, line))
            if hits.count > 8 { return [] }
        }
        guard !hits.isEmpty else { return [] }
        let onlyOne = Set(hits.map { $0.number }).count == 1
        if onlyOne { hits = [hits.first(where: { tagged.matches($0.line) }) ?? hits[0]] }
        let activity = activities.first { $0.0.matches(text) }?.1 ?? .unknown
        let incomingText = incoming.matches(text)
        let outgoingText = outgoing.matches(text)
        return hits.compactMap { hit in
            let localCue = incoming.matches(hit.line)
            // A promise elsewhere in the message must not turn a separate
            // "call customer support" line into the expected caller.
            if !localCue && outgoing.matches(hit.line) { return nil }
            let inbound = onlyOne ? incomingText : localCue
            if !onlyOne && incomingText && !inbound { return nil }
            if !inbound && (onlyOne ? outgoingText : outgoing.matches(hit.line)) { return nil }
            var hitEvidence = CallEvidence(source: context.source, number: hit.number, date: context.date ?? (imported ? now : nil),
                                expiry: until, activity: onlyOne || inbound ? activity : .unknown, inbound: inbound,
                                direct: tagged.matches(hit.line))
            hitEvidence.singleLineNumber = onlyOne && Intake.scan(text) == [hit.number]
            if onlyOne, let hint = context.hint {
                hitEvidence.modelDirection = hint.direction
                hitEvidence.modelLabel = hint.label
            }
            return hitEvidence
        }
    }

    // Points order review candidates. They aren't a caller identity or a probability.
    private static func points(_ item: CallEvidence, now: Date) -> Int {
        let age = abs((item.date ?? .distantPast).timeIntervalSince(now)) / hour
        var score: Int
        switch item.source {
        case .calendar, .reminder:
            score = 14 + (age <= 4 ? 27 : age <= 24 ? 20 : age <= 72 ? 10 : 4)
        case .mail, .shared:
            score = 8 + (age <= 6 ? 12 : age <= 24 ? 8 : 2)
        }
        if item.inbound { score += 54 }
        else if item.modelIncoming { score += 40 }
        if item.activity != .unknown { score += 32 }
        if item.direct { score += 10 }
        return score
    }

    static func rank(_ contexts: [CallContext], now: Date, stored: [CallEvidence] = []) -> [CallSuggestion] {
        typealias Hit = (item: CallEvidence, title: String, score: Int, inferred: Bool)
        var hits: [Hit] = []
        func add(_ item: CallEvidence, title: String = "", inferred: Bool = false) {
            guard item.expiry > now, Intake.strict(String(item.number)) == item.number else { return }
            let heading = String(title.prefix(72)).components(separatedBy: .controlCharacters)
                .joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            hits.append((item, heading.isEmpty ? item.label : heading, points(item, now: now), inferred))
        }
        let live = contexts.prefix(512).filter { $0.hint?.direction != .outgoing }
        let imports = stored.prefix(512).filter { $0.expiry > now && $0.modelDirection != .outgoing }
        for item in imports { add(item) }
        for context in live {
            if Task.isCancelled { return [] }
            for item in evidence(context, now: now) { add(item, title: context.title) }
        }
        for match in ContextTopics.correlate(stored: imports, contexts: live, now: now) {
            add(match.item, title: match.title, inferred: true)
        }

        let groups = Dictionary(grouping: hits, by: { $0.item.number })
        let ranked: [CallSuggestion] = groups.compactMap { number, matches in
            guard let best = matches.max(by: { $0.score < $1.score }) else { return nil }
            let item = best.item
            let sources = CallSource.allCases.filter { source in matches.contains { $0.item.source == source } }
            let tasks = matches.filter { $0.item.source == .calendar || $0.item.source == .reminder }
            let exact = tasks.filter { !$0.inferred }
            let anchor = (exact.isEmpty ? tasks : exact).max(by: { $0.score < $1.score }) ?? best
            guard !tasks.isEmpty || item.inbound || item.modelIncoming || item.activity != .unknown else { return nil }
            // A unique name pair can surface a plain appointment today, but
            // must contribute less than an exact number in a second source.
            let bonus = anchor.inferred ? 4 : tasks.isEmpty ? 0 : 16 * (sources.count - 1)
            let score = best.score + bonus
            guard score >= 46 else { return nil }
            let reason: String
            if anchor.inferred { reason = "Possible match by name · Number from Mail" }
            else if item.modelIncoming && !item.inbound { reason = "Possible incoming call" }
            else if item.inbound { reason = "Callback mentioned" }
            else if item.activity != .unknown { reason = "\(item.label) details" }
            else { reason = "Phone number near a scheduled task" }
            let fallback = anchor.item.activity == .unknown ? item.label : anchor.item.label
            let label = anchor.item.modelLabel ?? item.modelLabel ?? fallback
            let hint = live.first { $0.source == anchor.item.source && $0.date == anchor.item.date &&
                $0.hint != nil && String($0.title.prefix(72)) == anchor.title }?.hint
            let analyzed = hint != nil || item.modelDirection != nil || anchor.item.modelDirection != nil
            return CallSuggestion(number: number, label: label, title: anchor.title, sources: sources,
                                  reason: reason, date: anchor.item.date, expiry: anchor.item.expiry, score: score,
                                  business: hint?.business, timing: hint?.timing, analyzed: analyzed)
        }
        return ranked.sorted { $0.score == $1.score ? $0.number < $1.number : $0.score > $1.score }
    }
}
