import Foundation

struct SuggestionReview: Sendable {
    let items: [CallSuggestion]
    let businesses: [String]

    static func make(_ contexts: [CallContext], inbox: SuggestionInbox, now: Date) -> Self {
        let raw = SuggestionEngine.rank(contexts, now: now, stored: inbox.imports)
        var names: [String] = []
        var seen = Set<String>()
        for item in nearby(contexts, now: now) {
            guard !Task.isCancelled, names.count < 3 else { break }
            guard SuggestionEngine.usefulForLookup(item),
                  Intake.scan(item.title + "\n" + item.details).isEmpty else { continue }
            let seed = item.hint?.business ?? BusinessQuery.seed(item.title)
            if !seed.isEmpty && seen.insert(seed.lowercased()).inserted { names.append(seed) }
        }
        return Self(items: inbox.learning?.adjust(raw, now: now) ?? raw, businesses: names)
    }

    private static func nearby(_ contexts: [CallContext], now: Date) -> [CallContext] {
        contexts.filter { ($0.end ?? $0.date ?? now) >= now - 3600 }
            .sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
    }

    static func enriched(_ contexts: [CallContext], now: Date) async -> [CallContext]? {
        var result = contexts
        let order = contexts.indices.sorted {
            abs((contexts[$0].date ?? .distantFuture).timeIntervalSince(now)) <
                abs((contexts[$1].date ?? .distantFuture).timeIntervalSince(now))
        }
        var budget = 5
        var changed = false
        for index in order {
            guard !Task.isCancelled else { return nil }
            if budget == 0 { break }
            let item = contexts[index]
            guard (item.end ?? item.date ?? now) >= now - 3600 else { continue }
            let numbers = Intake.scan(item.title + "\n" + item.details)
            guard numbers.count == 1 || (numbers.isEmpty && SuggestionEngine.usefulForLookup(item)) else { continue }
            guard InferenceRules(item) != nil else { continue }
            budget -= 1
            if let hint = await CallInference.shared.analyze(item) {
                result[index].hint = hint
                changed = true
            }
        }
        return changed && !Task.isCancelled ? result : nil
    }
}
