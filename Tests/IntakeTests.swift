import Foundation

@main
enum IntakeTests {
    static func main() throws {
        let a: Int64 = 16175550123, b: Int64 = 16175550124
        let signature = "For the estimate call (617) 555‑0123 today.\r\nMobile: +1 617.555.0124\nTel: 6175550123\nFax: 617-555-0125"
        precondition(Intake.scan(signature) == [a,b])
        precondition(Intake.scan("Call me at 617 555 0123 after lunch") == [a])
        precondition(Intake.scan("1(617)555-0123") == [a])
        precondition(Intake.scan("Desk: 6175550123") == [a])
        precondition(Intake.scan("+1\u{00a0}617\u{202f}555–0123") == [a])
        precondition(Intake.scan("David: 617-555-0123") == [a])
        for s in ["ID: 617-555-0123", "617-555-0123 ext. 2", "6175550123 x4", "Booking #6175550123", "+44 617 555 0123",
                  "Order 617-555-0123", "911-555-0123", "555-0123", "+1 617-911-0123", "0116175550123",
                  "Fax: 617-555-0123", "REF:6175550123", "abc6175550123", "6175550123\0",
                  String(repeating:"a",count:4100) + " Tel: 6175550123"] {
            precondition(Intake.scan(s).isEmpty, "false hit on \(s)")
        }
        precondition(Intake.strict(signature) == nil)
        precondition(Intake.formatted(a) == "+1 (617) 555-0123")
        precondition(Intake.title(" Café ") == "Café" && Intake.title("a\nb") == nil)
        precondition(Intake.title("  ") == nil && Intake.title(String(repeating: "a", count:49)) == nil)
        let one = Entry(number: a, label: "Café", until: 200)
        let two = Entry(number: b, label: "Estimate", until: 300)
        let revised = Entry(number: a, label: "Garage", until: 400)
        precondition(one.contains("cafe") && one.contains("555-01") && !one.contains("id 61"))
        let initial = try Edit.put(one,replacing:nil).applying(to:[two],at:100)
        let edited = try Edit.put(revised,replacing:one).applying(to:initial, at:101)
        precondition(edited.map(\.number) == [a,b] && edited.first?.label == "Garage")
        let tests: [Edit] = [.put(one,replacing:nil), .put(revised,replacing:one),
                              .remove(one), .put(two,replacing:revised)]
        for edit in tests {
            do { _ = try edit.applying(to:edited,at:110); fatalError("Stale or duplicate edit accepted") }
            catch is Edit.Problem {}
        }
        let retained = try Edit.refresh.applying(to:edited,at:300)
        let removed = try Edit.remove(two).applying(to:edited,at:101)
        let cleared = try Edit.clear.applying(to:edited,at:150)
        precondition(retained.map(\.number) == [a] && removed.map(\.number) == [a] && cleared.isEmpty)
        let decoded = try JSONDecoder().decode([Entry].self,from:Data(#"[{"number":16175550123,"label":"Old","until":500}]"#.utf8))
        precondition(decoded.first?.number == a)
        print("PASS paste and candidate selection, number formatting, matching, legacy data, expiry, stale edits and scoped deletion")
    }
}
