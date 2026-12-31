import SwiftUI

/// The posts of a feed, as rows in a lazy stack the caller puts in its own scroll view (so Home and profiles can put
/// a header above it).
struct PostsFeedContent: View {
    @ObservedObject var model: PostsModel
    var showControls = true
    /// Whether the feed shows its own Countabilibar (Home has one of its own over everything it shows).
    var showsBar = true
    /// Whether the feed has a search box of its own (Home has one over everything it shows).
    var showsSearch = true
    @Environment(\.appTheme) private var theme
    @State private var arrivals = Arrivals()

    var body: some View {
        let _ = arrivals.note(model.visible.map(\.id))
        LazyVStack(alignment: .leading, spacing: 12) {
            if showControls {
                if showsSearch {
                    PageSearchField(text: Binding(get: { model.searchText }, set: { model.setSearch($0) }), prompt: "Search posts")
                }
                // A search or a cutoff decides the order itself, so the sort is only offered without them.
                HStack(spacing: 10) {
                    FeedModePicker(mode: model.mode, followingAvailable: model.followingAvailable) { model.setMode($0) }
                        .disabled(!model.sortApplies)
                        .opacity(model.sortApplies ? 1 : 0.45)
                    if let target = model.exportTarget { PostsExportButton(target: target) }
                }
                CutoffRow(title: "Posts Before", date: model.before) { model.setBefore($0) }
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
                    .arriving(arrivals, post.id)
            }
            footer
        }
        // As the web app's feed: when sources land and the merged order changes (a faster server's posts slotting in among a
        // slower one's), or the sort is switched, posts slide to their new places and new ones open between them.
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
                model.isSearching ? "No matches" : (model.mode == .following ? "Nothing from people you follow yet" : "No posts"),
                systemImage: model.isSearching ? "magnifyingglass" : "text.bubble",
                description: Text(
                    model.isSearching ? "Try another search." : (model.sources.isEmpty ? "Sign in or add an account to see posts." : "Pull down to refresh.")))
        } else if !model.hasMore {
            Text("You're all caught up").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding()
        }
    }
}

/// The Posts tab's Countabilibar, as it stands in the top bar (it observes the model itself: the page does not).
struct PostsBarAccessory: View {
    @ObservedObject var model: PostsModel

    var body: some View {
        CountabilibarView(
            chips: model.chips, hasHidden: model.bar.hasHidden,
            toggleSource: { model.toggle(source: $0) }, toggleAuthor: { model.toggle(author: $0) },
            showAll: { model.showAll() }, failures: model.failures, inset: CountabilibarView.inBar)
    }
}

/// The Posts tab.
struct PostsPage: View {
    @EnvironmentObject private var session: NativeSession
    @StateObject private var holder = ModelHolder()
    @EnvironmentObject private var app: AppModel
    @Environment(\.barInset) private var barInset

    var body: some View {
        let model = holder.model(session: session, mode: app.branding.defaultFeedMode)
        ScrollView {
            PostsFeedContent(model: model, showsBar: false)
                .padding(.top, 8)
        }
        .reportsScroll()
        // The Countabilibar is part of the top bar.
        .topBarAccessory(id: "posts") { PostsBarAccessory(model: model) }
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .refreshable { await model.refresh() }
        .onChange(of: session.book.feedContext) { _, _ in
            model.accountsChanged()
        }
        .onChange(of: session.contentRevision) { _, _ in model.reload() }
        // The server says how its feed starts (the cached copy first, then the live one).
        .onChange(of: app.branding.defaultFeedMode) { _, mode in model.applyServerDefault(mode) }
    }

    /// Creates the page's model once the session is at hand (a `@StateObject` can't read the environment in its initializer).
    @MainActor
    final class ModelHolder: ObservableObject {
        private var created: PostsModel?
        func model(session: NativeSession, mode: FeedMode) -> PostsModel {
            if let created { return created }
            let model = PostsModel(session: session, mode: mode, followsDefaultFeed: true)
            created = model
            return model
        }
    }
}
