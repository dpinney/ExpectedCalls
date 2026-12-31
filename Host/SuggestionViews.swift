import SwiftUI

struct SuggestionSection: View {
    @ObservedObject var center: SuggestionCenter
    let saved: [Entry]
    let setup: () -> Void
    let lookup: (String) -> Void
    let review: (CallSuggestion) -> Void
    @State private var expanded = false

    var body: some View {
        let rows = center.inbox.visible(center.ranked, saved: saved, now: Date())
        let off = center.inbox.enabled.isEmpty
        Section {
            if let problem = center.problem {
                Button(action: setup) { Label(problem, systemImage: "exclamationmark.circle") }
            } else if off {
                Button(action: setup) {
                    HStack(spacing: 14) {
                        Image(systemName: "phone.badge.plus").font(.title2).foregroundStyle(.teal)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Suggest upcoming calls").font(.headline)
                            Text("Find callbacks in Calendar, Reminders, Mail and messages.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
                    }.contentShape(Rectangle()).padding(.vertical, 4)
                }.buttonStyle(.plain)
            } else {
                if !center.failed.isDisjoint(with: center.inbox.enabled) {
                    Button("Check source access", systemImage: "exclamationmark.triangle", action: setup)
                }
                if rows.isEmpty && center.businesses.isEmpty {
                    Text(center.busy ? "Checking for callbacks…" : "No new likely calls")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if !center.busy && center.inbox.enabled.contains(.mail) && center.inbox.lastMail == nil {
                        Button("Set up the Mail automation", action: setup)
                    }
                }
                ForEach(Array(rows.prefix(expanded ? rows.count : 3))) { item in
                    Button { review(item) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: item.sources.first?.icon ?? "phone")
                                .font(.headline).foregroundStyle(.teal)
                                .frame(width: 34, height: 34).background(.teal.opacity(0.10), in: Circle())
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).font(.headline).lineLimit(2)
                                Text(Intake.formatted(item.number)).monospacedDigit()
                                SuggestionReason(item: item)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                        }.padding(.vertical, 4).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Review the number and label before saving")
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Hide for 7 days", systemImage: "eye.slash") { center.hide(item) }.tint(.indigo)
                    }
                }
                ForEach(center.businesses, id: \.self) { name in
                    Button { lookup(name) } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(name).font(.headline).foregroundStyle(.primary)
                                Text("Find a number in Apple Maps").font(.caption)
                            }
                        } icon: { Image(systemName: "map") }
                    }.accessibilityHint("Review the search text before searching Apple Maps")
                }
                if rows.count > 3 {
                    Button(expanded ? "Show fewer" : "Show all \(rows.count)") { expanded.toggle() }
                }
            }
        } header: {
            if !off {
                HStack {
                    Text("Suggested")
                    if center.busy { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Sources", action: setup).textCase(nil).font(.subheadline)
                }
            }
        } footer: {
            if !rows.isEmpty { Text("Tap to review. Swipe to hide for a week.") }
        }
    }
}

struct SuggestionReason: View {
    let item: CallSuggestion
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.reason)
            if item.analyzed {
                Label("On-device analysis", systemImage: "sparkles")
                if let name = item.business { Text(name) }
                if let timing = item.timing { Text("Possible timing · \(timing)") }
            }
            Text(item.sources.map(\.name).joined(separator: " + ")).fontWeight(.medium)
            if let date = item.date {
                let stamp = date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                Text(item.sources.contains(.calendar) || item.sources.contains(.reminder) ? stamp : "Imported " + stamp)
            }
        }.font(.caption).foregroundStyle(.secondary)
    }
}

