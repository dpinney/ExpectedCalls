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
    @Published private(set) var businesses: [String] = []
    private var importRevision = 0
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
            businesses = []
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

    private func invalidateInference() {
        importRevision += 1
        Task { await CallInference.shared.clear() }
    }

    // Enqueue cleanup even if the app leaves the foreground while reading
    // EventKit. A later scan may restore entries that still qualify.
    private func withdraw() {
        Task { await AutomaticRefresh.sync(.off, valid: { true }) }
    }

    func reset() {
        do {
            try file.write(SuggestionInbox())
            load()
            invalidateInference()
            withdraw()
            failed = []
            refresh(clear: true)
        } catch { problem = "Couldn’t reset suggestions. Unlock and retry." }
    }

    func foreground(_ on: Bool) {
        active = on
        if on { load() }
        else { Task { await CallInference.shared.clear() } }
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
        if !on {
            invalidateInference()
            if inbox.autoEnabled == true { withdraw() }
        }
        refresh(clear: true)
    }

    func setAI(_ on: Bool) {
        guard change({ $0.setAI(on) }) else { return }
        invalidateInference()
        refresh(clear: true)
    }

    @discardableResult
    func stopAutomatic() -> Bool {
        guard change({ $0.autoEnabled = false }) else { return false }
        withdraw()
        refresh()
        return true
    }

    func setAutomatic(_ on: Bool) {
        if !on { stopAutomatic(); return }
        if change({ $0.autoEnabled = true }) { refresh() }
    }

    func setLearning(_ on: Bool) {
        guard change({ $0.learning = on ? CallLearning() : nil }) else { return }
        if inbox.autoEnabled == true { withdraw() }
        refresh()
    }

    func hide(_ item: CallSuggestion) {
        let now = Date()
        if change({ state in
            state.hide(item.number, until: now + 7 * 86400)
            state.learning?.record(item, outcome: .hidden, now: now)
        }) { refresh() }
    }

    func removed(_ entry: Entry) {
        guard entry.automatic == true || inbox.autoEnabled == true || inbox.learning != nil else { return }
        let now = Date()
        if change({ state in
            state.hide(entry.number, until: now + 7 * 86400)
            state.learning?.recordCorrection(entry.number, now: now)
        }) { refresh() }
    }

    func saved(_ entry: Entry, original: Entry?, suggestion: CallSuggestion?) {
        if let old = original, old.number != entry.number { removed(old) }
        guard let item = suggestion, inbox.enabled.isSuperset(of: item.sources) else { return }
        let now = Date()
        if change({ state in
            if entry.number == item.number {
                state.learning?.record(item, outcome: .accepted, now: now)
            } else {
                state.hide(item.number, until: now + 7 * 86400)
                state.learning?.record(item, outcome: .corrected, now: now)
            }
        }) { refresh() }
    }

    func restoreHidden() {
        if change({ $0.unhide() }) { refresh() }
    }

    func clearImports() {
        guard change({ $0.clearImports() }) else { return }
        invalidateInference()
        if inbox.autoEnabled == true { withdraw() }
        refresh(clear: true)
    }

    private func stillValid(_ state: SuggestionInbox, accessible: Set<CallSource>, ticket: Int) -> Bool {
        ready && revision == ticket && inbox == state &&
            accessible.allSatisfy { !($0.needsPermission) || reader.status($0) == .fullAccess }
    }

    private func read(_ state: SuggestionInbox, now: Date) async -> (contexts: [CallContext], failed: Set<CallSource>) {
        await reader.read(calendar: state.enabled.contains(.calendar),
                          reminders: state.enabled.contains(.reminder), now: now)
    }

    // Background refresh and the explicit Refresh action recheck deterministic
    // evidence only. Neither prompts for permission nor starts a model session.
    func scheduledRefresh() async -> Bool {
        if !ready { load() }
        guard change({ $0.prune(now: Date()) }) else { return false }
        let ticket = revision
        let state = inbox
        let now = Date()
        var contexts: [CallContext] = []
        if state.autoEnabled == true { contexts = await read(state, now: now).contexts }
        guard !Task.isCancelled else { return false }
        let inputs = contexts
        let plan = await Task.detached(priority: .utility) {
            AutomaticPlan.make(inputs, inbox: state, now: now)
        }.value
        let accessible = Set(inputs.map(\.source))
        guard !Task.isCancelled else { return false }
        return await AutomaticRefresh.sync(plan, force: true) {
            self.stillValid(state, accessible: accessible, ticket: ticket)
        }
    }

    func refresh(clear: Bool = false, debounce: Bool = false) {
        scan?.cancel()
        revision += 1
        let ticket = revision
        if clear { ranked = []; businesses = [] }
        guard ready, active else { busy = false; return }
        if !change({ $0.prune(now: Date()) }) { busy = false; return }
        let state = inbox
        let sources = state.enabled
        busy = !sources.isEmpty
        scan = Task {
            defer { if revision == ticket { busy = false } }
            if debounce {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            let now = Date()
            let result = await read(state, now: now)
            guard revision == ticket, !Task.isCancelled else { return }
            failed = failed.subtracting(sources).union(result.failed)
            let accessible = Set(result.contexts.map(\.source))
            let task = Task.detached(priority: .userInitiated) {
                (SuggestionReview.make(result.contexts, inbox: state, now: now),
                 AutomaticPlan.make(result.contexts, inbox: state, now: now))
            }
            let (review, plan) = await withTaskCancellationHandler(operation: { await task.value },
                                                                   onCancel: { task.cancel() })
            guard stillValid(state, accessible: accessible, ticket: ticket), !Task.isCancelled else { return }
            ranked = review.items
            businesses = review.businesses
            if state.autoEnabled == true || clear {
                await AutomaticRefresh.sync(plan) {
                    self.stillValid(state, accessible: accessible, ticket: ticket)
                }
            }
            guard !Task.isCancelled, state.aiEnabled == true, CallInference.available,
                  stillValid(state, accessible: accessible, ticket: ticket),
                  let enriched = await SuggestionReview.enriched(result.contexts, now: now) else { return }
            let improved = await Task.detached(priority: .utility) {
                SuggestionReview.make(enriched, inbox: state, now: now)
            }.value
            guard !Task.isCancelled, stillValid(state, accessible: accessible, ticket: ticket) else { return }
            ranked = improved.items
            businesses = improved.businesses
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
        let epoch = importRevision
        let raw = CallContext(source: source, title: title, details: text, date: now, end: nil)
        var analyzed = raw
        if inbox.aiEnabled == true { analyzed.hint = await CallInference.shared.analyze(raw) }
        let context = analyzed
        let items = await Task.detached(priority: .utility) {
            SuggestionInbox.extract(context, salt: salt, now: now)
        }.value
        guard !Task.isCancelled, epoch == importRevision, inbox.enabled.contains(source), inbox.salt == salt,
              change({ $0.receive(items, from: source, now: now) }) else {
            return "Nothing imported. Check Sources in Expected Calls."
        }
        if active { refresh(debounce: true) }
        return items.isEmpty ? "No callback number found." : "Checked for possible calls. Review suggestions in Expected Calls."
    }
}

struct SuggestCallsFromMail: AppIntent {
    static var title: LocalizedStringResource { "Suggest Calls from Mail" }
    static var description: IntentDescription { "Check the content and optional subject of an email for possible callbacks. Requires Mail in Sources. Imported numbers can corroborate an enabled automatic label." }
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
    static var description: IntentDescription { "Check a message or selected text for possible callbacks. Requires Messages & text in Sources. Imported numbers can corroborate an enabled automatic label." }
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
