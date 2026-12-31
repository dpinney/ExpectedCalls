import MapKit
import SwiftUI

struct BusinessLookup: View {
    @State private var name: String
    @State private var area = ""
    @State private var current: MKLocalSearch?
    @State private var listings: [BusinessListing] = []
    @State private var message: String?
    @FocusState private var focused: Field?
    private enum Field { case name, area }
    private let select: (Int64, String) -> Void

    init(initialName: String, select: @escaping (Int64, String) -> Void) {
        _name = State(initialValue: initialName)
        self.select = select
    }

    private var query: String? { BusinessQuery.preview(name: name, area: area) }

    var body: some View {
        Form {
            Section {
                TextField("Business name", text: $name)
                    .focused($focused, equals: .name).submitLabel(.next)
                    .onSubmit { focused = .area }
                TextField("Town, neighborhood or ZIP code", text: $area)
                    .focused($focused, equals: .area).submitLabel(.done)
                    .onSubmit { focused = nil }
                if let query {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Search text sent to Apple Maps").font(.caption).foregroundStyle(.secondary)
                        Text(verbatim: query).fixedSize(horizontal: false, vertical: true)
                    }
                } else if !name.isEmpty && !area.isEmpty {
                    Text("Enter a name and area, each on one line and up to 80 characters.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if current != nil {
                    HStack {
                        ProgressView("Searching Apple Maps…")
                        Spacer()
                        Button("Cancel", role: .cancel, action: reset).buttonStyle(.borderless)
                    }
                } else {
                    Button("Search Apple Maps", systemImage: "magnifyingglass", action: search)
                        .disabled(query == nil)
                }
            } header: { Text("Find a business") }
              footer: {
                Text("Review both fields before you tap Search. Only then does the app send the search text to Apple Maps. It doesn’t request your location or attach notes.")
            }
            .autocorrectionDisabled()
            .textInputAutocapitalization(.words)

            if let message {
                Section { Text(message).foregroundStyle(.secondary) }
            }
            if !listings.isEmpty {
                Section {
                    ForEach(listings) { item in
                        Button { select(item.number, item.name) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.name).font(.headline)
                                    Text(item.address.isEmpty ? "Address unavailable" : item.address)
                                        .font(.subheadline).foregroundStyle(.secondary)
                                    Text(Intake.formatted(item.number)).monospacedDigit()
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                            }.contentShape(Rectangle()).padding(.vertical, 4)
                        }.buttonStyle(.plain).accessibilityHint("Review this number and label")
                    }
                } header: { Text("Apple Maps results") }
                  footer: {
                    Text("Check the branch before you choose a number. Several branches can share one line. Calls may come from a different number. You can edit the label before saving.")
                }
            }
        }
        .navigationTitle("Business lookup")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: name) { reset() }
        .onChange(of: area) { reset() }
        .onDisappear { reset() }
        .privacySensitive()
    }

    private func reset() {
        let old = current
        current = nil
        old?.cancel()
        listings = []
        message = nil
    }

    private func search() {
        guard let query, current == nil else { return }
        focused = nil
        reset()
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = .pointOfInterest
        let operation = MKLocalSearch(request: request)
        current = operation
        operation.start { [weak operation] response, error in
            // Cancellation may race with the previous search's completion.
            guard let operation, current === operation, self.query == query else { return }
            current = nil
            let noMatch = "No matching businesses. Try a shorter name or include the state."
            guard let response else {
                message = (error as? MKError)?.code == .placemarkNotFound
                    ? noMatch : "Apple Maps couldn’t finish the search. Check your connection and try again."
                return
            }
            listings = BusinessListing.unique(response.mapItems.compactMap { item in
                if #available(iOS 26.0, *) {
                    return BusinessListing(name: item.name, address: item.address?.fullAddress,
                        phone: item.phoneNumber, country: item.addressRepresentations?.region?.identifier)
                } else {
                    return BusinessListing(name: item.name, address: item.placemark.title,
                        phone: item.phoneNumber, country: item.placemark.isoCountryCode)
                }
            })
            if listings.isEmpty {
                message = response.mapItems.isEmpty ? noMatch :
                    "No listings with a usable +1 phone number. Try another branch or enter a number manually."
            }
        }
    }
}
