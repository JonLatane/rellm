import SwiftUI

/// A server's public information -- what anyone may read about it: its name, description and policies. It is what a server's
/// "info" button shows when the reader can't change that server's settings (no signed-in account there, or not an admin), under a
/// note saying what would let them.
struct ServerInfoView: View {
    let host: String
    /// Why there are no settings here, shown above the information.
    let note: String
    @EnvironmentObject private var session: NativeSession
    @Environment(\.barInset) private var barInset
    @State private var info: Rellm_ServerInfo?
    @State private var failure: String?

    var body: some View {
        List {
            Section {
                Label(note, systemImage: "lock").font(.footnote).foregroundStyle(.secondary)
            }
            if let info {
                Section("About") {
                    row("Name", info.hasName ? info.name : host)
                    if info.hasShortName, !info.shortName.isEmpty { row("Short name", info.shortName) }
                    row("Server", host)
                }
                if info.hasDescription_p, !info.description_p.isEmpty {
                    Section("Description") { RichBlocksView(blocks: MarkdownParser(base: URL(string: "https://\(host)/")).parse(info.description_p).withoutImages) }
                }
                if !info.privacyPolicy.isEmpty { Section("Privacy policy") { RichBlocksView(blocks: MarkdownParser(base: URL(string: "https://\(host)/")).parse(info.privacyPolicy).withoutImages) } }
                if !info.mediaPolicy.isEmpty { Section("Media policy") { RichBlocksView(blocks: MarkdownParser(base: URL(string: "https://\(host)/")).parse(info.mediaPolicy).withoutImages) } }
            } else if let failure {
                Section { ErrorLine(message: failure) }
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

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
    }

    private func load() async {
        guard let data = session.dataSource(host: host, anonymous: true) else { return }
        do {
            info = try await data.serverConfiguration().serverInfo
            failure = nil
        } catch {
            failure = WriteFailure.message(for: error)
        }
    }
}
