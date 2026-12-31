import Combine
import EventKit
import SwiftUI

@main
struct ExpectedCallsApp: App {
    @UIApplicationDelegateAdaptor(RefreshDelegate.self) private var delegate
    var body: some Scene { WindowGroup { Panel() } }
}

@MainActor
private final class Draft: Identifiable, ObservableObject {
    let original: Entry?
    let suggestion: CallSuggestion?
    @Published var input = "" { didSet {
        candidates = Intake.scan(input)
        choice = candidates.count == 1 ? candidates.first : nil
    } }
    @Published private(set) var candidates: [Int64] = []
    @Published var choice: Int64?
    @Published var label = ""
    @Published var duration = 86400
    @Published var customDate = Date().addingTimeInterval(86400)
    @Published var error: String?
    @Published var saving = false
    @Published var lookup: String?

    init(_ old: Entry? = nil, text: String = "", suggestion: CallSuggestion? = nil, lookup: String? = nil) {
        original = old
        self.suggestion = suggestion
        self.lookup = lookup
        if let old {
            input = old.phone
            label = old.label
            duration = 0
            customDate = old.expiry
        } else if let suggestion {
            input = Intake.formatted(suggestion.number)
            label = suggestion.label
            duration = 0
            customDate = suggestion.expiry
        } else { input = text }
        candidates = Intake.scan(input)
        choice = candidates.count == 1 ? candidates.first : nil
    }
    func findBusiness() {
        if let business = suggestion?.business, !business.isEmpty {
            lookup = business
        } else {
            let seed = BusinessQuery.seed(suggestion?.title ?? "")
            lookup = seed.isEmpty ? BusinessQuery.seed(label) : seed
        }
    }
    func useBusiness(_ number: Int64, _ name: String) {
        input = Intake.formatted(number)
        label = name
        error = nil
        lookup = nil
    }
    var until: Int64 { duration == 0 ? Int64(customDate.timeIntervalSince1970) : Store.now + Int64(duration) }
    var entry: Entry? {
        guard let choice, let name = Intake.title(label), until > Store.now else { return nil }
        return Entry(number: choice, label: name, until: until)
    }
}

@MainActor
private final class Presentation: ObservableObject {
    @Published var draft: Draft?
    @Published var query = ""
    @Published var help = false
    @Published var sources = false
    @Published var eraseAll = false
    @Published var removing: Entry?
    @Published var error: String?
}

