import AppIntents
import BackgroundTasks
import CallKit
import Combine
import UIKit

// All mutations originate in this app, including its embedded App Intents.
// Reload requests run in order, even when an intent overlaps an active editor.
@MainActor
final class Directory: ObservableObject {
    static let shared = Directory()
    static var refreshID: String { (Bundle.main.bundleIdentifier ?? "") + ".refresh" }
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var loadedAt: Date?
    @Published private(set) var notice: String?
    @Published private(set) var disabled = false
    @Published private(set) var busy = false
    @Published private(set) var storageReady = false
    private var last: Task<Void, Never>?
    private var generation = 0
    private var nextAutomatic: Int64?

    var enabled: Bool { loadedAt != nil && notice == nil }
    var nextExpiry: Int64? { entries.map(\.until).min() }

    @discardableResult
    func apply(_ change: Edit, check: Int64? = nil, force: Bool = false,
               valid: @escaping @MainActor () -> Bool = { true }) async throws -> Bool {
        let predecessor = last
        generation += 1
        let ticket = generation
        busy = true
        let result = Task { @MainActor in
            await predecessor?.value
            guard valid() else { return false }
            if case .automatic = change { self.nextAutomatic = check }
            if case .clear = change { self.nextAutomatic = nil }
            return try await self.commit(change, force: force)
        }
        last = Task { _ = await result.result }
        defer { if ticket == generation { last = nil; busy = false } }
        return try await result.value
    }

    private func commit(_ change: Edit, force: Bool) async throws -> Bool {
        do {
            let previous = try Store.read()
            let alreadyLoaded = enabled && entries == previous
            entries = previous
            storageReady = true
            let current = try change.applying(to: previous, at: Store.now)
            if case .automatic = change, !force, current == previous, alreadyLoaded {
                reschedule()
                return true
            }
            try Store.write(current)
            entries = try Store.read()
        } catch let problem as Edit.Problem {
            throw problem
        } catch {
            reschedule(retry: true)
            storageReady = false
            loadedAt = nil
            notice = "Local storage is unavailable. Old caller labels may remain. Unlock your phone and retry."
            throw error
        }

        let manager = CXCallDirectoryManager.sharedInstance
        let id = (Bundle.main.bundleIdentifier ?? "") + ".Directory"
        loadedAt = nil
        disabled = false
        notice = nil
        // Leave a retry in place while a system request is in flight, even
        // if the final caller just expired and Phone still has the old list.
        reschedule(retry: true)
        do {
            let status = try await manager.enabledStatusForExtension(withIdentifier: id)
            if status == .disabled {
                reschedule()
                disabled = true
                notice = "Your list is saved here. Turn on Expected Calls in Call Blocking & Identification to show labels on incoming calls."
                return false
            }
            guard status == .enabled else {
                notice = "Caller ID status is unavailable. Check Settings and refresh again."
                return false
            }
            try await manager.reloadExtension(withIdentifier: id)
            loadedAt = Date()
            reschedule()
            return true
        } catch {
            notice = "Saved locally. Phone may still show old labels. Refresh to try again."
            reschedule(retry: true)
            return false
        }
    }

    func refresh() async -> Bool {
        do { return try await apply(.refresh) }
        catch { return false }
    }

    func settings() async {
        do { try await CXCallDirectoryManager.sharedInstance.openSettings() }
        catch {
            notice = "In Settings, open Phone → Call Blocking & Identification and turn on Expected Calls."
        }
    }

    func prepareForBackgroundRefresh() { reschedule(retry: true) }

    private func reschedule(retry: Bool = false) {
        let scheduler = BGTaskScheduler.shared
        guard nextExpiry != nil || nextAutomatic != nil || retry else {
            scheduler.cancel(taskRequestWithIdentifier: Self.refreshID)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        var earliest = min(nextExpiry ?? Int64.max, nextAutomatic ?? Int64.max)
        if earliest <= Store.now { earliest = Store.now + 60 }
        if retry {
            let fallback = Store.now + 1800
            earliest = earliest > Store.now ? min(earliest, fallback) : fallback
        }
        request.earliestBeginDate = Date(timeIntervalSince1970: Double(earliest))
        // Background App Refresh is discretionary. Foreground and Shortcuts paths remain available.
        try? scheduler.submit(request)
    }
}

// The serialized queue checks scan freshness immediately before the write.
// Import actions cannot publish a number directly.
@MainActor
enum AutomaticRefresh {
    @discardableResult
    static func sync(_ plan: AutomaticPlan, force: Bool = false,
                     valid: @escaping @MainActor () -> Bool) async -> Bool {
        do {
            return try await Directory.shared.apply(.automatic(plan.entries), check: plan.nextCheck,
                                                    force: force, valid: valid)
        } catch { return false }
    }
}

// Both callbacks can fire. Complete the request exactly once, without
// waiting for an outstanding CallKit request after the deadline.
private final class RefreshCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var request: BGTask?
    init(_ request: BGTask) { self.request = request }
    func finish(_ success: Bool) {
        lock.lock()
        let pending = request
        request = nil
        lock.unlock()
        pending?.setTaskCompleted(success: success)
    }
}

final class RefreshDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey:Any]? = nil) -> Bool {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Directory.refreshID, using: .main) { task in
            Directory.shared.prepareForBackgroundRefresh()
            let completion = RefreshCompletion(task)
            let worker = Task { @MainActor in
                let success = await SuggestionCenter.shared.scheduledRefresh()
                completion.finish(success)
            }
            task.expirationHandler = { worker.cancel(); completion.finish(false) }
        }
        return true
    }
}

enum CallLifetime: String, AppEnum {
    case hour, today, threeDays, week
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Label duration" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [.hour: "1 hour", .today: "24 hours", .threeDays: "3 days", .week: "7 days"]
    }
    var interval: Int64 {
        switch self { case .hour: 3600; case .today: 86400; case .threeDays: 259200; case .week: 604800 }
    }
}

struct ExpectCall: AppIntent {
    static var title: LocalizedStringResource { "Expect a Call" }
    static var description: IntentDescription { "Save a temporary caller ID label for one exact US or Canadian phone number. Existing labels are never overwritten." }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }
    @Parameter(title: "Phone number") var phone: String
    @Parameter(title: "Caller label") var callerLabel: String
    @Parameter(title: "Keep for", default: .today) var lifetime: CallLifetime
    static var parameterSummary: some ParameterSummary {
        Summary("Expect \(\.$phone) as \(\.$callerLabel) for \(\.$lifetime)")
    }
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard !phone.contains(where: \.isLetter), let n = Intake.strict(phone),
              let title = Intake.title(callerLabel) else { throw Edit.Problem.invalid }
        let row = Entry(number: n, label: title, until: Store.now + lifetime.interval)
        let ok = try await Directory.shared.apply(.put(row, replacing: nil))
        return .result(value: ok ? "Caller ID refreshed" : "Saved locally. Open Expected Calls to check caller ID.")
    }
}

struct RefreshExpectedCalls: AppIntent {
    static var title: LocalizedStringResource { "Refresh Expected Calls" }
    static var description: IntentDescription { "Recheck automatic labels if enabled, drop expired labels and reload caller ID. Returns no caller details." }
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let ok = await SuggestionCenter.shared.scheduledRefresh()
        return .result(value: ok ? "Caller ID refreshed" : "Open Expected Calls to check caller ID.")
    }
}
