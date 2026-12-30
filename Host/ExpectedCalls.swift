import CallKit
import Combine
import SwiftUI

@main
struct ExpectedCallsApp: App {
    var body: some Scene { WindowGroup { Panel() } }
}

@MainActor
final class DirectoryModel: ObservableObject {
    @Published var input = ""
    @Published var label = ""
    @Published var seconds = 86400
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var status = "Checking caller ID…"
    @Published private(set) var busy = false
    @Published private(set) var ready = false
    @Published private(set) var needsSettings = false
    @Published private(set) var loaded = false

    var number: Int64 {
        guard input.utf8.count <= 4096, !input.utf8.contains(0) else { return 0 }
        return input.trimmingCharacters(in: .whitespacesAndNewlines).withCString { ec_parse($0) }
    }
    var title: String { label.trimmingCharacters(in: .whitespacesAndNewlines) }
    var duplicate: Bool {
        let candidate = number
        return entries.contains { $0.number == candidate }
    }
    var valid: Bool {
        ready && number > 0 && !title.isEmpty && title.count <= 48 &&
            title.rangeOfCharacter(from: .controlCharacters) == nil && !duplicate && entries.count < 256
    }

    func save() {
        guard valid else { return }
        refresh(add: Entry(number: number, label: title, until: Store.now + Int64(seconds)))
    }

    func openSettings() {
        Task {
            do { try await CXCallDirectoryManager.sharedInstance.openSettings() }
            catch { status = "Open Settings → Apps → Phone → Call Blocking & Identification." }
        }
    }

    func refresh(add: Entry? = nil, remove: Int64? = nil) {
        guard !busy else { return }
        busy = true
        loaded = false
        status = "Refreshing caller ID…"
        Task {
            defer { busy = false }
            do {
                var next = try Store.read()
                if let remove { next.removeAll { $0.number == remove } }
                if let add { next.append(add) }
                try Store.write(next)
                entries = try Store.read()
                if add != nil {
                    input = ""
                    label = ""
                }
                ready = true
            } catch {
                ready = false
                entries = []
                status = "Cannot update local storage. Caller ID may still show old labels. Try refreshing."
                return
            }
            let manager = CXCallDirectoryManager.sharedInstance
            guard let bundleID = Bundle.main.bundleIdentifier else {
                status = "Cannot find this app’s caller ID extension."
                return
            }
            let id = bundleID + ".Directory"
            do {
                let enabled = try await manager.enabledStatusForExtension(withIdentifier: id)
                needsSettings = enabled != .enabled
                guard !needsSettings else {
                    status = "Local list only. Enable Expected Calls in Phone settings under Call Blocking & Identification."
                    return
                }
                try await manager.reloadExtension(withIdentifier: id)
                loaded = true
                status = "Caller ID refreshed at \(Date().formatted(date: .omitted, time: .standard))."
            } catch {
                status = "Local list saved. Caller ID may still show old labels. Refresh to retry. \(error.localizedDescription)"
            }
        }
    }
}

struct Panel: View {
    @Environment(\.scenePhase) private var phase
    @StateObject private var model = DirectoryModel()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(model.status, systemImage: model.loaded ? "checkmark.circle.fill" : "phone.badge.checkmark")
                        .font(.subheadline)
                    if model.needsSettings {
                        Button("Open Phone Settings") { model.openSettings() }
                    }
                    Button("Refresh now", systemImage: "arrow.clockwise") { model.refresh() }
                }
                compose
                if !model.entries.isEmpty {
                    Section("Saved on this iPhone") {
                        ForEach(model.entries) { item in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.label).font(.headline)
                                Text("+" + String(item.number)).monospacedDigit()
                                Text("Expires \(Date(timeIntervalSince1970: Double(item.until)), format: .dateTime)")
                                    .font(.footnote).foregroundStyle(.secondary)
                                Button("Remove", role: .destructive) { model.refresh(remove: item.number) }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
            .tint(.teal)
            .disabled(model.busy)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Expected Calls")
            .onAppear { model.refresh() }
            .onChange(of: phase) { _, next in if next == .active { model.refresh() } }
            .task(id: phase) {
                guard phase == .active else { return }
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    if model.entries.contains(where: { $0.until <= Store.now }) { model.refresh() }
                }
            }
        }
    }

    private var compose: some View {
        Section {
            TextField("Phone number or pasted signature", text: $model.input, axis: .vertical)
                .lineLimit(1...4).autocorrectionDisabled().textInputAutocapitalization(.never)
            if model.number > 0 {
                Label("+" + String(model.number), systemImage: "phone.fill").monospacedDigit()
                if model.duplicate {
                    Text("Remove the existing label for this number before adding it again.").font(.footnote)
                }
            } else {
                Text("Enter ten digits or a +1 number. In pasted text, put one number on a line beginning with Tel:, Phone:, Mobile: or Callback:.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            TextField("Label, e.g. Repair estimate", text: $model.label)
            if model.title.count > 48 {
                Text("Use 48 characters or fewer.").font(.footnote).foregroundStyle(.red)
            }
            Picker("Keep for", selection: $model.seconds) {
                Text("2 minutes").tag(120)
                Text("1 hour").tag(3600)
                Text("1 day").tag(86400)
                Text("7 days").tag(604800)
            }
            if model.entries.count >= 256 {
                Text("The list is full. Remove a number to add another.").font(.footnote)
            }
            Button("Save label", systemImage: "plus.circle.fill") { model.save() }
                .disabled(!model.valid)
        } header: {
            Text("New expected call")
        } footer: {
            Text("The label may appear on the Lock Screen. Caller ID can be spoofed. Expired labels may remain until you reopen the app and caller ID refreshes.")
        }
    }
}
