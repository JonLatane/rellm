import SwiftUI

/// The posts the reader has starred (newest star first), fetched from their servers as they are shown.
@MainActor
final class StarredModel: ObservableObject {
    @Published private(set) var posts: [String: FeedPost] = [:]
    @Published private(set) var missing: Set<String> = []
    @Published private(set) var loading = false
    private let session: NativeSession

    init(session: NativeSession) { self.session = session }

    nonisolated static func key(_ entry: StarredPosts.Entry) -> String { "\(entry.host)/\(entry.postId)" }

    /// Fetches the starred posts not shown yet; `refreshAll` (pull to refresh) asks for every one again, so an edited post
    /// updates and one that was deleted or is no longer visible says so.
    func load(refreshAll: Bool = false) async {
        let entries = session.starred.entries.filter { refreshAll || posts[Self.key($0)] == nil }
        guard !entries.isEmpty else { return }
        loading = true
        defer { loading = false }
        let session = self.session
        await withTaskGroup(of: (String, FeedPost?, Bool).self) { group in
            for entry in entries {
                group.addTask {
                    guard let data = await session.dataSource(host: entry.host) else { return (Self.key(entry), nil, true) }
                    do {
                        let post = try await data.post(id: entry.postId)
                        return (Self.key(entry), post, post == nil)
                    } catch {
                        // A server that didn't answer isn't a post that is gone: it is left to try again.
                        return (Self.key(entry), nil, false)
                    }
                }
            }
            for await (key, post, gone) in group {
                if let post {
                    posts[key] = post
                    missing.remove(key)
                }
                if gone {
                    posts[key] = nil
                    missing.insert(key)
                }
            }
        }
    }
}

struct StarredPage: View {
    @EnvironmentObject private var session: NativeSession
    @StateObject private var holder = Holder()
    @Environment(\.barInset) private var barInset

    var body: some View {
        let model = holder.model(session: session)
        let entries = session.starred.entries
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if entries.isEmpty {
                    ContentUnavailableView("Nothing starred yet", systemImage: "star", description: Text("Tap the star on a post to keep it here. Stars are kept on this device."))
                }
                ForEach(entries, id: \.self) { entry in
                    let key = StarredModel.key(entry)
                    if let post = model.posts[key] {
                        PostCard(post: post)
                    } else if model.missing.contains(key) {
                        HStack {
                            Label("This post isn't available any more", systemImage: "questionmark.folder").foregroundStyle(.secondary)
                            Spacer()
                            Button("Remove") { Task { _ = await session.toggleStar(host: entry.host, postId: entry.postId) } }
                        }
                        .padding(14)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    }
                }
            }
            .padding(12)
        }
        .reportsScroll()
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .barTitle("Starred")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .refreshable { await model.load(refreshAll: true) }
        .onChange(of: session.starred) { _, _ in Task { await model.load() } }
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: StarredModel?
        func model(session: NativeSession) -> StarredModel {
            if let created { return created }
            let model = StarredModel(session: session)
            created = model
            return model
        }
    }
}
