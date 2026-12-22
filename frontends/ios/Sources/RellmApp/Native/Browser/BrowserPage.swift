import SwiftUI
import UIKit
import WebKit

/// The in-app browser's page, after the last navigation tab: a row of its tabs where other pages have their title (with the same
/// Messages, Starred and Create buttons), back / forward / address below it, and the selected tab's web view.
struct BrowserPage: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var preferences: UserPreferences
    /// How much of the page's bottom the navigation bar (or the home indicator) and the mini player cover.
    let bottomInset: CGFloat
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            BrowserTopBar(model: model, preferences: preferences)
            ZStack {
                if model.session.selected.url == nil, !model.hasPage(model.session.selectedId) {
                    BrowserStartPage()
                } else {
                    BrowserWebView(model: model, tabId: model.session.selectedId)
                        // A web page keeps its own sideways drags (maps, carousels, its own back swipe): the swipe back to
                        // the other tabs starts on the bars.
                        .blocksTabSwipe()
                    if let error = model.selectedState.error {
                        VStack(spacing: 8) {
                            Text("Couldn't open this page").font(.headline)
                            Text(error).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button(model.canResend ? "Try Again" : "Back to the Page") { model.reloadOrStop() }.buttonStyle(.bordered)
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(theme.background)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, bottomInset)
        }
        .background(theme.background.ignoresSafeArea())
        .onAppear { model.keepsHistory = { [weak preferences] in preferences?.keepsClosedTabHistory ?? false } }
    }
}

private struct BrowserStartPage: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "globe").font(.system(size: 40)).foregroundStyle(.secondary)
            Text("Enter an address or search above.").font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Holds whichever tab's web view is selected (the views themselves live in the model).
private struct BrowserWebView: UIViewRepresentable {
    let model: BrowserModel
    let tabId: String

    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ container: UIView, context: Context) {
        let web = model.webView(for: tabId)
        guard web.superview !== container else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        web.frame = container.bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(web)
    }
}

