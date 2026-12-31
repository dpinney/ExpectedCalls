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

    init(_ old: Entry? = nil, text: String = "", suggestion: CallSuggestion? = nil) {
        original = old
        self.suggestion = suggestion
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
    var body: some View {
        NavigationStack {
            List {
                status
                if let error = ui.error {
                    Section { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red) }
                }
                if directory.storageReady {
                    SuggestionSection(center: suggestions, saved: directory.entries, setup: { ui.sources = true }) {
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
                        Button("Suggestion sources", systemImage: "slider.horizontal.3") { ui.sources = true }
                        Button("Refresh caller ID", systemImage: "arrow.clockwise") { Task { _ = await directory.refresh() } }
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
            .confirmationDialog("Remove all saved caller labels?", isPresented: $ui.eraseAll, titleVisibility: .visible) {
                Button("Remove all", role: .destructive) { change(.clear) }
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
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(300)) } catch { return }
                    if !suggestions.inbox.enabled.isEmpty { suggestions.refresh() }
                }
            }
            .task(id: phase) {
                guard phase == .active else { return }
                _ = await directory.refresh()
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

    private func change(_ edit: Edit) {
        ui.error = nil
        Task {
            do { _ = try await directory.apply(edit); ui.query = "" }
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
                else { Button("Refresh", systemImage: "arrow.clockwise") {
                    Task { _ = await directory.refresh() }
                }.labelStyle(.iconOnly).buttonStyle(.borderless).frame(minWidth: 44, minHeight: 44) }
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
            Text("Paste a phone number or a signature to review it. Only labels you save enter the directory.")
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
                    } header: { Text("Why this number") }
                      footer: { Text("Check the source and number. Anyone can claim to be calling, and caller ID can be spoofed.") }
                }
                Section {
                    TextField("Number or signature", text: $draft.input, axis: .vertical)
                        .lineLimit(1...4).keyboardType(.phonePad).autocorrectionDisabled().textInputAutocapitalization(.never)
                    PasteButton(payloadType: String.self) { values in
                        if let text = values.first { draft.input = text }
                    }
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
                    Text("In Options → Suggestion sources, choose Calendar, Reminders or Shortcuts imports. The app checks activity on this phone. Tap a suggestion to review its number, label and expiry. Only Save sends a suggestion to caller ID.")
                    Text("Mail and Messages require a Shortcuts automation. An exact number in several sources is a stronger clue. A possible match by name uses a number from Mail and may be wrong.")
                }
                Section("In Shortcuts") {
                    Text("Use Expect a Call with a number, short label and duration. Refresh Expected Calls prunes expired entries and reloads caller ID.")
                }
                Section("Privacy and expiry") {
                    Text("Only saved numbers, labels and expiry times go to Phone. The app keeps suggestion data separately on your iPhone. Reset it in Sources. The system keeps its own copy of active labels.")
                    Text("CallKit has no expiry timer for individual numbers. Check for a successful refresh after the deadline, especially if Background App Refresh is off.")
                }
            }.navigationTitle("Caller ID").toolbar { Button("Done") { dismiss() } }
        }
    }
}
