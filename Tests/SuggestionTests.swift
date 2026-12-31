import Foundation

@main
enum SuggestionTests {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let a: Int64 = 16175550123, b: Int64 = 16175550124
        let number = "617-555-0123"
        func event(_ title: String, _ details: String = "617-555-0123", hours: Double = 2) -> CallContext {
            let start = now.addingTimeInterval(hours * 3600)
            return CallContext(source: .calendar, title: title, details: details, date: start, end: start + 3600)
        }
        func reminder(_ title: String, hours: Double? = 1) -> CallContext {
            CallContext(source: .reminder, title: title, details: "Phone: +1 (617) 555-0123",
                        date: hours.map { now.addingTimeInterval($0 * 3600) }, end: nil)
        }
        func mail(_ details: String, hours: Double = 0) -> CallContext {
            CallContext(source: .mail, title: "Beacon Plumbing", details: details,
                        date: now.addingTimeInterval(hours * 3600), end: nil)
        }
        func rank(_ contexts: [CallContext], _ imports: [CallEvidence] = []) -> [CallSuggestion] {
            SuggestionEngine.rank(contexts, now: now, stored: imports)
        }

        let appointment = event("Appointment")
        let soon = rank([appointment])
        precondition(soon.count == 1 && soon[0].number == a && soon[0].label == "Appointment")
        precondition(soon[0].date == appointment.date && soon[0].expiry == now + 7 * 3600)
        let callback = mail("PrivateText will call from +1 617.555.0123\nOffice: 617-555-0124")
        let items = SuggestionEngine.evidence(callback, now: now)
        precondition(items.count == 1 && items[0].number == a && items[0].expiry == now + 72 * 3600)
        let payload = try JSONEncoder().encode(items)
        let json = String(decoding: payload, as: UTF8.self)
        precondition(!json.contains("PrivateText") && !json.contains("Beacon Plumbing"))
        let restored = try JSONDecoder().decode([CallEvidence].self, from: payload)
        precondition(restored == items && rank([], restored).first?.label == "Callback")
        precondition(SuggestionEngine.rank([], now: now + 72 * 3600, stored: items).isEmpty)

        let exact = rank([appointment, reminder("Expect a call from the office")], restored)
        precondition(exact.count == 1 && exact[0].sources == [.calendar, .reminder, .mail])
        precondition(exact[0].score > soon[0].score && exact[0].date == now + 3600)
        precondition(rank([appointment], restored).first?.date == appointment.date)
        precondition(rank([appointment, appointment]).first?.score == soon[0].score)
        let signature = mail("Office: (617) 555-0123")
        precondition(rank([signature, signature]).isEmpty)
        precondition((rank([signature, appointment]).first?.score ?? 0) > soon[0].score)
        let second = event("Interview", "617-555-0124", hours: 72)
        precondition(rank([second, appointment]).map(\.id) == [a, b])
        precondition(rank([second, callback]).map(\.id) == [a, b])
        let shared = CallContext(source: .shared, title: "", details: "Delivery driver (617) 555‑0123", date: now, end: nil)
        precondition(rank([shared]).first?.label == "Delivery")
        precondition(rank([reminder("Wait for a call", hours: nil)]).first?.number == a)
        precondition(rank([reminder("Repair estimate", hours: -12)]).first?.expiry == now + 12 * 3600)
        precondition(rank([event("Repair", "Tel: " + number, hours: 165)]).first?.label == "Service visit")

        for unwanted in [
            event("Appointment cancelled"), event("No calls"), event("Zoom meeting", "Dial-in: " + number),
            event("Phone interview", "Join by phone\n" + number), event("Interview", "Meeting ID: " + number),
            event("Reservation", "Booking #" + number), event("Delivery", "Order: " + number),
            event("Appointment", "Fax: " + number), event("Estimate", number + " ext. 12"),
            event("Estimate", "+44 617-555-0123"), event("Appointment", hours: 169),
            event("Appointment", hours: -5), reminder("Callback", hours: -25),
            reminder("Call the plumber"), reminder("Do not call the clinic"), reminder("I'll call the clinic"),
            reminder("Not expecting a call"), event("Appointment cancellation"), event("Appointment", number + " (Fax)"),
            mail("Call us to book an appointment at " + number), mail("Your driver will call you at " + number),
            mail("Your driver will call you at 617-555-0123\nPlease call customer support at 617-555-0124"),
            mail("Expect a callback today.\nPlease call us at 617-555-0123"),
            mail("Delivery\nUnsubscribe\nTel: " + number), mail("Promo code: SALE\nDelivery " + number),
            mail("Shipment\nOn Tuesday Pat wrote:\nDriver will call from " + number),
            mail("Verification code\nExpect a call from " + number),
            mail("Driver will call from " + number, hours: -72), mail("Delivery " + number, hours: 24)
        ] {
            precondition(rank([unwanted]).isEmpty, "Unexpected suggestion for \(unwanted.title) \(unwanted.details)")
        }
        let outbound = SuggestionEngine.evidence(mail("Please call us at " + number), now: now)
        precondition(outbound.isEmpty)
        print("PASS contextual ranking, expiry, cross-source corroboration, import privacy and noise suppression")
    }
}
