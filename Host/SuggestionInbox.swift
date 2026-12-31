import Foundation

// Host-only state. Never put suggestions, muted numbers or permissions in the
// App Group that the Call Directory extension reads.
struct SuggestionInbox: Codable, Equatable, Sendable {
    private(set) var enabled: Set<CallSource> = []
    private(set) var imports: [CallEvidence] = []
    private(set) var muted: [Int64: Date] = [:]
    private(set) var lastMail: Date?
    private(set) var salt = UUID()

    // Missing fields decode to off when upgrading an earlier inbox.
    var aiEnabled: Bool?
    var autoEnabled: Bool?
    var learning: CallLearning?

    mutating func setAI(_ on: Bool) {
        aiEnabled = on
        if !on {
            for index in imports.indices {
                imports[index].modelDirection = nil
                imports[index].modelLabel = nil
            }
        }
    }

    mutating func set(_ source: CallSource, enabled on: Bool) {
        if on { enabled.insert(source); return }
        enabled.remove(source)
        learning?.forget(source)
        imports.removeAll { $0.source == source }
        if source == .mail { lastMail = nil; salt = UUID() }
        if enabled.isEmpty { muted.removeAll(); learning = learning.map { _ in CallLearning() } }
    }

    mutating func prune(now: Date) {
        imports.removeAll { !enabled.contains($0.source) || $0.expiry <= now }
        learning?.prune(now: now)
        muted = muted.filter { $0.value > now }
        if let date = lastMail, now.timeIntervalSince(date) >= 72 * 3600 { lastMail = nil }
    }

    mutating func hide(_ number: Int64, until: Date) {
        muted[number] = until
        if muted.count > 256, let first = muted.min(by: { $0.value < $1.value }) {
            muted.removeValue(forKey: first.key)
        }
    }

    mutating func unhide() { muted.removeAll(); learning?.unhide() }

    mutating func clearImports() {
        imports.removeAll()
        learning?.forget(.mail)
        learning?.forget(.shared)
        lastMail = nil
        salt = UUID()
    }

    static func extract(_ context: CallContext, salt: UUID, now: Date) -> [CallEvidence] {
        guard context.source == .mail || context.source == .shared else { return [] }
        var items = SuggestionEngine.evidence(context, now: now)
        if context.source == .mail, items.count == 1 {
            items[0].topics = ContextTopics.make(context.title, salt: salt)
        }
        return Array(items.prefix(6))
    }

    mutating func receive(_ items: [CallEvidence], from source: CallSource, now: Date) {
        guard enabled.contains(source), source == .mail || source == .shared else { return }
        if source == .mail { lastMail = now }
        prune(now: now)
        for item in items where item.source == source && item.expiry > now {
            if imports.contains(where: { $0.repeats(item) && ($0.date ?? .distantPast) > (item.date ?? .distantPast) }) {
                continue
            }
            imports.removeAll { $0.repeats(item) }
            var value = item
            if aiEnabled != true {
                value.modelDirection = nil
                value.modelLabel = nil
            }
            imports.append(value)
        }
        imports = Array(imports.suffix(128))
    }

    func visible(_ items: [CallSuggestion], saved: [Entry], now: Date) -> [CallSuggestion] {
        let existing = Set(saved.filter { $0.expiry > now }.map(\.number))
        return items.filter { $0.expiry > now && !existing.contains($0.number) && (muted[$0.number] ?? .distantPast) <= now }
    }
}

struct InboxFile {
    let directory: URL

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "Suggestions", directoryHint: .isDirectory)) {
        self.directory = directory
    }
    private var file: URL { directory.appending(path: "inbox-v1.json") }

    func read() throws -> SuggestionInbox {
        do { return try JSONDecoder().decode(SuggestionInbox.self, from: Data(contentsOf: file)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return SuggestionInbox() }
    }

    func write(_ value: SuggestionInbox) throws {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try JSONEncoder().encode(value).write(to: file, options: options)
    }
}
