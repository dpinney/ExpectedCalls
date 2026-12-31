import Foundation

// This decision never uses a suggestion score, inferred identity, model
// prediction, business listing or the wording of a user-entered label.
struct AutomaticPlan: Sendable {
    let entries: [Entry]
    let nextCheck: Int64?
    static let off = AutomaticPlan(entries: [], nextCheck: nil)

    static func make(_ contexts: [CallContext], inbox: SuggestionInbox, now: Date) -> AutomaticPlan {
        guard inbox.autoEnabled == true, !inbox.enabled.isDisjoint(with: [.calendar, .reminder]) else { return .off }
        var anchors: [(CallEvidence, Date)] = []
        var support: [Int64: [CallEvidence]] = [:]
        for fact in inbox.imports where inbox.enabled.contains(fact.source) && fact.expiry > now &&
            fact.singleLineNumber == true && fact.modelDirection != .outgoing {
            support[fact.number, default: []].append(fact)
        }
        for context in contexts.prefix(512) where inbox.enabled.contains(context.source) &&
            (context.source == .reminder || context.source == .calendar) {
            if Task.isCancelled { return .off }
            guard context.hint?.direction != .outgoing, context.timed, let start = context.date,
                  start > now - 4 * 3600 else { continue }
            let facts = SuggestionEngine.evidence(context, now: now)
            guard facts.count == 1, let fact = facts.first, fact.singleLineNumber == true else { continue }
            support[fact.number, default: []].append(fact)
            guard fact.inbound, SuggestionEngine.explicitIncoming(context) else { continue }
            let end = max(context.end ?? start, start)
            anchors.append((fact, min(end + 7200, start + 14400)))
        }

        var next = now + 6 * 3600
        var active: [Int64: Entry] = [:]
        for (anchor, cutoff) in anchors {
            let number = anchor.number
            guard let start = anchor.date, cutoff > now,
                  (inbox.muted[number] ?? .distantPast) <= now,
                  inbox.learning?.discouraged(number, now: now) != true else { continue }
            let opens = start - 3600
            let corroboration = support[number]?.filter { item in
                guard item.source != anchor.source, item.expiry > opens, let when = item.date else { return false }
                switch item.source {
                case .mail, .shared: return when <= now + 300
                case .calendar, .reminder: return abs(when.timeIntervalSince(start)) <= 24 * 3600
                }
            }.map(\.expiry).max()
            let trusted = inbox.learning?.trusted(number, now: max(now, opens)) == true
            guard corroboration != nil || trusted else { continue }
            if opens > now { next = min(next, opens); continue }
            let end = trusted ? cutoff : min(cutoff, corroboration ?? now)
            let deadline = Int64(end.timeIntervalSince1970)
            guard deadline > Int64(now.timeIntervalSince1970) else { continue }
            next = min(next, end)
            let row = Entry(number: number, label: "Likely " + anchor.label.lowercased(),
                            until: deadline, automatic: true)
            if let old = active[number], old.until <= deadline { continue }
            active[number] = row
        }
        let ordered = active.values.sorted { $0.until == $1.until ? $0.number < $1.number : $0.until < $1.until }
        return AutomaticPlan(entries: Array(ordered.prefix(16)), nextCheck: Int64(next.timeIntervalSince1970))
    }
}
