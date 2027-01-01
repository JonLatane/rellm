import SwiftUI

/// The panics and errors a server recorded, for an admin: the counterpart of the web app's Status tab (`ServerStatusTab.elm`).
struct ServerStatusPage: View {
    @ObservedObject var model: ServerSettingsModel
    @State private var listing: ServerFailuresListing?
    @State private var error: String?
    @Environment(\.barInset) private var barInset

    var body: some View {
        List {
            if let error {
                Section {
                    ErrorLine(message: error)
                    Button("Try Again") { Task { await load() } }
                }
            }
            if let listing {
                Section {
                    if listing.failures.isEmpty { Text("No panics or errors.") }
                    ForEach(listing.failures) { ServerFailureRow(failure: $0) }
                } header: {
                    Text("Panics and errors this server recorded in the last 30 days.").textCase(nil)
                } footer: {
                    if listing.hasMore { Text("Only the latest \(listing.failures.count) are shown.") }
                }
            } else if error == nil {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .barTitle("Status")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            listing = try await model.serverFailures()
            error = nil
        } catch {
            guard !Task.isCancelled else { return }
            self.error = WriteFailure.message(for: error)
        }
    }
}

private struct ServerFailureRow: View {
    let failure: ServerFailureItem

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(failure.kindLabel).bold().foregroundStyle(failure.isPanic ? Color.red : Color.primary)
                Text(failure.title)
            }
            .font(.subheadline)
            Text(failure.message).font(.footnote.monospaced()).textSelection(.enabled)
            Text(details.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var details: [String] {
        var details = [failure.occurrencesLabel]
        if let last = failure.lastAt { details.append("Last: \(last.formatted(date: .abbreviated, time: .shortened))") }
        if failure.occurrences > 1, let first = failure.firstAt {
            details.append("First: \(first.formatted(date: .abbreviated, time: .shortened))")
        }
        if !failure.location.isEmpty { details.append(failure.location) }
        if !failure.serverVersion.isEmpty { details.append("v\(failure.serverVersion)") }
        return details
    }
}
