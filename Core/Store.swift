import Foundation

struct Entry: Codable, Identifiable {
    let number: Int64
    let label: String
    let until: Int64
    var id: Int64 { number }
}

enum Store {
    enum Problem: Error { case unavailableGroup, invalidDirectory }
    static var now: Int64 { Int64(Date().timeIntervalSince1970) }
    static func location() throws -> URL {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "ExpectedGroup") as? String,
              let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { throw Problem.unavailableGroup }
        return dir.appendingPathComponent("expected-v1.json")
    }
    static func active(_ entries: [Entry]) throws -> [Entry] {
        var rows = entries.enumerated().map {
            ECRow(number: $0.element.number, until: $0.element.until, source: $0.offset)
        }
        let count = rows.withUnsafeMutableBufferPointer {
            ec_snapshot($0.baseAddress, $0.count, now)
        }
        guard count >= 0, entries.allSatisfy({ !$0.label.isEmpty && $0.label.count <= 48 })
        else { throw Problem.invalidDirectory }
        return rows.prefix(Int(count)).map { entries[$0.source] }
    }
    static func read() throws -> [Entry] {
        let url = try location()
        do {
            let data = try Data(contentsOf: url)
            return try active(JSONDecoder().decode([Entry].self, from: data))
        } catch let e as CocoaError where e.code == .fileReadNoSuchFile {
            return []
        }
    }
    // The host is the only writer. A failed read must not erase the last good file.
    static func write(_ entries: [Entry]) throws {
        try JSONEncoder().encode(active(entries)).write(to: location(),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
