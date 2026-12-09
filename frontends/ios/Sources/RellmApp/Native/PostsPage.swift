import SwiftUI

/// The posts of a feed, as rows in a lazy stack the caller puts in its own scroll view (so Home and profiles can put
/// a header above it).
struct PostsFeedContent: View {
    @ObservedObject var model: PostsModel
    var showControls = true
    /// Whether the feed shows its own Countabilibar (Home has one of its own over everything it shows).
    var showsBar = true
    @Environment(\.appTheme) private var theme

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            if showControls {
                FeedModePicker(mode: model.mode, followingAvailable: model.followingAvailable) { model.setMode($0) }
                if showsBar {
                    CountabilibarView(
                        chips: model.chips, hasHidden: model.bar.hasHidden,
                        toggleSource: { model.toggle(source: $0) }, toggleAuthor: { model.toggle(author: $0) },
                        showAll: { model.showAll() }, failures: model.failures)
                }
            }
            ForEach(model.visible) { post in
                PostCard(post: post)
                    .onAppear { model.onAppear(of: post) }
                    .transition(.opacity)
            }
            footer
        }
        // As the web app's feed: when sources land and the merged order changes (a faster server's posts slotting in among a
        // slower one's), or the sort is switched, posts slide to their new places and new ones fade in.
        .animatedReorder(model.visible.map(\.id))
        .padding(.horizontal, 12)
        .task { model.startIfNeeded() }
    }

    @ViewBuilder
    private var footer: some View {
        if model.isLoading || !model.hasLoaded {
            ProgressView().frame(maxWidth: .infinity).padding()
        } else if model.visible.isEmpty {
            ContentUnavailableView(
                model.mode == .following ? "Nothing from people you follow yet" : "No posts",
                systemImage: "text.bubble",
                description: Text(model.sources.isEmpty ? "Sign in or add an account to see posts." : "Pull down to refresh."))
        } else if !model.hasMore {
            Text("You're all caught up").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding()
        }
    }
}

/// The Posts tab.
struct PostsPage: View {
    @EnvironmentObject private var session: NativeSession
    @StateObject private var holder = ModelHolder()
    @Environment(\.barInset) private var barInset

    var body: some View {
        let model = holder.model(session: session)
        ScrollView {
            PostsFeedContent(model: model)
                .padding(.top, 8)
        }
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .refreshable { await model.refresh() }
        .onChange(of: session.book.feedContext) { _, _ in
            model.reload()
        }
        .onChange(of: session.contentRevision) { _, _ in model.reload() }
    }

    /// Creates the page's model once the session is at hand (a `@StateObject` can't read the environment in its initializer).
    @MainActor
    final class ModelHolder: ObservableObject {
        private var created: PostsModel?
        func model(session: NativeSession) -> PostsModel {
            if let created { return created }
            let model = PostsModel(session: session)
            created = model
            return model
        }
    }
}
