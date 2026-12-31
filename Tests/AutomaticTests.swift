import Foundation

@main
enum AutomaticTests {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let start = Int64(now.timeIntervalSince1970)
        let a: Int64 = 16175550123, b: Int64 = 16175550124
        func calendar(_ details: String = "Technician will call from (617) 555-0123",
                      duration: TimeInterval = 3600) -> CallContext {
            CallContext(source: .calendar, title: "Beacon Plumbing callback", details: details,
                        date: now, end: now + duration)
        }
        func inbox(withMail: Bool, age: TimeInterval = 7200) -> SuggestionInbox {
            var state = SuggestionInbox()
            for source in [CallSource.calendar, .reminder, .mail] { state.set(source, enabled: true) }
            if withMail {
                let received = now - age
                let message = CallContext(source: .mail, title: "Beacon Plumbing",
                                          details: "We will call from +1 617.555.0123", date: received, end: nil)
                let facts = SuggestionInbox.extract(message, salt: state.salt, now: received)
                precondition(facts.count == 1 && facts[0].number == a)
                state.receive(facts, from: .mail, now: received)
            }
            state.autoEnabled = true
            return state
        }
        func plan(_ contexts: [CallContext], _ state: SuggestionInbox, offset: TimeInterval = 0) -> AutomaticPlan {
            AutomaticPlan.make(contexts, inbox: state, now: now + offset)
        }

        let event = calendar()
        let confirmed = inbox(withMail: true)
        let alone = inbox(withMail: false)
        var off = confirmed
        off.autoEnabled = false
        precondition(plan([event], off).entries.isEmpty)
        var disconnected = confirmed
        disconnected.set(.calendar, enabled: false)
        precondition(plan([event], disconnected).entries.isEmpty)
        precondition(plan([], confirmed).entries.isEmpty)
        precondition(plan([event], alone).entries.isEmpty && plan([event, event], alone).entries.isEmpty)
        precondition(plan([event], inbox(withMail: true, age: 80 * 3600)).entries.isEmpty)
        let early = plan([event], confirmed, offset: -3601)
        precondition(early.entries.isEmpty && early.nextCheck == start - 3600)
        let active = plan([event], confirmed, offset: -3600)
        precondition(active.entries.count == 1)
        let automatic = active.entries[0]
        precondition(automatic.number == a && automatic.automatic == true && automatic.until == start + 10800)
        precondition(automatic.label.hasPrefix("Likely ") && !automatic.label.contains("Beacon"))
        let expiring = inbox(withMail: true, age: 71 * 3600)
        precondition(plan([event], expiring).entries.first?.until == start + 3600)
        precondition(plan([event], confirmed, offset: 10800).entries.isEmpty)
        precondition(plan([calendar(duration: 28800)], confirmed).entries.first?.until == start + 14400)
        let reminder = CallContext(source: .reminder, title: "Expect a call", details: "Phone: 617-555-0123",
                                   date: now, end: nil)
        precondition(plan([reminder], confirmed).entries.first?.until == start + 7200)
        precondition(plan([event, reminder], alone).entries.map(\.number) == [a])

        var allDay = event
        allDay.timed = false
        let noDate = CallContext(source: .reminder, title: reminder.title, details: reminder.details,
                                 date: nil, end: nil, timed: false)
        var inferred = CallContext(source: .calendar, title: "Beacon Plumbing estimate",
                                   details: "Phone: 617-555-0123", date: now, end: now + 3600)
        inferred.hint = InferenceHint(direction: .incoming, business: "Beacon Plumbing", label: "Callback", timing: nil)
        var ai = confirmed
        ai.aiEnabled = true
        precondition(plan([inferred], ai).entries.isEmpty)
        var conflict = event
        conflict.hint = InferenceHint(direction: .outgoing, business: nil, label: nil, timing: nil)
        precondition(plan([conflict], ai).entries.isEmpty)
        let byName = calendar("")
        let suggested = SuggestionEngine.rank([byName], now: now, stored: confirmed.imports)
        precondition(suggested.first?.reason.contains("by name") == true)
        let ambiguous = calendar(event.details + "\nOffice: 617-555-0124")
        let tentative = calendar("Technician may call from (617) 555-0123")
        for candidate in [byName, allDay, noDate, ambiguous, tentative, calendar("We will call from 617-555-0124")] {
            precondition(plan([candidate], confirmed).entries.isEmpty, "Unsafe automatic match: \(candidate.details)")
        }
        var hidden = confirmed
        hidden.hide(a, until: now + 60)
        precondition(plan([event], hidden).entries.isEmpty)
        var reviewed = alone
        var history = CallLearning()
        for when in [now - 172800, now - 86400] {
            let old = CallSuggestion(number: a, label: "Callback", title: "", sources: [.calendar],
                                     reason: "", date: when, expiry: when + 3600, score: 90)
            history.record(old, outcome: .accepted, now: when)
        }
        reviewed.learning = history
        precondition(plan([event], reviewed).entries.map(\.number) == [a])
        precondition(plan([allDay], reviewed).entries.isEmpty)
        var blocked = confirmed
        history.recordCorrection(a, now: now - 60)
        blocked.learning = history
        precondition(plan([event], blocked).entries.isEmpty)

        // A pre-upgrade record has no automatic flag and must survive reconciliation.
        let currentData = try JSONEncoder().encode(confirmed)
        guard var oldInbox = try JSONSerialization.jsonObject(with: currentData) as? [String: Any] else {
            fatalError("Missing inbox fields")
        }
        for key in ["autoEnabled", "aiEnabled", "learning"] { oldInbox.removeValue(forKey: key) }
        if var facts = oldInbox["imports"] as? [[String: Any]], facts.count == 1 {
            facts[0].removeValue(forKey: "singleLineNumber")
            oldInbox["imports"] = facts
        }
        let oldData = try JSONSerialization.data(withJSONObject: oldInbox)
        var migrated = try JSONDecoder().decode(SuggestionInbox.self, from: oldData)
        precondition(migrated.autoEnabled == nil && migrated.aiEnabled == nil && migrated.learning == nil)
        precondition(plan([event], migrated).entries.isEmpty)
        migrated.autoEnabled = true
        precondition(plan([event], migrated).entries.isEmpty)
        let legacy = Data(#"{"number":16175550123,"label":"Manual","until":1800003600}"#.utf8)
        let manual = try JSONDecoder().decode(Entry.self, from: legacy)
        precondition(manual.automatic == nil)
        let stale = Entry(number: b, label: "Likely call", until: start + 900, automatic: true)
        let preserved = try Edit.automatic([automatic]).applying(to: [manual, stale], at: start)
        precondition(preserved == [manual])
        let refreshed = try Edit.automatic([automatic, automatic]).applying(to: [stale], at: start)
        precondition(refreshed == [automatic])
        let cleared = try Edit.automatic([]).applying(to: [manual, stale], at: start)
        precondition(cleared == [manual])
        let promoted = try Edit.put(manual, replacing: automatic).applying(to: [automatic], at: start)
        precondition(promoted == [manual])
        for edit in [Edit.automatic([manual]), .put(automatic, replacing: nil)] {
            do {
                _ = try edit.applying(to: [], at: start)
                preconditionFailure("Manual and automatic write paths must remain distinct")
            } catch Edit.Problem.invalid {}
        }
        print("PASS automatic time windows, exact corroboration, source ambiguity, feedback and manual priority")
    }
}