private struct BrowserTopBar: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var preferences: UserPreferences
    @EnvironmentObject private var session: NativeSession
    @EnvironmentObject private var sidebar: SidebarState
    @Environment(\.appTheme) private var theme
    /// What the reader is typing; nil while the field just shows the page's address.
    @State private var draft: String?
    @FocusState private var editing: Bool
    @State private var showsHistory = false

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 2) {
                if sidebar.isAvailable && !sidebar.isExpanded {
                    button("sidebar.left", "Show Sidebar") { withAnimation(Motion.smooth) { sidebar.isExpanded = true } }
                }
                tabRow
                button("plus.square.on.square", "New Tab") {
                    withAnimation(Motion.smooth) { model.newTab() }
                    editing = true
                }
                if sidebar.isAvailable && !sidebar.isExpanded {
                    Button { withAnimation(Motion.panel) { session.accountsOpen.toggle() } } label: {
                        AccountsMenuIcon(signedIn: session.isLoggedIn, symbolSize: 19, avatarSize: 22, singleSize: 30, maxShown: 3)
                            .foregroundStyle(theme.onBar)
                            .frame(minWidth: TopBarMetrics.buttonSize, minHeight: TopBarMetrics.buttonSize)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(session.isLoggedIn ? "Accounts" : "Login")
                }
                TopBarActionButtons()
            }
            .padding(.horizontal, 10)
            .frame(height: TopBarMetrics.height)
            .statusBarRoom()
            addressRow
                .padding(.horizontal, 10)
        }
        .padding(.bottom, TopBarMetrics.fade)
        .background(TopBarBackdrop())
        .tint(theme.onBar)
        .sheet(isPresented: $showsHistory) { BrowserHistorySheet(model: model) }
        // Another tab's address replaces whatever was being typed.
        .onChange(of: model.session.selectedId) { _, _ in draft = nil }
    }

    private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { BarGlyph(systemName: symbol) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }

    // MARK: Tabs

    private var tabRow: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(model.session.tabs) { tab in
                        chip(tab)
                            .id(tab.id)
                            .transition(.reorderItem)
                    }
                }
                .animation(Motion.smooth, value: model.session.tabs.map(\.id))
            }
            .onChange(of: model.session.selectedId, initial: true) { _, id in
                withAnimation(Motion.smooth) { reader.scrollTo(id) }
            }
        }
    }

    private func chip(_ tab: BrowserTab) -> some View {
        let selected = tab.id == model.session.selectedId
        return HStack(spacing: 2) {
            Button {
                editing = false
                model.select(tab.id)
            } label: {
                Text(tab.label)
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
                    .frame(maxWidth: 130)
                    .frame(height: 32)
                    .padding(.leading, 10)
                    .padding(.trailing, selected ? 0 : 10)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            if selected {
                Button { close(tab.id) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 28, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Tab")
            }
        }
        .foregroundStyle(theme.onBar)
        .background(theme.onBar.opacity(selected ? 0.18 : 0.07), in: Capsule())
        .contextMenu {
            Button { close(tab.id) } label: { Label("Close Tab", systemImage: "xmark") }
            Button { model.move(tab.id, by: -1) } label: { Label("Move Left", systemImage: "arrow.left") }
            Button { model.move(tab.id, by: 1) } label: { Label("Move Right", systemImage: "arrow.right") }
            if let url = tab.url.flatMap(URL.init(string:)) {
                Button { Browser.open(url) } label: { Label("Open in System Browser", systemImage: "safari") }
                ShareLink(item: url)
            }
        }
        .draggable(tab.id)
        .dropDestination(for: String.self) { items, _ in
            guard let dragged = items.first else { return false }
            withAnimation(Motion.smooth) { model.move(dragged, onto: tab.id) }
            return true
        }
    }

    private func close(_ id: String) {
        withAnimation(Motion.smooth) { model.close(id, keepsHistory: preferences.keepsClosedTabHistory) }
    }

    // MARK: Address

    private var addressRow: some View {
        let state = model.selectedState
        return HStack(spacing: 2) {
            arrow(forward: false, enabled: state.canGoBack)
            arrow(forward: true, enabled: state.canGoForward)
            HStack(spacing: 4) {
                TextField(
                    "Search or enter address",
                    text: Binding(get: { draft ?? model.session.selected.url ?? "" }, set: { draft = $0 })
                )
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($editing)
                .onSubmit(go)
                .onChange(of: editing) { _, now in
                    if !now { draft = nil }
                }
                if editing {
                    Button { draft = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Clear Address")
                } else if model.session.selected.url != nil {
                    Button { model.reloadOrStop() } label: { Image(systemName: state.isLoading ? "xmark" : "arrow.clockwise") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(state.isLoading ? "Stop" : "Reload")
                }
            }
            .font(.subheadline)
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(theme.background, in: Capsule())
            .tint(theme.anchor)
            if preferences.keepsClosedTabHistory {
                button("clock.arrow.circlepath", "History") { showsHistory = true }
            }
        }
    }

    /// Back or forward: a tap goes one page, holding lists where it can go.
    private func arrow(forward: Bool, enabled: Bool) -> some View {
        Menu {
            ForEach(model.backForwardItems(forward: forward), id: \.self) { item in
                Button(item.title?.isEmpty == false ? item.title! : item.url.absoluteString) { model.go(to: item) }
            }
        } label: {
            BarGlyph(systemName: forward ? "chevron.forward" : "chevron.backward")
        } primaryAction: {
            if forward { model.goForward() } else { model.goBack() }
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(forward ? "Forward" : "Back")
    }

    private func go() {
        let address = BrowserAddress.url(for: draft ?? "")
        draft = nil
        if let address { model.load(address) }
    }
}

/// Where the browser's tabs, open and closed, have been (kept while "In-App Browser History of Closed Tabs" is on).
private struct BrowserHistorySheet: View {
    @ObservedObject var model: BrowserModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(model.session.recentHistory) { visit in
                Button {
                    model.load(visit.url)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(visit.label).font(.subheadline).lineLimit(2)
                        Text(visit.url).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
            }
            .overlay {
                if model.session.history.isEmpty { Text("No history yet.").foregroundStyle(.secondary) }
            }
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear", role: .destructive) { model.clearHistory() }
                        .disabled(model.session.history.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
