import SwiftUI

/// A server's public information: exactly what the web app's Server Information page shows an anonymous visitor -- its About,
/// Theme, Settings, Federation and CDN tabs, read-only, with that page's headings. It is what a server's "info" button shows when
/// the reader can't change that server's settings (no signed-in account there, or not an admin), under a note saying what would
/// let them. (`ServerInfoSummary` decides what is shown, so this stays in step with the web page.)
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
                ForEach(ServerInfoSummary.tabs, id: \.self) { tab in
                    let sections = summary.sections.filter { $0.tab == tab }
                    ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                        Section {
                            if let markdown = section.markdown {
                                self.markdown(markdown)
                            } else if let mediaId = section.imageMediaId {
                                MediaIdImage(host: host, mediaId: mediaId, size: "medium", contentMode: .fit)
                                    .frame(maxWidth: 160, maxHeight: 160)
                                    .frame(maxWidth: .infinity)
                                    .accessibilityLabel("Server image")
                            } else {
                                ForEach(Array(section.rows.enumerated()), id: \.offset) { _, row in rowView(row) }
                            }
                        } header: {
                            // Each tab's first section carries the tab's name above its own heading.
                            VStack(alignment: .leading, spacing: 4) {
                                if index == 0 { Text(tab).font(.title3.bold()).foregroundStyle(.primary).textCase(nil) }
                                if !section.title.isEmpty { Text(section.title) }
                            }
                        }
                    }
                }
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
            let admins = try? await data.serverAdminNames()
            summary = ServerInfoSummary(configuration: configuration, host: host, version: version, admins: admins)
        } catch {
            if summary == nil { failure = WriteFailure.message(for: error) }
        }
    }
}
