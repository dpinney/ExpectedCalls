import Foundation

@main
enum BusinessTests {
    static func main() {
        for (title, business) in [
            ("Call Harbor Plumbing", "Harbor Plumbing"),
            ("  Garage appointment at Milton Auto  ", "Milton Auto"),
            ("Estimate from Pine & Oak Roofing", "Pine & Oak Roofing"),
            ("Blue Sky Heating · estimate #4219", "Blue Sky Heating"),
            ("Beacon Dental appointment", "Beacon Dental"),
            ("O’Connor Electric — follow up with Pat", "O’Connor Electric"),
            ("Pickup: Central Café", "Central Café"),
            ("Atlas Plumbing LLC", "Atlas Plumbing LLC")
        ] {
            precondition(BusinessQuery.seed(title) == business, title)
        }
        for title in ["", "Call Dad", "John Smith", "Delivery", "Appointment with Dr Green",
                      "Personal dental appointment", "Do not call Evergreen Auto",
                      "Invoice 102383 at Harbor Plumbing", "123 Elm Street", "person@example.com",
                      "Call 617-555-0123", "https://example.com", "Confidential\nHarbor Plumbing",
                      "Meet a friend for coffee", String(repeating: "x", count: 300)] {
            precondition(BusinessQuery.seed(title).isEmpty, title)
        }
        precondition(BusinessQuery.preview(name: " Café 7 ", area: "  Boston, MA ") == "Café 7, Boston, MA")
        precondition(BusinessQuery.preview(name: "Market", area: "02130") == "Market, 02130")
        precondition(BusinessQuery.preview(name: "Market", area: "  ") == nil)
        for value in ["", "---", "A\nB", "A\u{202e}B", String(repeating: "a", count: 81)] {
            precondition(BusinessQuery.preview(name: value, area: "Boston") == nil)
        }

        func item(_ phone: String?, _ country: String? = "US") -> BusinessListing? {
            BusinessListing(name: "Garage", address: "Elm St\nBoston", phone: phone, country: country)
        }
        let first = item("(617) 555-0123")!
        let other = item("\u{200E}+1\u{00A0}(617)\u{202F}555‑0124\u{200E}", nil)!
        let same = item("16175550123")!
        precondition(first.address == "Elm St, Boston")
        precondition(BusinessListing.unique([first, same, other]).map(\.number) == [16175550123, 16175550124])
        precondition(item("416.555.0123", "CA")?.number == 14165550123)
        precondition(item("6175550123", "GB") == nil && item("6175550123", nil) == nil)
        precondition(item(nil) == nil)
        for phone in ["+44 20 7946 0999", "6175550123 x4", "555-0123", "6175550123\n6175550124", "6179110123"] {
            precondition(item(phone) == nil)
        }
        print("PASS business name extraction, reviewed query, +1 listings and deduplication")
    }
}