struct SourceSettings: View {
    @ObservedObject var center: SuggestionCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var reset = false
    @State private var receipt: String?
    var body: some View {
        NavigationStack {
            Form {
                if let problem = center.problem {
                    Text(problem).foregroundStyle(.red)
                }
                Section {
                    switchRow(.calendar)
                    switchRow(.reminder)
                    if !center.failed.isEmpty {
                        Button("Open iOS settings", systemImage: "gearshape") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                } header: { Text("On this iPhone") }
                  footer: {
                    Text("Look through the next seven days, recent events and open reminders. iOS requires full access to read these. Expected Calls never edits them.")
                }
                Section {
                    switchRow(.mail)
                    if center.inbox.enabled.contains(.mail) {
                        instructions(mail: true)
                        if let date = center.inbox.lastMail {
                            Text("Last email checked \(date.formatted(date: .abbreviated, time: .shortened))").font(.caption)
                        }
                    }
                    switchRow(.shared)
                    if center.inbox.enabled.contains(.shared) {
                        instructions(mail: false)
                        PasteButton(payloadType: String.self) { strings in
                            if let value = strings.first {
                                Task { receipt = await center.receive(.shared, title: "", text: value) }
                            }
                        }
                        if let receipt { Text(receipt).font(.caption) }
                    }
                } header: { Text("From Shortcuts") }
                  footer: {
                    Text("Only text sent to these actions is checked. Choose trusted senders. Actions can run while locked after first unlock. Turning a source off clears its imports.")
                }
                preferences
                Section {
                    if !center.inbox.muted.isEmpty {
                        Button("Restore hidden suggestions") { center.restoreHidden() }
                    }
                    if !center.inbox.imports.isEmpty || center.inbox.lastMail != nil {
                        Button("Clear Mail and text history", role: .destructive) { center.clearImports(); receipt = nil }
                    }
                    Button("Reset suggestions", role: .destructive) { reset = true }
                        .disabled(center.asking != nil)
                } header: { Text("On-device storage") }
                  footer: {
                    Text("The app keeps numbers, times, matching clues and fingerprints of name pairs from subjects for up to 72 hours of suggestions. It discards message text. Hidden numbers stay hidden for seven days. Expired records are pruned on refresh. Reset clears learning and automatic labels. It keeps manual labels.")
                }
            }
            .navigationTitle("Sources").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .confirmationDialog("Turn off all sources and erase suggestion data?", isPresented: $reset, titleVisibility: .visible) {
                Button("Reset suggestions", role: .destructive) { center.reset(); receipt = nil }
            }
        }.privacySensitive()
    }

    @ViewBuilder private var preferences: some View {
        Section {
            Toggle(isOn: Binding(get: { center.inbox.aiEnabled == true }, set: center.setAI)) {
                Label("On-device AI", systemImage: "sparkles")
            }.disabled(center.inbox.aiEnabled != true && !CallInference.available)
            Text(CallInference.availability).font(.footnote).foregroundStyle(.secondary)
        } header: { Text("Understand call details") }
          footer: {
            Text("Apple Intelligence checks short excerpts for who will call, the business, purpose and timing. It can make mistakes. The basic rules still work without AI. No cloud model or API key.")
        }

        Section {
            Toggle(isOn: Binding(get: { center.inbox.learning != nil }, set: center.setLearning)) {
                Label("Learn from reviews", systemImage: "checklist")
            }
            if let history = center.inbox.learning, history.count > 0 {
                Button("Forget \(history.count) reviews", role: .destructive) { center.setLearning(true) }
            }
        } footer: {
            Text("Approvals, hidden suggestions and number corrections change the order of future matches. Up to 256 decisions stay on this iPhone for at most 90 days. Turning this off erases them.")
        }

        Section {
            Toggle(isOn: Binding(get: { center.inbox.autoEnabled == true }, set: center.setAutomatic)) {
                Label("Automatic labels", systemImage: "clock.arrow.circlepath")
            }
            if center.inbox.autoEnabled == true && center.inbox.enabled.isDisjoint(with: [.calendar, .reminder]) {
                Text("Enable Calendar or Reminders to provide call times.").font(.footnote).foregroundStyle(.orange)
            }
        } footer: {
            Text("Show “Likely” labels without review for timed incoming calls with one number confirmed by another source or two prior approvals on separate days. The window opens one hour before and closes two hours after, at most four hours from the start. iOS can delay updates. Turning this off removes automatic labels on refresh.")
        }
    }

    private func switchRow(_ source: CallSource) -> some View {
        VStack(alignment: .leading) {
            Toggle(isOn: Binding(get: { center.inbox.enabled.contains(source) },
                                 set: { on in Task { await center.set(source, on: on) } })) {
                Label(source.name, systemImage: source.icon)
            }
            .disabled(center.asking != nil)
            if center.failed.contains(source) {
                Text("Can’t read \(source.name). Check full access in Settings and try again.").font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    private func instructions(mail: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(mail ? "Connect Apple Mail" : "Connect Messages").font(.headline)
            Text(mail
                ? "1. In Shortcuts, create an Email automation for a trusted sender or account."
                : "1. In Shortcuts, create a Message automation for selected senders or keywords.")
            Text(mail
                ? "2. Add Suggest Calls from Mail. Set Email content to Shortcut Input → Content. Expand the action and pass Subject from the same input to help match names."
                : "2. Add Suggest Calls from Text. Set Text to the incoming message content. You can also pass selected text from a share sheet shortcut.")
            Text("3. Choose Run Immediately for automatic checks. Open Expected Calls to review matches.")
        }.font(.subheadline).padding(.vertical, 4)
    }
}
