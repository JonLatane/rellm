import SwiftUI

/// The People tab: everyone on a server, searchable, a page at a time. Tapping a person opens their profile.
struct UsersPage: View {
    @EnvironmentObject private var session: NativeSession
    @StateObject private var holder = Holder()
    @Environment(\.barInset) private var barInset
    @Environment(\.appTheme) private var theme

    var body: some View {
        let model = holder.model(session: session)
        UsersList(model: model, context: model.context)
            .contentMargins(.bottom, barInset, for: .scrollContent)
            .contentMargins(.bottom, barInset, for: .scrollIndicators)
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: UsersModel?
        func model(session: NativeSession) -> UsersModel {
            if let created { return created }
            let model = UsersModel(session: session)
            created = model
            return model
        }
    }
}

private struct UsersList: View {
    @ObservedObject var model: UsersModel
    /// The servers in use and who the reader is on each (see `UsersModel.context`).
    let context: [String]
    @Environment(\.appTheme) private var theme

    var body: some View {
        List {
            PageSearchField(text: $model.search, prompt: "Search people")
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 4, trailing: 12))
            // How many people each server has (not per person: each row already is one).
            if !model.chips.isEmpty || !model.failedHosts.isEmpty {
                CountabilibarView(
                    chips: model.chips, hasHidden: model.bar.hasHidden,
                    toggleSource: { source in Task { await model.toggle(source: source) } }, toggleAuthor: { _ in },
                    showAll: { Task { await model.showAll() } },
                    failures: model.failedHosts.map { (FeedSource(kind: .rellm, host: $0), "Couldn't load") },
                    noun: "people", showsAuthors: false)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
            }
            ForEach(model.users, id: \.listID) { user in
                Group {
                    if let url = user.author.profile?.url {
                        Link(destination: url) { UserRow(user: user) }
                            .buttonStyle(.plain)
                            .task { await model.loadMoreIfNeeded(after: user) }
                    } else {
                        UserRow(user: user)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
            }
            if model.isLoading {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            } else if model.failed {
                Button("Couldn't load people. Try again.") { Task { await model.reload() } }
            } else if model.users.isEmpty {
                ContentUnavailableView(model.search.isEmpty ? "No people" : "No matches", systemImage: "person.2")
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .reportsScroll()
        // The list follows the field 311 ms after typing stops (a cleared field at once), as the web app's.
        .task(id: model.search) {
            guard model.search != model.loadedSearch else { return }
            if !model.search.trimmingCharacters(in: .whitespaces).isEmpty { try? await Task.sleep(for: .milliseconds(311)) }
            // (Not awaited here: a keystroke cancels this task, and a cancelled request would leave the list empty or failed
            // for text the model already counts as loaded. The model drops a superseded reload by itself.)
            if !Task.isCancelled { Task { await model.reload() } }
        }
        // A server switched off or on in the Accounts panel leaves or joins the list; signing in or out on one reloads its people.
        .onChange(of: context) { _, _ in Task { await model.contextChanged() } }
        .task { if model.users.isEmpty && !model.isLoading { await model.reload() } }
        .refreshable { await model.reload() }
    }
}

struct UserRow: View {
    let user: FeedUser

    var body: some View {
        // A person's card is in the colors of their server (`Components.Users`: `border-color-primary-anchor-50` +
        // `background-color-primary-5` under the server's own class).
        SourceStyled(source: user.author.source) { style in card(style) }
    }

    private func card(_ style: SourceStyle) -> some View {
        HStack(alignment: .top, spacing: 12) {
            AvatarView(url: user.author.avatarURL, name: user.author.name, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(user.author.name).font(.headline).lineLimit(1)
                Text(user.author.handle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                if !user.bio.isEmpty {
                    Text(user.bio).font(.subheadline).lineLimit(2).foregroundStyle(.primary.opacity(0.8))
                }
            }
            Spacer(minLength: 0)
            if user.following == true {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(style.anchor).accessibilityLabel("Following")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sourceCard(style, radius: 14)
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}
