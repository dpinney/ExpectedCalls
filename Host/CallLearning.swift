import Foundation

// Only explicit review decisions enter this model. It can reorder existing
// candidates, but cannot invent a number or identify a caller.
struct CallLearning: Codable, Equatable, Sendable {
    enum Outcome: String, Codable, Sendable { case accepted, hidden, corrected }

    // Only this fixed vocabulary may leave the review screen. Never persist a
    // business name, user-entered label, subject, event title or explanation.
    private enum Category: String, Codable, Sendable {
        case delivery = "Delivery", pickup = "Pickup", visit = "Service visit", quote = "Estimate"
        case interview = "Interview", reservation = "Reservation", appointment = "Appointment", callback = "Callback"
    }

    private static let limit = 256
    private static let day: TimeInterval = 86400
    private static func dayIndex(_ date: Date) -> Double {
        (date.timeIntervalSinceReferenceDate / day).rounded(.down)
    }

    private struct Vote: Codable, Equatable, Sendable {
        let number: Int64
        let reviewed: Date
        let occurrenceDay: Double?
        let outcome: Outcome
        let sources: Set<CallSource>
        let category: Category?

        func active(at now: Date) -> Bool {
            let days = now.timeIntervalSince(reviewed) / CallLearning.day
            let limit: Double = outcome == .hidden ? 7 : outcome == .corrected ? 30 : 90
            return days >= 0 && days < limit
        }
    }

    private var votes: [Vote] = []
    var count: Int { votes.count }
    init() {}

    init(from decoder: Decoder) throws {
        let stored = try decoder.singleValueContainer().decode([Vote].self)
        votes = Array(stored.suffix(Self.limit))
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        try box.encode(votes)
    }

    mutating func prune(now: Date) { votes.removeAll { !$0.active(at: now) } }
    mutating func forget(_ source: CallSource) { votes.removeAll { $0.sources.contains(source) } }
    mutating func unhide() { votes.removeAll { $0.outcome == .hidden } }

    mutating func record(_ item: CallSuggestion, outcome: Outcome, now: Date) {
        guard outcome != .accepted || (item.expiry > now && !item.sources.isEmpty) else { return }
        append(Vote(number: item.number, reviewed: now, occurrenceDay: item.date.map(Self.dayIndex),
                    outcome: outcome, sources: Set(item.sources), category: Category(rawValue: item.label)))
    }

    mutating func recordCorrection(_ number: Int64, now: Date) {
        append(Vote(number: number, reviewed: now, occurrenceDay: nil, outcome: .corrected,
                    sources: [], category: nil))
    }

    private mutating func append(_ vote: Vote) {
        guard Intake.strict(String(vote.number)) == vote.number else { return }
        prune(now: vote.reviewed)
        let prior = votes.filter { $0.number == vote.number }
        switch vote.outcome {
        case .accepted:
            // Same-day review repeats and the same event reviewed on later
            // days each get just one vote. Undated reminders can never confer trust.
            guard !prior.contains(where: {
                $0.outcome != .accepted || $0.occurrenceDay == vote.occurrenceDay ||
                    Self.dayIndex($0.reviewed) == Self.dayIndex(vote.reviewed)
            }) else { return }
        case .hidden, .corrected:
            guard !prior.contains(where: { $0.outcome == .corrected || $0.outcome == vote.outcome }) else { return }
            // Don't let old approvals regain authority after the penalty expires.
            votes.removeAll { $0.number == vote.number }
        }
        votes.append(vote)
        if votes.count > Self.limit { votes.removeFirst() }
    }

    func discouraged(_ number: Int64, now: Date) -> Bool {
        votes.contains { $0.number == number && $0.outcome != .accepted && $0.active(at: now) }
    }

    func trusted(_ number: Int64, now: Date) -> Bool {
        guard !discouraged(number, now: now) else { return false }
        var reviewDays = Set<Double>(), eventDays = Set<Double>()
        for vote in votes where vote.number == number && vote.outcome == .accepted {
            let age = now.timeIntervalSince(vote.reviewed)
            guard age >= 0, age < 30 * Self.day, let day = vote.occurrenceDay else { continue }
            reviewDays.insert(Self.dayIndex(vote.reviewed))
            eventDays.insert(day)
        }
        return reviewDays.count >= 2 && eventDays.count >= 2
    }

    func adjust(_ items: [CallSuggestion], now: Date) -> [CallSuggestion] {
        var numberScores: [Int64: Double] = [:]
        var recent: [Int64: Outcome] = [:]
        var sources: [CallSource: Double] = [:]
        var categories: [Category: Double] = [:]
        for vote in votes.reversed() where vote.active(at: now) {
            let weight = pow(0.5, now.timeIntervalSince(vote.reviewed) / (30 * Self.day))
            let points: Double = vote.outcome == .accepted ? 9 : vote.outcome == .hidden ? -24 : -42
            numberScores[vote.number, default: 0] += points * weight
            // A frequent provider gets only one vote on broad preferences.
            guard recent[vote.number] == nil else { continue }
            recent[vote.number] = vote.outcome
            let preference = weight * (vote.outcome == .accepted ? 1 : vote.outcome == .hidden ? -1 : -2)
            for source in vote.sources {
                sources[source, default: 0] += preference / Double(vote.sources.count)
            }
            if let category = vote.category { categories[category, default: 0] += preference }
        }
        guard !recent.isEmpty else { return items }
        return items.map { item -> CallSuggestion in
            var result = item
            if let previous = recent[item.number], let score = numberScores[item.number] {
                result.score += Int(min(20, score).rounded())
                switch previous {
                case .accepted: result.reason += " · Approved before"
                case .hidden: result.reason += " · Recently hidden"
                case .corrected: result.reason += " · Previously corrected"
                }
            } else {
                let total = item.sources.reduce(0.0) { $0 + (sources[$1] ?? 0) }
                let average = total / Double(max(1, item.sources.count))
                let category = Category(rawValue: item.label).flatMap { categories[$0] } ?? 0
                let bias = max(-4, min(4, 2 * average)) + max(-6, min(6, 3 * category))
                result.score += Int(bias.rounded())
            }
            return result
        }.sorted { $0.score == $1.score ? $0.number < $1.number : $0.score > $1.score }
    }
}