private struct Panel: View {
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var directory = Directory.shared
    @StateObject private var ui = Presentation()
    @ObservedObject private var suggestions = SuggestionCenter.shared
    private var pollSeconds: Int {
        guard phase == .active, !suggestions.inbox.enabled.isEmpty else { return 0 }
        return suggestions.inbox.autoEnabled == true ? 60 : 300
    }
    var body: some View {
        NavigationStack {
            List {
                status
                if let error = ui.error {
                    Section { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red) }
                }
                if directory.storageReady {
                    SuggestionSection(center: suggestions, saved: directory.entries,
                                      setup: { ui.sources = true }, lookup: { ui.draft = Draft(lookup: $0) }) {
                        ui.draft = Draft(suggestion: $0)
                    }
                    if directory.entries.isEmpty {
                        if suggestions.ranked.isEmpty { quickStart }
                        else { Section { Button("Add manually", systemImage: "plus") { ui.draft = Draft() } } }
                    }
                    else { saved }
                }
            }
            .listSectionSpacing(.compact)
            .refreshable {
                suggestions.refresh()
                _ = await directory.refresh()
            }
            .navigationTitle("Expected Calls")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("How caller ID works", systemImage: "questionmark.circle") { ui.help = true }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button("Find a business", systemImage: "map") { ui.draft = Draft(lookup: "") }
                            .disabled(!directory.storageReady || directory.entries.count >= 256)
                        Button("Suggestion sources", systemImage: "slider.horizontal.3") { ui.sources = true }
                        Button("Refresh caller ID", systemImage: "arrow.clockwise", action: refresh)
                        Button("Open Phone settings", systemImage: "gearshape") { Task { await directory.settings() } }
                        Button("Remove all labels", systemImage: "trash", role: .destructive) { ui.eraseAll = true }
                            .disabled(directory.entries.isEmpty)
                    } label: { Label("Options", systemImage: "ellipsis.circle") }
                    if !directory.entries.isEmpty {
                        Button("Add expected call", systemImage: "plus") { ui.draft = Draft() }
                            .disabled(directory.entries.count >= 256)
                    }
                }
            }
            .sheet(item: $ui.draft) { draft in Editor(draft: draft) }
            .sheet(isPresented: $ui.sources) { SourceSettings(center: suggestions) }
            .sheet(isPresented: $ui.help) { Guide() }
            .confirmationDialog("Remove all caller labels?", isPresented: $ui.eraseAll, titleVisibility: .visible) {
                Button("Remove all", role: .destructive) { change(.clear) }
            } message: {
                if suggestions.inbox.autoEnabled == true { Text("This also turns off automatic labels.") }
            }
            .alert("Remove this caller label?", isPresented: Binding(get: { ui.removing != nil },
                set: { if !$0 { ui.removing = nil } }), presenting: ui.removing) { item in
                Button("Remove", role: .destructive) { change(.remove(item)) }
                Button("Cancel", role: .cancel) {}
            } message: { item in Text(item.label + "\n" + item.phone) }
            .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
                if phase == .active { suggestions.refresh(debounce: true) }
            }
            .task(id: phase) {
                suggestions.foreground(phase == .active)
                guard phase == .active else { return }
                _ = await directory.refresh()
            }
            .task(id: pollSeconds) {
                let interval = pollSeconds
                guard interval > 0 else { return }
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(interval)) } catch { return }
                    guard !Task.isCancelled else { return }
                    suggestions.refresh()
                }
            }
            .task(id: phase == .active && directory.storageReady ? directory.nextExpiry : nil) {
                guard phase == .active, directory.storageReady, let expiry = directory.nextExpiry else { return }
                while !Task.isCancelled {
                    let remaining = expiry - Store.now
                    if remaining <= 0 { _ = await directory.refresh(); return }
                    do { try await Task.sleep(for: .seconds(min(60, remaining))) } catch { return }
                }
            }
        }
        .tint(.teal)
        .privacySensitive()
    }

    private func refresh() {
        suggestions.refresh()
        Task { _ = await directory.refresh() }
    }

    private func change(_ edit: Edit) {
        ui.error = nil
        if case .clear = edit, !suggestions.stopAutomatic() {
            ui.error = "Couldn’t turn off automatic labels. Unlock your phone and try again."
            return
        }
        Task {
            do {
                _ = try await directory.apply(edit)
                if case .remove(let entry) = edit { suggestions.removed(entry) }
                ui.query = ""
            }
            catch { ui.error = error.localizedDescription; _ = await directory.refresh() }
        }
    }

    private var status: some View {
        Section {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: directory.enabled ? "checkmark" : "phone.fill")
                    .font(.headline).foregroundStyle(directory.enabled ? .teal : Color.indigo)
                    .frame(width: 40, height: 40)
                    .background((directory.enabled ? Color.teal : Color.indigo).opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(directory.busy ? "Refreshing caller ID" : directory.enabled ? "Caller ID is on" :
                        directory.disabled ? "Enable caller ID" : directory.notice == nil ? "Checking caller ID" : "Check caller ID")
                        .font(.headline)
                    if let time = directory.loadedAt {
                        Text("Refreshed \(time.formatted(date: .omitted, time: .standard))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if directory.busy { ProgressView() }
                else { Button("Refresh", systemImage: "arrow.clockwise", action: refresh)
                    .labelStyle(.iconOnly).buttonStyle(.borderless).frame(minWidth: 44, minHeight: 44) }
            }
            if let notice = directory.notice {
                VStack(alignment: .leading, spacing: 12) {
                    Text(notice).font(.subheadline).foregroundStyle(.secondary)
                    if directory.disabled {
                        Button("Open Phone settings", systemImage: "gearshape") { Task { await directory.settings() } }
                            .buttonStyle(.bordered)
                    }
                }.padding(.vertical, 2)
            }
        }
    }

    private var quickStart: some View {
        Section {
            VStack(alignment: .leading, spacing: 16) {
                Text("Know who’s calling").font(.title2.bold())
                Text("Give an unfamiliar number a temporary name without saving it in Contacts.")
                    .foregroundStyle(.secondary)
                HStack(spacing: 11) {
                    Image(systemName: "phone.fill").font(.title3).foregroundStyle(.white)
                        .frame(width: 44, height: 44).background(.teal, in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Example label").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        Text("Repair shop · Estimate").font(.headline)
                        Text("+1 (617) 555-0123").font(.subheadline.monospacedDigit())
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    .background(.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                Button { ui.draft = Draft() } label: {
                    Label("Add expected call", systemImage: "plus").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large).tint(Color(red: 0.0, green: 0.43, blue: 0.45))
                PasteButton(payloadType: String.self) { values in
                    if let text = values.first { ui.draft = Draft(text: text) }
                }.frame(maxWidth: .infinity).buttonStyle(.bordered)
            }.padding(.vertical, 6)
        } footer: {
            Text("Paste a number or signature to review it. For a business without a number, use Find a business in Options.")
        }
    }

    private var saved: some View {
        let entries = directory.entries.filter { $0.contains(ui.query) }.sorted { $0.until < $1.until }
        return Section {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Name or number", text: $ui.query).autocorrectionDisabled()
                if !ui.query.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") { ui.query = "" }.labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            if entries.isEmpty { Text("No matching calls").foregroundStyle(.secondary) }
            ForEach(entries) { entry in
                Button { ui.draft = Draft(entry) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.label).font(.headline)
                            if entry.automatic == true {
                                Label("Automatic", systemImage: "clock.arrow.circlepath")
                                    .font(.caption.weight(.medium)).foregroundStyle(.indigo)
                                    .padding(.horizontal, 7).padding(.vertical, 3)
                                    .background(Color.indigo.opacity(0.10), in: Capsule())
                            }
                            Text(entry.phone).font(.subheadline.monospacedDigit())
                            Label(entry.expiry.formatted(date: .abbreviated, time: .shortened), systemImage: "clock")
                                .font(.caption).foregroundStyle(.secondary).accessibilityLabel("Expires \(entry.expiry.formatted())")
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                    }.contentShape(Rectangle()).padding(.vertical, 4)
                }.buttonStyle(.plain)
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Remove", systemImage: "trash", role: .destructive) { ui.removing = entry }
                        Button("Edit", systemImage: "pencil") { ui.draft = Draft(entry) }.tint(.indigo)
                    }
            }
        } header: { Text("Expiring first · \(entries.count)") }
        footer: { Text("iOS may keep expired labels until the next successful refresh. Reopen the app to refresh now. Swipe left to remove.") }
    }
}

