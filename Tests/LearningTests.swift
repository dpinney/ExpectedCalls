import Foundation

@main
enum LearningTests {
    static func main() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func day(_ offset: Int) -> Date { start.addingTimeInterval(Double(offset) * 86400) }
        let a: Int64 = 16175550123, b: Int64 = 16175550124
        func item(_ number: Int64, on offset: Int? = 0, source: CallSource = .mail,
                  label: String = "Delivery", score: Int = 80) -> CallSuggestion {
            let scheduled = offset.map { day($0) }
            return CallSuggestion(number: number, label: label, title: "Private event", sources: [source],
                                  reason: "Private text", date: scheduled, expiry: (scheduled ?? start) + 259200,
                                  score: score)
        }

        var model = CallLearning()
        let first = item(a)
        model.record(item(a, on: -10), outcome: .accepted, now: start)
        model.record(item(123), outcome: .accepted, now: start)
        precondition(model.count == 0)
        let other = item(b, source: .calendar, label: "Appointment", score: 85)
        precondition(model.adjust([other, first], now: start).first?.number == b)
        model.record(first, outcome: .accepted, now: start)
        for _ in 0..<50 { model.record(first, outcome: .accepted, now: start) }
        model.record(item(a, on: 1), outcome: .accepted, now: start + 300)
        model.record(first, outcome: .accepted, now: day(1))
        precondition(model.count == 1 && !model.trusted(a, now: day(1)))
        let ranked = model.adjust([other, first], now: day(1))
        precondition(ranked.map(\.number) == [a, b] && ranked[0].label == first.label)
        let half = model.adjust([item(a, on: 30)], now: day(30))[0].score
        precondition(half > first.score && half < ranked[0].score)
        precondition(model.adjust([item(a, on: 90)], now: day(90))[0].score == first.score)
        let byCategory = item(b, source: .calendar)
        let bySource = item(b, label: "Pickup")
        for neighbor in [byCategory, bySource] {
            precondition(model.adjust([neighbor], now: day(1))[0].score > neighbor.score)
        }
        model.record(item(a, on: 1), outcome: .accepted, now: day(1))
        precondition(model.trusted(a, now: day(1)) && !model.trusted(b, now: day(1)))
        precondition(!model.trusted(a, now: day(30)) && !model.trusted(a, now: start))
        var forgotten = model
        forgotten.forget(.mail)
        precondition(forgotten.count == 0 && !forgotten.trusted(a, now: day(1)))

        var wrong = model
        wrong.record(item(a, on: 2), outcome: .corrected, now: day(2))
        precondition(!wrong.trusted(a, now: day(2)) && wrong.discouraged(a, now: day(2)))
        precondition(wrong.adjust([first, byCategory], now: day(2)).first?.number == b)
        precondition(wrong.adjust([byCategory], now: day(2))[0].score < byCategory.score)
        wrong.record(item(a, on: 3), outcome: .accepted, now: day(3))
        wrong.unhide()
        precondition(wrong.discouraged(a, now: day(31)) && !wrong.discouraged(a, now: day(32)))
        wrong.prune(now: day(32))
        precondition(wrong.count == 0)

        var dismissed = model
        dismissed.record(first, outcome: .hidden, now: day(2))
        precondition(dismissed.discouraged(a, now: day(2)) && !dismissed.trusted(a, now: day(2)))
        precondition(!dismissed.discouraged(a, now: day(9)) && !dismissed.trusted(a, now: day(9)))
        dismissed.unhide()
        precondition(!dismissed.discouraged(a, now: day(2)))
        model.recordCorrection(a, now: day(2))
        precondition(model.discouraged(a, now: day(2)) && !model.trusted(a, now: day(2)))
        precondition(model.adjust([byCategory], now: day(2))[0].score == byCategory.score)

        var privateModel = CallLearning()
        let undated = item(a, on: nil, source: .reminder, label: "Private label")
        for d in 0..<3 { privateModel.record(undated, outcome: .accepted, now: day(d)) }
        precondition(!privateModel.trusted(a, now: day(2)))
        let data = try JSONEncoder().encode(privateModel)
        precondition(!String(decoding: data, as: UTF8.self).contains("Private"))
        let restored = try JSONDecoder().decode(CallLearning.self, from: data)
        precondition(restored == privateModel && restored.count == 1)

        var bounded = CallLearning()
        let ranges: [Int64] = [16175550100, 18575550100, 15085550100]
        for base in ranges {
            for i in 0..<100 { bounded.record(item(base + Int64(i)), outcome: .accepted, now: start) }
        }
        precondition(bounded.count == 256)
        bounded.prune(now: day(90))
        precondition(bounded.count == 0)
        print("PASS feedback isolation, recurrence, duplicate control, correction, decay, reset and capacity")
    }
}
