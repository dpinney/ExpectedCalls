import Foundation

@main
enum InboxTests {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_801_000_000)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = InboxFile(directory: root)
        defer { try? FileManager.default.removeItem(at: root) }
        var state = try file.read()
        precondition(state.enabled.isEmpty)
        func extract(_ subject: String, _ number: String) -> [CallEvidence] {
            let mail = CallContext(source: .mail, title: subject, details: "Confidential\nTel: " + number, date: now, end: nil)
            return SuggestionInbox.extract(mail, salt: state.salt, now: now)
        }
        let source = "Beacon Windows"
        let one = extract(source, "(617) 555-0123")
        let two = extract(source, "617-555-0124")
        precondition(one.count == 1 && two.count == 1)
        state.receive(one, from: .mail, now: now)
        precondition(state.imports.isEmpty && state.lastMail == nil)
        state.set(.mail, enabled: true)
        state.set(.calendar, enabled: true)
        for _ in 0..<3 { state.receive(one, from: .mail, now: now) }
        precondition(state.imports.count == 1 && state.lastMail == now)
        var repeated = state
        repeated.clearImports()
        for (index, text) in ["Technician will call from 617-555-0123", "Office: 617-555-0123"].enumerated() {
            let time = now + Double(index) * 30
            let note = CallContext(source: .mail, title: "", details: text, date: time, end: nil)
            let facts = SuggestionInbox.extract(note, salt: repeated.salt, now: time)
            repeated.receive(facts, from: .mail, now: time)
        }
        let combined = SuggestionEngine.rank([], now: now + 30, stored: repeated.imports)
        precondition(combined.count == 1 && combined[0].expiry == now + 72 * 3600)
        precondition(SuggestionEngine.rank([], now: now + 72 * 3600, stored: repeated.imports).isEmpty)
        let json = String(decoding: try JSONEncoder().encode(state), as: UTF8.self)
        precondition(!json.contains("Beacon") && !json.contains("Windows") && !json.contains("Confidential"))
        try file.write(state)
        let restored = try file.read()
        precondition(restored == state)
        func rank(_ title: String, _ notes: String = "") -> [CallSuggestion] {
            let event = CallContext(source: .calendar, title: title, details: notes, date: now + 3600, end: now + 5400)
            return SuggestionEngine.rank([event], now: now, stored: state.imports)
        }
        let title = "BEACON Windows estimate"
        precondition(rank("Beacon Windows").first?.reason.contains("by name") == true)
        let linked = rank(title)
        precondition(linked.count == 1 && linked[0].sources == [.calendar, .mail])
        precondition(linked[0].number == 16175550123 && linked[0].reason.contains("by name"))
        precondition(linked[0].expiry == now + 5400 + 4 * 3600 && linked[0].date == now + 3600)
        precondition(rank("Beacon service").isEmpty && rank("Other Windows estimate").isEmpty)
        precondition(rank(title, "Cancelled").isEmpty)
        precondition(rank(title, "Phone: 617-555-0198").map(\.number) == [16175550198])
        let entry = Entry(number: linked[0].number, label: "Already saved", until: Int64(now.timeIntervalSince1970) + 500)
        precondition(state.visible(linked, saved: [entry], now: now).isEmpty)
        state.hide(entry.number, until: now + 300)
        precondition(state.visible(linked, saved: [], now: now).isEmpty)
        precondition(state.visible(linked, saved: [], now: now + 301).count == 1)
        state.unhide()
        precondition(state.visible(linked, saved: [], now: now).count == 1)
        state.receive(two, from: .mail, now: now)
        precondition(rank(title).isEmpty)
        precondition(ContextTopics.make("Appointment confirmation", salt: state.salt).pairs.isEmpty)
        state.prune(now: now + 72 * 3600)
        precondition(state.imports.isEmpty)
        state.receive(one, from: .mail, now: now)
        state.set(.mail, enabled: false)
        precondition(state.lastMail == nil && state.imports.isEmpty && state.enabled == [.calendar])
        precondition(state.salt != restored.salt)
        try file.write(state)
        let disabled = try file.read()
        precondition(state == disabled)
        // Only the clean, disposable simulator uses this fictional example.
        if let output = ProcessInfo.processInfo.environment["EXPECTED_SIMULATOR_FIXTURE"] {
            var preview = SuggestionInbox()
            preview.set(.mail, enabled: true)
            preview.set(.shared, enabled: true)
            let clock = Date()
            let examples = [
                CallContext(source: .mail, title: "Your estimate", details: "Technician will call from 617-555-0123",
                            date: clock, end: nil),
                CallContext(source: .shared, title: "", details: "Delivery driver: 617-555-0124", date: clock, end: nil)
            ]
            for example in examples {
                let facts = SuggestionInbox.extract(example, salt: preview.salt, now: clock)
                preview.receive(facts, from: example.source, now: clock)
            }
            let suggestions = SuggestionEngine.rank([], now: clock, stored: preview.imports)
            precondition(suggestions.map(\.label) == ["Estimate", "Delivery"])
            try JSONEncoder().encode(preview).write(to: URL(fileURLWithPath: output))
        }
        print("PASS consent, local round trip, redaction, inferred matches, conflicting lines, hiding, expiry and opt-out")
    }
}