private struct Editor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var draft: Draft
    @ObservedObject private var directory = Directory.shared
    private var duplicate: Entry? {
        directory.entries.first { $0.number == draft.choice && $0.number != draft.original?.number }
    }
    var body: some View {
        NavigationStack {
            Form {
                if let item = draft.suggestion {
                    Section {
                        Text(item.title).font(.headline)
                        SuggestionReason(item: item)
                        if draft.choice != item.number {
                            Text(Intake.formatted(item.number)).monospacedDigit()
                        }
                    } header: { Text(draft.choice == item.number ? "Why this number" : "Original suggestion") }
                      footer: { Text("Check the source and number. Anyone can claim to be calling, and caller ID can be spoofed.") }
                }
                if draft.original?.automatic == true {
                    Section {
                        Label("Automatic label", systemImage: "clock.arrow.circlepath")
                        Text("Save to make this a manual label. It will stay until the expiry you choose.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Section {
                    TextField("Number or signature", text: $draft.input, axis: .vertical)
                        .lineLimit(1...4).keyboardType(.phonePad).autocorrectionDisabled().textInputAutocapitalization(.never)
                    PasteButton(payloadType: String.self) { values in
                        if let text = values.first { draft.input = text }
                    }
                    Button("Find a business", systemImage: "map") { draft.findBusiness() }
                    if !draft.input.isEmpty && draft.candidates.isEmpty {
                        Text(draft.input.utf8.count > 4096 ? "Paste a shorter excerpt." : "Enter the ten-digit number or +1 number without an extension.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if draft.candidates.count > 1 { Text("Select one callback number").font(.subheadline.bold()) }
                    ForEach(draft.candidates, id: \.self) { n in
                        Button {
                            draft.choice = n
                        } label: {
                            HStack {
                                Image(systemName: draft.choice == n ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(draft.choice == n ? Color.teal : .secondary)
                                Text(Intake.formatted(n)).font(.body.monospacedDigit()).foregroundStyle(.primary)
                            }
                        }.accessibilityAddTraits(draft.choice == n ? .isSelected : [])
                    }
                    if let match = duplicate {
                        Text("Already saved as “\(match.label)”. Edit that entry from the list.").font(.footnote).foregroundStyle(.orange)
                    }
                } header: { Text("Callback number") }
                  footer: { Text("Check the number above. It must exactly match the incoming caller ID.") }
                Section {
                    TextField("Company · Reason", text: $draft.label).textInputAutocapitalization(.sentences)
                    if !draft.label.isEmpty {
                        HStack {
                            Label(draft.label, systemImage: "phone.fill").lineLimit(2)
                            Spacer()
                            Text("\(draft.label.count)/48").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }.foregroundStyle(Intake.title(draft.label) == nil ? Color.red : .primary)
                    }
                } header: { Text("Caller label") }
                  footer: { Text("Use a short label that can appear on the Lock Screen.") }
                Section {
                    Picker("Keep for", selection: $draft.duration) {
                        Text("2 minutes · test").tag(120)
                        Text("1 hour").tag(3600)
                        Text("24 hours").tag(86400)
                        Text("3 days").tag(259200)
                        Text("7 days").tag(604800)
                        Text("Until a date").tag(0)
                    }
                    if draft.duration == 0 {
                        DatePicker("Expires", selection: $draft.customDate, in: Date()...)
                    }
                    if let error = draft.error { Text(error).foregroundStyle(.red) }
                } footer: {
                    Text("Background refresh depends on iOS. Open Expected Calls to make sure expired labels are removed.")
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .disabled(draft.saving)
            .navigationTitle(draft.original != nil ? "Edit call" : draft.suggestion != nil ? "Review call" : "New call")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $draft.lookup) { seed in
                BusinessLookup(initialName: seed) { number, name in draft.useBusiness(number, name) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(draft.saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(draft.entry == nil || duplicate != nil || draft.saving || !directory.storageReady)
                }
            }
            .interactiveDismissDisabled(draft.saving)
        }
    }
    private func save() {
        guard let entry = draft.entry else { return }
        draft.saving = true
        Task {
            defer { draft.saving = false }
            do {
                _ = try await directory.apply(.put(entry, replacing: draft.original))
                SuggestionCenter.shared.saved(entry, original: draft.original, suggestion: draft.suggestion)
                dismiss()
            } catch { draft.error = error.localizedDescription }
        }
    }
}

private struct Guide: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section("Set up once") {
                    Text("In Settings, find Phone, then open Call Blocking & Identification. Enable Expected Calls, then return here.")
                    Button("Open Phone settings") { Task { await Directory.shared.settings() } }
                }
                Section("What gets identified") {
                    Text("Only the exact incoming +1 number can match. Contacts take priority. Blocked caller ID, alternate lines and switchboards can prevent a match.")
                    Text("A familiar label is a reminder. Caller ID can be spoofed. This app never blocks calls or overrides Focus or screening.")
                }
                Section("Suggested calls") {
                    Text("In Options → Suggestion sources, choose Calendar or Reminders. Connect Mail and Messages through Shortcuts. Tap a suggestion to check the number, label and expiry.")
                    Text("A number found in several sources is a stronger clue. A name match may link a reminder or event to the wrong email.")
                    Text("On supported devices, you can turn on AI to help distinguish incoming calls from calls you plan to make. It runs on this iPhone and can miss context. Basic matching also works without AI.")
                    Text("With learning on, the suggestions you save, hide or correct help rank future matches on this iPhone.")
                }
                Section("Find a business") {
                    Text("Open Find a business from Options or the call editor. Review the business name and area before searching Apple Maps. The app sends the displayed search text only when you tap Search.")
                    Text("Check the address and choose a number to review it in the editor. A branch may call from another line. Maps results require your approval before saving.")
                }
                Section("Automatic labels") {
                    Text("With automatic labels on, a timed event or reminder must mention an incoming call and include a single number. The same number must appear in another source or have repeated recent approvals.")
                    Text("A generic label like “Likely delivery” can appear without review starting an hour before the expected call. The app never uses an AI guess or Maps result alone to add a label.")
                    Text("Look for the Automatic badge. Tap a label to edit and save it manually. Swipe left to remove it. Removing all labels also turns off automatic labels.")
                }
                Section("In Shortcuts") {
                    Text("Use Expect a Call with a number, short label and duration. Refresh Expected Calls prunes expired entries and reloads caller ID.")
                }
                Section("Privacy and expiry") {
                    Text("Phone keeps its own copy of active numbers and labels. Suggestion data stays separate on this iPhone. You can reset it in Sources.")
                    Text("While open, the app checks suggestions every minute with automatic labels on, or every five minutes otherwise. iOS decides when background refresh runs. Phone may keep expired labels until the next successful refresh. Reopen the app to check.")
                }
            }.navigationTitle("Caller ID").toolbar { Button("Done") { dismiss() } }
        }
    }
}
