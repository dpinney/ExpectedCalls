import AppIntents
import Combine
import EventKit
import Foundation

extension CallSource {
    var name: String {
        switch self {
        case .calendar: "Calendar"
        case .reminder: "Reminders"
        case .mail: "Mail"
        case .shared: "Messages & text"
        }
    }
    var icon: String {
        switch self {
        case .calendar: "calendar"
        case .reminder: "checklist"
        case .mail: "envelope"
        case .shared: "message"
        }
    }
    var needsPermission: Bool { self == .calendar || self == .reminder }
}

// App Intents and views share this host process. Serialize file changes on
// one actor. A superseded scan must never republish a disconnected source.
@MainActor
final class SuggestionCenter: ObservableObject {
    static let shared = SuggestionCenter()
    @Published private(set) var inbox = SuggestionInbox()
    @Published private(set) var ranked: [CallSuggestion] = []
    @Published private(set) var failed: Set<CallSource> = []
    @Published private(set) var asking: CallSource?
    @Published private(set) var busy = false
    @Published private(set) var problem: String?
    private let file = InboxFile()
    private let reader = ActivityReader()
    private var revision = 0
    private var scan: Task<Void, Never>?
    private var active = false
    private var ready = false

    private init() { load() }

    private func load() {
        do {
            inbox = try file.read()
            ready = true
            problem = nil
        } catch {
            ready = false
            ranked = []
            problem = "Suggestions couldn’t be read. Unlock and retry, or reset suggestions. Saved labels are separate."
        }
    }

    @discardableResult
    private func change(_ update: (inout SuggestionInbox) -> Void) -> Bool {
        guard ready else { return false }
        var next = inbox
        update(&next)
        guard next != inbox else { return true }
        do {
            try file.write(next)
            inbox = next
            problem = nil
            return true
        } catch {
            problem = "Couldn’t save changes to suggestions. Unlock and retry."
            return false
        }
    }

    func reset() {
        do {
            try file.write(SuggestionInbox())
            load()
            failed = []
            refresh(clear: true)
        } catch { problem = "Couldn’t reset suggestions. Unlock and retry." }
    }

    func foreground(_ on: Bool) {
        active = on
        if on { load() }
        refresh(clear: true)
    }

    func set(_ source: CallSource, on: Bool) async {
        guard ready, asking == nil else { return }
        if on && source.needsPermission {
            asking = source
            defer { asking = nil }
            do {
                guard try await reader.request(source) else { failed.insert(source); return }
            } catch { failed.insert(source); return }
        }
        guard change({ $0.set(source, enabled: on) }) else { return }
        failed.remove(source)
        refresh(clear: true)
    }

    func hide(_ item: CallSuggestion) {
        _ = change { $0.hide(item.number, until: Date().addingTimeInterval(7 * 86400)) }
    }

    func restoreHidden() { _ = change { $0.unhide() } }

    func clearImports() {
        if change({ $0.clearImports() }) { refresh(clear: true) }
    }

    func refresh(clear: Bool = false, debounce: Bool = false) {
        scan?.cancel()
        revision += 1
        let ticket = revision
        if clear { ranked = [] }
        guard ready, active else { busy = false; return }
        if !change({ $0.prune(now: Date()) }) { busy = false; return }
        let sources = inbox.enabled
        let saved = inbox.imports
        let calendar = sources.contains(.calendar)
        let reminders = sources.contains(.reminder)
        busy = !sources.isEmpty
        scan = Task {
            defer { if revision == ticket { busy = false } }
            if debounce {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            let now = Date()
            let result = await reader.read(calendar: calendar, reminders: reminders, now: now)
            guard revision == ticket, !Task.isCancelled else { return }
            failed = failed.subtracting(sources).union(result.failed)
            let task = Task.detached(priority: .userInitiated) {
                SuggestionEngine.rank(result.contexts, now: now, stored: saved)
            }
            let items = await withTaskCancellationHandler(operation: { await task.value },
                                                          onCancel: { task.cancel() })
            guard revision == ticket, !Task.isCancelled else { return }
            for source in sources where source.needsPermission && reader.status(source) != .fullAccess {
                failed.insert(source)
            }
            ranked = items.filter { failed.isDisjoint(with: $0.sources) }
        }
    }

    // No EventKit query, directory mutation or caller data in the return
    // value of a background automation. Consent also gates locked execution.
    func receive(_ source: CallSource, title: String, text: String) async -> String {
        if !ready { load() }
        guard ready else { return "Unlock and open Expected Calls to check suggestions." }
        guard inbox.enabled.contains(source) else { return "Enable \(source.name) in Expected Calls → Sources first." }
        let salt = inbox.salt
        let now = Date()
        let context = CallContext(source: source, title: title, details: text, date: now, end: nil)
        let items = await Task.detached(priority: .utility) {
            SuggestionInbox.extract(context, salt: salt, now: now)
        }.value
        guard !Task.isCancelled, inbox.enabled.contains(source), inbox.salt == salt,
              change({ $0.receive(items, from: source, now: now) }) else {
            return "Nothing imported. Check Sources in Expected Calls."
        }
        if active { refresh(debounce: true) }
        return items.isEmpty ? "No callback number found." : "Checked for possible calls. Review suggestions in Expected Calls."
    }
}

struct SuggestCallsFromMail: AppIntent {
    static var title: LocalizedStringResource { "Suggest Calls from Mail" }
    static var description: IntentDescription { "Check the content and optional subject of an email for possible callbacks. Requires Mail in Sources. Never changes caller ID." }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    @Parameter(title: "Email content") var content: String
    @Parameter(title: "Subject") var subject: String?
    static var parameterSummary: some ParameterSummary {
        Summary("Suggest calls from \(\.$content)") { \.$subject }
    }
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let status = await SuggestionCenter.shared.receive(.mail, title: subject ?? "", text: content)
        return .result(value: status)
    }
}

struct SuggestCallsFromText: AppIntent {
    static var title: LocalizedStringResource { "Suggest Calls from Text" }
    static var description: IntentDescription { "Check a message or selected text for possible callbacks. Requires Messages & text in Sources. Never changes caller ID." }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    @Parameter(title: "Text") var text: String
    static var parameterSummary: some ParameterSummary {
        Summary("Suggest calls from \(\.$text)")
    }
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let status = await SuggestionCenter.shared.receive(.shared, title: "", text: text)
        return .result(value: status)
    }
}
