import CryptoKit
import Foundation

// A topic match is a lead for review, never an identity. Keep only salted
// fingerprints of adjacent names from an explicitly supplied subject or heading.
struct ContextTopics: Codable, Equatable, Sendable {
    let salt: UUID
    let pairs: Set<Data>
    static let empty = ContextTopics(salt: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!, pairs: [])

    private static let noise = Set("""
        about after afternoon again appointment arrival arrived available back before booking booked
        business call callback calling calls cancelled canceled case check code company confirm confirmed
        confirmation contact customer date delivery details doctor download email estimate expected follow
        forward from have hello important information invoice later meeting message morning next notification
        number office order payment pending phone please quote received reminder reply request requested
        reservation return schedule scheduled service shipment shipping status support team text thanks
        that then this time today tomorrow tracking update visit voicemail waiting week will with your
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    static func make(_ heading: String, salt: UUID) -> ContextTopics {
        let words = String(heading.prefix(256)).lowercased()
            .split(whereSeparator: { !$0.isLetter }).prefix(24).map(String.init)
        var pairs = Set<Data>()
        for (first, second) in zip(words, words.dropFirst()) {
            guard first.count >= 3, second.count >= 3, first.count + second.count >= 9,
                  first != second, !noise.contains(first), !noise.contains(second) else { continue }
            let input = Data((salt.uuidString + "|" + first + " " + second).utf8)
            pairs.insert(Data(SHA256.hash(data: input).prefix(16)))
        }
        return ContextTopics(salt: salt, pairs: pairs)
    }

    static func correlate(stored: [CallEvidence], contexts: [CallContext], now: Date)
        -> [(item: CallEvidence, title: String)] {
        let mail = stored.filter {
            $0.source == .mail && $0.expiry > now && !$0.topics.pairs.isEmpty
        }
        guard let salt = mail.first?.topics.salt else { return [] }
        var numbers: [Data: Set<Int64>] = [:]
        for item in mail where item.topics.salt == salt {
            for pair in item.topics.pairs { numbers[pair, default: []].insert(item.number) }
        }
        var links: [(item: CallEvidence, title: String)] = []
        for context in contexts where context.source == .calendar || context.source == .reminder {
            let keys = make(context.title, salt: salt).pairs
            let matches = keys.reduce(into: Set<Int64>()) { $0.formUnion(numbers[$1] ?? []) }
            // Never invent a connection when two lines compete or a source
            // already has a possible number, including a rejected dial-in.
            guard matches.count == 1, let number = matches.first,
                  (context.title + context.details).filter(\.isNumber).count < 7 else { continue }
            let linked = CallContext(source: context.source, title: context.title,
                                     details: context.details + "\nPhone: " + Intake.formatted(number),
                                     date: context.date, end: context.end)
            if let item = SuggestionEngine.evidence(linked, now: now).first(where: { $0.number == number }) {
                links.append((item, context.title))
            }
        }
        return links
    }
}
