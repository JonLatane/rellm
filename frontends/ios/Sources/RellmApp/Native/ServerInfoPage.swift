import SwiftUI

/// A server's public information -- everything anyone may read about it, in the order a person connecting to it wants it: its
/// version, its CDN (frontend/backend hosts), its navigation tabs, its public keys and app IDs, then the settings the web app's
/// Server Information page shows an anonymous visitor (features, search, default permissions, federation, theme) and the server's
/// own words (description, privacy and media policies). It is what a server's "info" button shows when the reader can't change that
/// server's settings (no signed-in account there, or not an admin), under a note saying what would let them.
struct ServerInfoView: View {
    let host: String
    /// Why there are no settings here, shown above the information.
    let note: String
    @EnvironmentObject private var session: NativeSession
    @Environment(\.barInset) private var barInset
    @State private var summary: ServerInfoSummary?
    @State private var failure: String?

    var body: some View {
        List {
            Section {
                Label(note, systemImage: "lock").font(.footnote).foregroundStyle(.secondary)
            }
            if let summary {
                ForEach(summary.sections) { section in
                    Section {
                        ForEach(Array(section.rows.enumerated()), id: \.offset) { _, row in rowView(row) }
                    } header: {
                        Text(section.title)
                    } footer: {
                        if let footer = section.footer { Text(footer) }
                    }
                    // The server's own description follows its name and version; its policies come last.
                    if section.id == "server", let description = summary.description {
                        Section("Description") { markdown(description) }
                    }
                }
                if let policy = summary.privacyPolicy { Section("Privacy policy") { markdown(policy) } }
                if let policy = summary.mediaPolicy { Section("Media policy") { markdown(policy) } }
            } else if let failure {
                Section {
                    ErrorLine(message: failure)
                    Button("Try Again") { Task { await load() } }
                }
            } else {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
            if let url = URL(string: "https://\(host)/") {
                Section { Link(destination: url) { Label("Open \(host) in browser", systemImage: "safari") } }
            }
        }
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .task { await load() }
    }

    private func markdown(_ text: String) -> some View {
        RichBlocksView(blocks: MarkdownParser(base: URL(string: "https://\(host)/")).parse(text).withoutImages)
    }

    private func rowView(_ row: ServerInfoSummary.Row) -> some View {
        HStack(alignment: .firstTextBaseline) {
            if row.value.isEmpty {
                Text(row.label)
            } else {
                Text(row.label).foregroundStyle(.secondary)
                Spacer(minLength: 12)
                Text(row.value)
                    .font(row.isCode ? .system(.footnote, design: .monospaced) : .body)
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        guard let data = session.dataSource(host: host, anonymous: true) else { return }
        failure = nil
        do {
            let configuration = try await data.serverConfiguration()
            // The version and the admins are best-effort: a server that doesn't answer them still shows its settings.
            let version = try? await data.serviceVersion()
            let admins = (try? await data.serverAdminNames()) ?? []
            summary = ServerInfoSummary(configuration: configuration, host: host, version: version, admins: admins)
        } catch {
            if summary == nil { failure = WriteFailure.message(for: error) }
        }
    }
}
