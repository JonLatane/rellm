import SwiftProtobuf
import SwiftUI

// Server settings for an admin: the web app's Server Information page tabs (About, Theme, Settings, Sign-in &
// contact, Market, Federation, CDN, Cluster) as native forms -- everything except the custom CSS. Every save reads the
// configuration afresh and writes back only the part that was edited (`RellmDataSource.configureServer`).

@MainActor
final class ServerSettingsModel: ObservableObject {
    @Published private(set) var configuration: Rellm_ServerConfiguration?
    /// Whether the lookup said this account is an admin (false until it answers, and if it fails: the editor never opens on a guess).
    @Published private(set) var isAdmin = false
    @Published private(set) var loadFailed = false
    @Published private(set) var saving = false
    @Published var error: String?
    @Published var notice: String?
    let account: RellmAccount
    private let session: NativeSession
    private let app: AppModel

    init(session: NativeSession, app: AppModel, account: RellmAccount) {
        self.session = session
        self.app = app
        self.account = account
    }

    private var data: RellmDataSource? { session.dataSource(host: account.host, account: account.id) }

    var current: Rellm_ServerConfiguration { configuration ?? Rellm_ServerConfiguration() }

    func load() async {
        guard let data else { return }
        isAdmin = await session.viewer(host: account.host, refresh: true)?.isAdmin ?? false
        do {
            configuration = try await data.serverConfiguration()
            loadFailed = false
        } catch {
            loadFailed = configuration == nil
            self.error = WriteFailure.message(for: error)
        }
    }

    func clearMessages() {
        error = nil
        notice = nil
    }

    /// Saves one edit. True when the server accepted it.
    @discardableResult
    func save(_ edit: (inout Rellm_ServerConfiguration) -> Void) async -> Bool {
        guard let data, !saving else { return false }
        saving = true
        error = nil
        notice = nil
        defer { saving = false }
        do {
            configuration = try await data.configureServer(edit)
            notice = "Saved."
            if account.host == session.endpoint.host { await app.refreshNow() }
            return true
        } catch {
            self.error = WriteFailure.message(for: error)
            return false
        }
    }
}

extension ServerSettingsModel {
    func serverFailures() async throws -> ServerFailuresListing {
        guard let data else { throw AccountError.sessionEnded }
        return try await data.serverFailures()
    }

    /// Lists the apps the server's App Store Connect key can see (no `bundleId`), or connects the server to one, which changes its
    /// configuration: that is read again, so nothing saved from this page afterwards undoes it.
    func setUpAppStore(bundleId: String, replacing: Bool) async throws -> Rellm_SetUpAppStoreResponse {
        guard let data else { throw AccountError.sessionEnded }
        let response = try await data.setUpAppStore(bundleId: bundleId, replacingNotificationURL: replacing)
        if !bundleId.isEmpty { await load() }
        return response
    }
}

struct ServerSettingsPage: View {
    let host: String
    @EnvironmentObject private var session: NativeSession
    @EnvironmentObject private var app: AppModel
    @StateObject private var holder = Holder()
    /// The signed-in account on this server that is an admin (the first one found), once the lookup has run.
    @State private var adminAccountId: String?
    @State private var lookedUp = false

    private var accountsHere: [RellmAccount] { session.rellmAccounts.filter { $0.host == host } }

    var body: some View {
        Group {
            if let account = accountsHere.first(where: { $0.id == adminAccountId }) {
                ServerSettingsHome(model: holder.model(session: session, app: app, account: account), host: host)
            } else if !lookedUp && !accountsHere.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).barTitle("Server Settings")
            } else {
                // (Any server's "info" button leads here: without an admin account on it there is only what everyone may read.)
                ServerInfoView(host: host, note: accountsHere.isEmpty
                               ? "Sign in as an admin of \(host) to change its settings."
                               : "Only admins can change \(host)'s settings.")
                    .barTitle("Server Info")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        // Which of the accounts on this server is an admin is asked again whenever the accounts here change.
        .task(id: accountsHere.map(\.id)) {
            lookedUp = false
            var found: String?
            for account in accountsHere {
                guard let data = session.dataSource(host: host, account: account.id) else { continue }
                if (try? await data.viewer())?.isAdmin == true { found = account.id; break }
            }
            adminAccountId = found
            lookedUp = true
        }
    }

    /// One model per account (a different admin account, or one whose session ended, never inherits the previous one's data source).
    @MainActor
    final class Holder: ObservableObject {
        private var created: ServerSettingsModel?
        func model(session: NativeSession, app: AppModel, account: RellmAccount) -> ServerSettingsModel {
            if let created, created.account.id == account.id { return created }
            let model = ServerSettingsModel(session: session, app: app, account: account)
            created = model
            return model
        }
    }
}

private struct ServerSettingsHome: View {
    @ObservedObject var model: ServerSettingsModel
    let host: String
    @Environment(\.barInset) private var barInset

    var body: some View {
        Group {
            if model.configuration == nil {
                if model.loadFailed {
                    ContentUnavailableView {
                        Label("Couldn't load the settings", systemImage: "exclamationmark.triangle")
                    } description: {
                        if let error = model.error { Text(error) }
                    } actions: {
                        Button("Try Again") { Task { await model.load() } }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if !model.isAdmin {
                ServerInfoView(host: host, note: "Only admins can change \(host)'s settings.")
            } else {
                list
            }
        }
        .barTitle(model.isAdmin || model.configuration == nil ? "Server Settings" : "Server Info")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
    }

    private var list: some View {
        List {
            Section {
                link("About", "text.alignleft") { AboutSettingsForm(model: model) }
                link("Theme and navigation", "paintpalette") { ThemeSettingsForm(model: model) }
            } footer: {
                Text("Custom CSS is only editable in the web app.")
            }
            Section("Features") {
                ForEach(FeatureKind.allCases) { kind in
                    link(kind.label, icon(kind)) { FeatureSettingsForm(model: model, kind: kind) }
                }
                link("Search", "magnifyingglass") { SearchSettingsForm(model: model) }
                link("Permissions", "checkmark.shield") { PermissionsSettingsForm(model: model) }
            }
            Section("Accounts") {
                link("Sign-in and contact", "person.badge.key") { SignInSettingsForm(model: model) }
                link("Market and payments", "cart") { MarketSettingsForm(model: model) }
            }
            Section("Network") {
                link("Federation", "point.3.connected.trianglepath.dotted") { FederationSettingsForm(model: model) }
                link("CDN", "network") { CdnSettingsForm(model: model) }
                link("Cluster", "server.rack") { ClusterSettingsForm(model: model) }
            }
            Section("Health") {
                link("Status", "stethoscope") { ServerStatusPage(model: model) }
            }
        }
        .contentMargins(.bottom, barInset, for: .scrollContent)
    }

    private func icon(_ kind: FeatureKind) -> String {
        switch kind {
        case .people: "person.2"
        case .groups: "person.3"
        case .posts: "text.bubble"
        case .events: "calendar"
        case .media: "photo.on.rectangle"
        }
    }

    private func link<Destination: View>(_ title: String, _ systemImage: String, @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink {
            destination().onAppear { model.clearMessages() }.modifier(SettingsErrors(model: model)).pageBar()
        } label: {
            Label(title, systemImage: systemImage)
        }
    }
}

// MARK: Shared pieces

/// What a save on a settings page was refused for (the forms share the model, so one report serves whichever part was saved).
private struct SettingsErrors: ViewModifier {
    @ObservedObject var model: ServerSettingsModel
    func body(content: Content) -> some View { content.reportsError(model.error) }
}

/// The Save button, and what the last save said.
private struct SettingsSaveSection: View {
    @ObservedObject var model: ServerSettingsModel
    let dirty: Bool
    let save: () async -> Void

    var body: some View {
        Section {
            if let notice = model.notice, !dirty { Label(notice, systemImage: "checkmark.circle").font(.footnote).foregroundStyle(.green) }
            Button {
                Task { await save() }
            } label: {
                BusyLabel(title: "Save", systemImage: "checkmark", busy: model.saving)
            }
            .disabled(!dirty || model.saving)
        }
    }
}

private extension Rellm_Visibility {
    static let settingChoices: [Rellm_Visibility] = [.private, .limited, .serverPublic, .globalPublic]
    var settingLabel: String { VisibilityChoice(self)?.label ?? "Unknown" }
}

private extension Rellm_Moderation {
    static let settingChoices: [Rellm_Moderation] = [.unmoderated, .pending]
}

private extension Rellm_DefaultPostsSort {
    var label: String {
        switch self {
        case .recent: "Recent"
        case .popular: "Popular"
        case .following: "Following"
        default: "Recent"
        }
    }
}

private extension Rellm_CalendarDisplayMode {
    static let choices: [Rellm_CalendarDisplayMode] = [.calendarDisplayDay, .calendarDisplayWeek, .calendarDisplayMonth]
    var label: String {
        switch self {
        case .calendarDisplayDay: "Day"
        case .calendarDisplayMonth: "Month"
        default: "Week"
        }
    }
}

// MARK: About

private struct AboutSettingsForm: View {
    @ObservedObject var model: ServerSettingsModel
    @State private var draft: ServerAboutDraft
    @State private var saved: ServerAboutDraft

    init(model: ServerSettingsModel) {
        self.model = model
        let initial = ServerAboutDraft(model.current)
        _draft = State(initialValue: initial)
        _saved = State(initialValue: initial)
    }

    var body: some View {
        Form {
            Section("Name") {
                TextField("Name", text: $draft.name)
                TextField("Short name", text: $draft.shortName)
            }
            Section {
                TextField("Description (Markdown)", text: $draft.description, axis: .vertical).lineLimit(3...12)
            } header: {
                Text("Description")
            } footer: {
                Text("Shown on the About tab and in link previews.")
            }
            Section("Privacy policy") {
                TextField("Privacy policy (Markdown)", text: $draft.privacyPolicy, axis: .vertical).lineLimit(3...12)
            }
            Section("Media policy") {
                TextField("Media policy (Markdown)", text: $draft.mediaPolicy, axis: .vertical).lineLimit(3...12)
            }
            Section {
                Toggle("Hide the Countabilibar", isOn: $draft.disableCountabilibar)
            }
            SettingsSaveSection(model: model, dirty: draft != saved) {
                let edit = draft
                if await model.save({ edit.apply(to: &$0) }) { saved = edit }
            }
        }
        .barTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Features

private struct FeatureSettingsForm: View {
    @ObservedObject var model: ServerSettingsModel
    let kind: FeatureKind
    @State private var draft: FeatureDraft
    @State private var saved: FeatureDraft
    @State private var userAllocation = ""
    @State private var userUnit: ByteUnit = .gigabytes
    @State private var serverAllocation = ""
    @State private var serverUnit: ByteUnit = .gigabytes

    init(model: ServerSettingsModel, kind: FeatureKind) {
        self.model = model
        self.kind = kind
        let initial = FeatureDraft(model.current, kind: kind)
        _draft = State(initialValue: initial)
        _saved = State(initialValue: initial)
        let user = ByteUnit.display(initial.defaultUserAllocationBytes)
        let server = ByteUnit.display(initial.serverAllocationBytes)
        _userAllocation = State(initialValue: user.text)
        _userUnit = State(initialValue: user.unit)
        _serverAllocation = State(initialValue: server.text)
        _serverUnit = State(initialValue: server.unit)
    }

    private var allocationsValid: Bool {
        kind != .media || (userUnit.bytes(forText: userAllocation) != nil && serverUnit.bytes(forText: serverAllocation) != nil)
    }

    private var effective: FeatureDraft {
        var value = draft
        if kind == .media {
            value.defaultUserAllocationBytes = userUnit.bytes(forText: userAllocation) ?? draft.defaultUserAllocationBytes
            value.serverAllocationBytes = serverUnit.bytes(forText: serverAllocation) ?? draft.serverAllocationBytes
        }
        return value
    }

    var body: some View {
        Form {
            Section {
                Toggle("Visible", isOn: $draft.visible)
            } footer: {
                Text("Hidden features are removed from navigation and refuse new content.")
            }
            Section("New content defaults") {
                Picker("Moderation", selection: $draft.defaultModeration) {
                    ForEach(Rellm_Moderation.settingChoices, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Visibility", selection: $draft.defaultVisibility) {
                    ForEach(Rellm_Visibility.settingChoices, id: \.self) { Text($0.settingLabel).tag($0) }
                }
            }
            if kind != .media {
                Section("Names") {
                    TextField("Singular (e.g. Post)", text: $draft.aliasSingular)
                    TextField("Plural (e.g. Posts)", text: $draft.aliasPlural)
                }
            }
            if kind == .posts || kind == .events {
                Section {
                    Toggle("Allow replies", isOn: $draft.enableReplies)
                }
            }
            if kind == .posts {
                Section("Posts page") {
                    Picker("Default sort", selection: $draft.defaultSort) {
                        ForEach([Rellm_DefaultPostsSort.recent, .popular, .following], id: \.self) { Text($0.label).tag($0) }
                    }
                }
                Section {
                    Toggle("Count stars without an account", isOn: $draft.anonymousStars)
                } footer: {
                    Text("Counts the stars of visitors who aren't signed in, on posts and events. Stars by accounts always count.")
                }
            }
            if kind == .events {
                Section("Calendar") {
                    TextField("Days of past events to load", text: $draft.calendarLookbackDays).keyboardType(.numberPad)
                    Picker("Default calendar view", selection: $draft.calendarDisplayMode) {
                        ForEach(Rellm_CalendarDisplayMode.choices, id: \.self) { Text($0.label).tag($0) }
                    }
                    Toggle("Show started or long events by default", isOn: $draft.showStartedOrLongEventsByDefault)
                }
            }
            if kind == .media { mediaSections }
            SettingsSaveSection(model: model, dirty: effective != saved && allocationsValid) {
                let edit = effective
                if await model.save({ edit.apply(to: &$0, kind: kind) }) { saved = edit }
            }
        }
        .barTitle(kind.label)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var mediaSections: some View {
        Section {
            allocationRow("Per user", text: $userAllocation, unit: $userUnit)
            allocationRow("Whole server", text: $serverAllocation, unit: $serverUnit)
            if !allocationsValid { ErrorLine(message: "Enter sizes as numbers.") }
        } header: {
            Text("Storage allowance")
        } footer: {
            let config = model.current.mediaSettings
            Text("The server is using \(Self.size(config.serverMediaUsageBytes)) of media and \(Self.size(config.serverObjectStorageUsageBytes)) of object storage.")
        }
        Section("Serving") {
            Toggle("Block anonymous cross-origin media access", isOn: $draft.blockCorsAnonymousMediaAccess)
            Toggle("Licensed media is visible to everyone", isOn: $draft.licensedMediaVisibleGlobally)
            Toggle("HLS streaming for video", isOn: $draft.hlsStreamingEnabled)
        }
        Section("Link previews") {
            Toggle("Don't generate link preview images", isOn: $draft.disableLinkPreviewImages)
            Toggle("Prefer a page's own preview image", isOn: $draft.preferMetadataForLinkPreviewImages)
        }
    }

    private func allocationRow(_ title: String, text: Binding<String>, unit: Binding<ByteUnit>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("0", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 90)
            Picker("Unit", selection: unit) {
                ForEach(ByteUnit.allCases) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden()
        }
    }

    private static func size(_ bytes: UInt64) -> String {
        let shown = ByteUnit.display(bytes)
        return "\(shown.text) \(shown.unit.rawValue)"
    }
}

private struct SearchSettingsForm: View {
    @ObservedObject var model: ServerSettingsModel
    @State private var enabled: Bool
    @State private var modelId: String
    @State private var saved: String

    init(model: ServerSettingsModel) {
        self.model = model
        let search = model.current.searchSettings
        _enabled = State(initialValue: search.semanticSearchEnabled)
        _modelId = State(initialValue: search.embeddingModel)
        _saved = State(initialValue: "\(search.semanticSearchEnabled)|\(search.embeddingModel)")
    }

    var body: some View {
        let search = model.current.searchSettings
        Form {
            Section {
                Toggle("Semantic search", isOn: $enabled)
                    .disabled(!search.embeddingServiceAvailable)
            } footer: {
                Text(search.embeddingServiceAvailable
                    ? "Finds posts and events by meaning, not just words."
                    : "This server has no embedding service running.")
            }
            if enabled, !search.modelChosenByCluster, !search.availableModels.isEmpty {
                Section("Embedding model") {
                    Picker("Model", selection: $modelId) {
                        ForEach(search.availableModels, id: \.id) { option in
                            VStack(alignment: .leading) {
                                Text(option.name)
                                Text("\(option.dimensions) dimensions · \(option.downloadMegabytes) MB download").font(.caption)
                            }
                            .tag(option.id)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
            SettingsSaveSection(model: model, dirty: "\(enabled)|\(modelId)" != saved) {
                let enabled = enabled, modelId = modelId
                let ok = await model.save {
                    $0.searchSettings.semanticSearchEnabled = enabled
                    if !modelId.isEmpty { $0.searchSettings.embeddingModel = modelId }
                }
                if ok { saved = "\(enabled)|\(modelId)" }
            }
        }
        .barTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Permissions

private struct PermissionsSettingsForm: View {
    @ObservedObject var model: ServerSettingsModel

    var body: some View {
        List {
            Section {
                ForEach(PermissionSet.allCases) { set in
                    NavigationLink(set.label) { PermissionListForm(model: model, set: set).pageBar() }
                }
            } footer: {
                Text("What each kind of visitor can do before an admin changes it for one person.")
            }
        }
        .barTitle("Permissions")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PermissionListForm: View {
    @ObservedObject var model: ServerSettingsModel
    let set: PermissionSet
    @State private var chosen: Set<Rellm_Permission>
    @State private var saved: Set<Rellm_Permission>

    init(model: ServerSettingsModel, set: PermissionSet) {
        self.model = model
        self.set = set
        let initial = Set(set.permissions(in: model.current))
        _chosen = State(initialValue: initial)
        _saved = State(initialValue: initial)
    }

    var body: some View {
        Form {
            Section {
                ForEach(Rellm_Permission.grantable, id: \.self) { permission in
                    Toggle(permission.label, isOn: Binding(
                        get: { chosen.contains(permission) },
                        set: { if $0 { chosen.insert(permission) } else { chosen.remove(permission) } }
                    ))
                }
            }
            SettingsSaveSection(model: model, dirty: chosen != saved) {
                // Keep the server's own order for what it already had, then add the rest.
                let existing = set.permissions(in: model.current).filter { chosen.contains($0) }
                let added = Rellm_Permission.grantable.filter { chosen.contains($0) && !existing.contains($0) }
                let list = existing + added
                if await model.save({ set.set(list, in: &$0) }) { saved = chosen }
            }
        }
        .barTitle(set.label)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Theme and navigation

private struct ThemeSettingsForm: View {
    @ObservedObject var model: ServerSettingsModel
    @State private var colors: [ServerColorField: Color] = [:]
    @State private var savedColors: [ServerColorField: UInt32] = [:]
    @State private var logoSlot: LogoSlot?
    @State private var navigation: NavigationDraft
    @State private var savedNavigation: NavigationDraft
    @State private var editingTab: NavigationTabDraft?

    init(model: ServerSettingsModel) {
        self.model = model
        let nav = NavigationDraft(model.current)
        _navigation = State(initialValue: nav)
        _savedNavigation = State(initialValue: nav)
        var initial: [ServerColorField: UInt32] = [:]
        var shown: [ServerColorField: Color] = [:]
        let serverColors = model.current.serverInfo.colors
        for field in ServerColorField.allCases {
            if let argb = field.argb(in: serverColors) {
                initial[field] = argb
                shown[field] = Color(argb: argb)
            }
        }
        _savedColors = State(initialValue: initial)
        _colors = State(initialValue: shown)
    }

    var body: some View {
        Form {
            colorSection
            logoSection
            navigationSections
        }
        .barTitle("Theme")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $logoSlot) { slot in
            MediaChooserSheet(account: model.account, choice: .logo, currentMediaId: slot.mediaId(in: model.current.serverInfo.logo)) { item in
                Task { await saveLogo(slot, item.mediaId) }
            }
        }
        .sheet(item: $editingTab) { tab in
            NavigationTabSheet(tab: tab, account: model.account) { updated in
                if let index = navigation.tabs.firstIndex(where: { $0.id == updated.id }) {
                    navigation.tabs[index] = updated
                } else {
                    navigation.tabs.append(updated)
                }
            }
        }
    }

    // Colors

    private var colorsDirty: Bool { currentArgb != savedColors }

    private var currentArgb: [ServerColorField: UInt32] {
        var result: [ServerColorField: UInt32] = [:]
        for (field, color) in colors { result[field] = color.argb }
        return result
    }

    private var colorSection: some View {
        Group {
            Section {
                ForEach(ServerColorField.allCases) { field in
                    HStack {
                        if let color = colors[field] {
                            ColorPicker(field.label, selection: Binding(get: { color }, set: { colors[field] = $0 }), supportsOpacity: false)
                            Button("Remove", role: .destructive) { colors[field] = nil }
                                .buttonStyle(.borderless).font(.footnote)
                        } else {
                            Text(field.label)
                            Spacer()
                            Button("Set") { colors[field] = Color(argb: 0xFF42_4242) }.buttonStyle(.borderless)
                        }
                    }
                }
            } header: {
                Text("Colors")
            } footer: {
                Text("Primary tints buttons and accents; Navigation the tab bar. Author, Admin and Moderator color those badges.")
            }
            SettingsSaveSection(model: model, dirty: colorsDirty) {
                let values = currentArgb
                let ok = await model.save { configuration in
                    var themed = configuration.serverInfo.colors
                    for field in ServerColorField.allCases { field.set(values[field], in: &themed) }
                    configuration.serverInfo.colors = themed
                }
                if ok { savedColors = values }
            }
        }
    }

    // Logo

    private var logoSection: some View {
        Section {
            ForEach(LogoSlot.allCases) { slot in
                let id = slot.mediaId(in: model.current.serverInfo.logo)
                HStack {
                    Text(slot.label)
                    Spacer()
                    if let id {
                        MediaIdImage(host: model.account.host, mediaId: id, contentMode: .fit)
                            .frame(width: slot.isWide ? 64 : 36, height: 36)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .accessibilityLabel("\(slot.label) logo")
                        Button("Remove", role: .destructive) { Task { await saveLogo(slot, nil) } }
                            .buttonStyle(.borderless).font(.footnote)
                    }
                    Button(id == nil ? "Choose" : "Change") { logoSlot = slot }
                        .buttonStyle(.borderless)
                }
            }
        } header: {
            Text("Logo")
        } footer: {
            Text("Pick images from your media, or upload new ones. They must be visible to everyone to be used as a logo.")
        }
    }

    private func saveLogo(_ slot: LogoSlot, _ mediaId: String?) async {
        await model.save { configuration in
            var logo = configuration.serverInfo.logo
            slot.set(mediaId, in: &logo)
            configuration.serverInfo.logo = logo
        }
    }

    // Navigation

    @ViewBuilder
    private var navigationSections: some View {
        Section("Navigation") {
            Picker("Tab style", selection: $navigation.style) {
                ForEach(Rellm_NavigationTabStyle.choosable, id: \.self) { Text($0.label).tag($0) }
            }
            if navigation.tabs.isEmpty {
                Text("No custom tabs: the server uses its default tabs.").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(navigation.tabs) { tab in
                Button {
                    editingTab = tab
                } label: {
                    HStack {
                        TabIconPreview(tab: tab, host: model.account.host)
                        VStack(alignment: .leading) {
                            Text(tab.title.isEmpty ? Self.name(of: tab) : tab.title)
                            Text(tab.path.isEmpty ? Self.name(of: tab) : tab.path).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                    }
                    .foregroundStyle(.primary)
                }
            }
            .onMove { navigation.tabs.move(fromOffsets: $0, toOffset: $1) }
            .onDelete { navigation.tabs.remove(atOffsets: $0) }
            Menu {
                ForEach(Rellm_NavigationTab.choosable, id: \.self) { page in
                    Button(page.label) { editingTab = NavigationTabDraft(target: .page(page)) }
                }
                Button("A post") { editingTab = NavigationTabDraft(target: .post("")) }
                Button("Your profile") { editingTab = NavigationTabDraft(target: .profile) }
            } label: {
                Label("Add Tab", systemImage: "plus")
            }
            EditButton()
        }
        Section {
            Picker("Home page", selection: homeSelection) {
                Text("Home").tag("home")
                ForEach(Rellm_NavigationTab.homeChoices.filter { $0 != .homeTab }, id: \.self) { Text($0.label).tag("page:\($0.rawValue)") }
                Text("A post").tag("post")
            }
            if navigation.homeTarget == .post {
                TextField("Post ID", text: $navigation.homePostId).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Toggle("Show the events strip", isOn: $navigation.showEventsStrip)
            if navigation.showEventsStrip {
                Toggle("Strip starts as a row", isOn: $navigation.eventsStripAsRow)
                Picker("Strip calendar view", selection: $navigation.eventsStripMode) {
                    ForEach(Rellm_CalendarDisplayMode.choices, id: \.self) { Text($0.label).tag($0) }
                }
            }
        } header: {
            Text("Home")
        } footer: {
            Text("Pinned posts are chosen from a post's own page.")
        }
        SettingsSaveSection(model: model, dirty: navigation != savedNavigation) {
            let edit = navigation
            if await model.save({ edit.apply(to: &$0) }) { savedNavigation = edit }
        }
    }

    private var homeSelection: Binding<String> {
        Binding {
            switch navigation.homeTarget {
            case .home: "home"
            case .page(let page): "page:\(page.rawValue)"
            case .post: "post"
            }
        } set: { value in
            if value == "home" {
                navigation.homeTarget = .home
            } else if value == "post" {
                navigation.homeTarget = .post
            } else if let raw = Int(value.dropFirst("page:".count)), let page = Rellm_NavigationTab(rawValue: raw) {
                navigation.homeTarget = .page(page)
            }
        }
    }

    private static func name(of tab: NavigationTabDraft) -> String {
        switch tab.target {
        case .page(let page): page.label
        case .post: "A post"
        case .profile: "Profile"
        }
    }
}

private struct NavigationTabSheet: View {
    @State var tab: NavigationTabDraft
    /// The admin's account on this server: whose My Media the tab's icon image is picked from.
    let account: RellmAccount
    let done: (NavigationTabDraft) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var choosingImage = false

    init(tab: NavigationTabDraft, account: RellmAccount, done: @escaping (NavigationTabDraft) -> Void) {
        _tab = State(initialValue: tab)
        self.account = account
        self.done = done
    }

    private var postId: Binding<String> {
        Binding {
            if case .post(let id) = tab.target { return id }
            return ""
        } set: { tab.target = .post($0) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Opens") {
                    switch tab.target {
                    case .page(let page):
                        Picker("Page", selection: Binding(get: { page }, set: { tab.target = .page($0) })) {
                            ForEach(Rellm_NavigationTab.choosable, id: \.self) { Text($0.label).tag($0) }
                        }
                    case .post:
                        TextField("Post ID", text: postId).textInputAutocapitalization(.never).autocorrectionDisabled()
                    case .profile:
                        Text("The signed-in person's profile")
                    }
                }
                Section {
                    HStack(spacing: 12) {
                        TabIconPreview(tab: tab, host: account.host, size: 40)
                        if tab.usesImage {
                            Text("An image from My Media").foregroundStyle(.secondary)
                        } else {
                            TextField("Emoji icon", text: $tab.emoji)
                        }
                    }
                    Button { choosingImage = true } label: {
                        Label(tab.usesImage ? "Change Image…" : "Choose Image…", systemImage: "photo")
                    }
                    if tab.usesImage {
                        Button { tab.useEmoji() } label: { Label("Use an Emoji Instead", systemImage: "face.smiling") }
                    }
                } header: {
                    Text("Icon")
                } footer: {
                    Text("An image from your media replaces the emoji. It is shown to everyone, so it has to be visible to everyone.")
                }
                Section("Look") {
                    TextField("Title (optional)", text: $tab.title)
                    TextField("Path (e.g. /events)", text: $tab.path).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            .barTitle("Tab")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $choosingImage) {
                MediaChooserSheet(account: account, choice: .tabIcon, currentMediaId: tab.iconMediaId) { item in tab.chooseImage(item.mediaId) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        done(tab)
                        dismiss()
                    }
                    .disabled(!isComplete)
                }
            }
        }
    }

    private var isComplete: Bool {
        if case .post(let id) = tab.target { return !id.trimmingCharacters(in: .whitespaces).isEmpty && !tab.path.trimmingCharacters(in: .whitespaces).isEmpty }
        if case .profile = tab.target { return !tab.path.trimmingCharacters(in: .whitespaces).isEmpty }
        return true
    }
}

private extension Color {
    init(argb: UInt32) {
        self.init(
            red: Double((argb >> 16) & 0xFF) / 255,
            green: Double((argb >> 8) & 0xFF) / 255,
            blue: Double(argb & 0xFF) / 255
        )
    }

    /// The opaque ARGB the server stores.
    var argb: UInt32 {
        let resolved = UIColor(self)
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func byte(_ value: CGFloat) -> UInt32 { UInt32(max(0, min(255, (value * 255).rounded()))) }
        return 0xFF00_0000 | (byte(red) << 16) | (byte(green) << 8) | byte(blue)
    }
}

// MARK: Sign-in and contact

private struct SignInSettingsForm: View {
    @ObservedObject var model: ServerSettingsModel
    @State private var features: Set<Rellm_AuthenticationFeature>
    @State private var strategy: Rellm_PrivateUserStrategy
    @State private var protocols: Set<Rellm_ContactProtocol>
    @State private var phoneApis: [Rellm_ContactVerificationAPI]
    @State private var emailApis: [Rellm_EmailVerificationAPI]
    @State private var saved: String

    init(model: ServerSettingsModel) {
        self.model = model
        let config = model.current
        _features = State(initialValue: Set(config.authenticationFeatures))
        _strategy = State(initialValue: config.privateUserStrategy)
        _protocols = State(initialValue: Set(config.supportedContactProtocols))
        _phoneApis = State(initialValue: config.preferredVerificationApis)
        _emailApis = State(initialValue: config.preferredEmailApis)
        _saved = State(initialValue: Self.fingerprint(config.authenticationFeatures, config.privateUserStrategy, config.supportedContactProtocols,
                                                       config.preferredVerificationApis, config.preferredEmailApis))
    }

    private static func fingerprint(_ features: [Rellm_AuthenticationFeature], _ strategy: Rellm_PrivateUserStrategy, _ protocols: [Rellm_ContactProtocol],
                                    _ phone: [Rellm_ContactVerificationAPI], _ email: [Rellm_EmailVerificationAPI]) -> String {
        [features.map(\.rawValue).sorted().description, "\(strategy.rawValue)", protocols.map(\.rawValue).sorted().description,
         phone.map(\.rawValue).description, email.map(\.rawValue).description].joined(separator: "|")
    }

    private var chosenFeatures: [Rellm_AuthenticationFeature] { Rellm_AuthenticationFeature.choosable.filter { features.contains($0) } }
    private var chosenProtocols: [Rellm_ContactProtocol] { [Rellm_ContactProtocol.tel, .mailto].filter { protocols.contains($0) } }

    var body: some View {
        Form {
            Section("Ways to sign up and sign in") {
                ForEach(Rellm_AuthenticationFeature.choosable, id: \.self) { feature in
                    Toggle(feature.label, isOn: setBinding($features, feature))
                }
            }
            Section("Private accounts") {
                Picker("Strategy", selection: $strategy) {
                    ForEach(Rellm_PrivateUserStrategy.choosable, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Section("Contact methods people can add") {
                Toggle("Phone numbers", isOn: setBinding($protocols, .tel))
                Toggle("Email addresses", isOn: setBinding($protocols, .mailto))
            }
            Section {
                ForEach([Rellm_ContactVerificationAPI.twilio, .bird, .telnyx], id: \.self) { api in
                    Toggle(api.label, isOn: listBinding($phoneApis, api))
                }
            } header: {
                Text("Text message providers")
            } footer: {
                Text("Used in the order they were turned on. Set up each provider's keys below.")
            }
            Section {
                ForEach([Rellm_EmailVerificationAPI.postmark, .sendgrid, .mailgun, .stalwart], id: \.self) { api in
                    Toggle(api.label, isOn: listBinding($emailApis, api))
                }
            } header: {
                Text("Email providers")
            }
            SettingsSaveSection(model: model, dirty: Self.fingerprint(chosenFeatures, strategy, chosenProtocols, phoneApis, emailApis) != saved) {
                let features = chosenFeatures, strategy = strategy, protocols = chosenProtocols, phone = phoneApis, email = emailApis
                let ok = await model.save {
                    // Modes this app doesn't list (a newer server's) are kept as they are.
                    $0.authenticationFeatures = $0.authenticationFeatures.filter { !Rellm_AuthenticationFeature.choosable.contains($0) } + features
                    $0.privateUserStrategy = strategy
                    $0.supportedContactProtocols = $0.supportedContactProtocols.filter { ![Rellm_ContactProtocol.tel, .mailto].contains($0) } + protocols
                    $0.preferredVerificationApis = phone
                    $0.preferredEmailApis = email
                }
                if ok { saved = Self.fingerprint(features, strategy, protocols, phone, email) }
            }
            Group {
            ProviderSection<Rellm_TwilioConfig>(model: model, title: "Twilio", enabled: \.twilioEnabled, texts: [
                ("Account SID", \.twilioAccountSid, false), ("API key SID", \.twilioApiKeySid, false), ("API key secret", \.twilioApiKeySecret, true),
                ("From number", \.twilioFromNumber, false), ("Webhook signing key", \.twilioWebhookSigningKey, true),
            ], extra: [("Check webhook signatures", \.useTwilioWebhookSigningKey)], read: { $0.twilioConfig }, write: { $0.twilioConfig = $1 })
            ProviderSection<Rellm_BirdConfig>(model: model, title: "Bird", enabled: \.birdEnabled, texts: [
                ("Access key", \.birdAccessKey, true), ("From", \.birdFrom, false), ("Region", \.birdRegion, false), ("Webhook signing key", \.birdWebhookSigningKey, true),
            ], extra: [("Check webhook signatures", \.useBirdWebhookSigningKey)], read: { $0.birdConfig }, write: { $0.birdConfig = $1 })
            ProviderSection<Rellm_TelnyxConfig>(model: model, title: "Telnyx", enabled: \.telnyxEnabled, texts: [
                ("API key", \.telnyxApiKey, true), ("From number", \.telnyxFromNumber, false), ("Messaging profile ID", \.telnyxMessagingProfileID, false),
                ("Webhook signing key", \.telnyxWebhookSigningKey, true),
            ], extra: [("Check webhook signatures", \.useTelnyxWebhookSigningKey)], read: { $0.telnyxConfig }, write: { $0.telnyxConfig = $1 })
            ProviderSection<Rellm_PostmarkConfig>(model: model, title: "Postmark", enabled: \.postmarkEnabled, texts: [
                ("Server token", \.postmarkServerToken, true), ("Account token", \.postmarkAccountToken, true), ("From address", \.postmarkFromAddress, false),
                ("From name", \.postmarkFromName, false), ("Message stream", \.postmarkMessageStream, false),
            ], extra: [], read: { $0.postmarkConfig }, write: { $0.postmarkConfig = $1 })
            ProviderSection<Rellm_SendgridConfig>(model: model, title: "SendGrid", enabled: \.sendgridEnabled, texts: [
                ("API key", \.sendgridApiKey, true), ("From address", \.sendgridFromAddress, false), ("From name", \.sendgridFromName, false), ("Region", \.sendgridRegion, false),
            ], extra: [], read: { $0.sendgridConfig }, write: { $0.sendgridConfig = $1 })
            ProviderSection<Rellm_MailgunConfig>(model: model, title: "Mailgun", enabled: \.mailgunEnabled, texts: [
                ("API key", \.mailgunApiKey, true), ("Domain", \.mailgunDomain, false), ("Region", \.mailgunRegion, false),
                ("From address", \.mailgunFromAddress, false), ("From name", \.mailgunFromName, false),
            ], extra: [], read: { $0.mailgunConfig }, write: { $0.mailgunConfig = $1 })
            ProviderSection<Rellm_StalwartConfig>(model: model, title: "Stalwart", enabled: \.stalwartSendingEnabled, texts: [
                ("SMTP host", \.stalwartSmtpHost, false), ("SMTP username", \.stalwartSmtpUsername, false), ("SMTP password", \.stalwartSmtpPassword, true),
                ("From address", \.stalwartFromAddress, false), ("From name", \.stalwartFromName, false),
                ("Management URL", \.stalwartManagementURL, false), ("Management token", \.stalwartManagementToken, true),
            ], extra: [("Receive mail", \.stalwartReceivingEnabled)], read: { $0.stalwartConfig }, write: { $0.stalwartConfig = $1 })
            }
            ApnsKeysSection(model: model)
            FcmKeySection(model: model)
        }
        .barTitle("Sign-in and contact")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The server's Apple Push (APNs) keys -- the Elm "Apple Push (APNs)" section. Three slots (one key for both environments, or one each
/// for production and sandbox); a private key is write-only (the server only says one is saved, and a blank one keeps it). Saving
/// replaces the server's `APNS_*` environment variables entirely.
private struct ApnsKeysSection: View {
    @ObservedObject var model: ServerSettingsModel
    @State private var draft: ApnsKeysForm
    @State private var saved: ApnsKeysForm
    @State private var expanded = false

    init(model: ServerSettingsModel) {
        self.model = model
        let form = ApnsKeysForm(model.current)
        _draft = State(initialValue: form)
        _saved = State(initialValue: form)
    }

    var body: some View {
        Section {
            DisclosureGroup(isExpanded: $expanded) {
                Text(draft.usingEnvironment
                     ? "No keys are saved here, so this server uses the APNS_* environment variables it was started with. Saving a key here replaces them."
                     : "Keys saved here are used instead of the server's APNS_* environment variables. A private key is never shown again; leave it blank to keep the saved one (paste it again to change its IDs).")
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach(ApnsKeysForm.Slot.allCases, id: \.self) { slot in
                    slotFields(slot)
                }
                .disabled(model.saving)
                Button {
                    Task {
                        let form = draft
                        if await model.save({ form.apply(to: &$0) }) {
                            if form.isConfirmed(by: model.current) {
                                let fresh = ApnsKeysForm(model.current)
                                draft = fresh
                                saved = fresh
                            } else {
                                // (An older server accepts the call and ignores the keys; a saved key's IDs only change with its private key.)
                                model.notice = nil
                                model.error = "The server didn't store the push keys as typed. It may be too old to keep them here, or a saved key's IDs can only change together with its private key (paste it again)."
                            }
                        }
                    }
                } label: {
                    BusyLabel(title: "Save Apple Push keys", systemImage: "checkmark", busy: model.saving)
                }
                .disabled(!draft.differs(from: saved) || model.saving)
            } label: {
                HStack {
                    Text("Apple Push (APNs)")
                    Spacer()
                    if saved.usingEnvironment {
                        Text("Environment").font(.footnote).foregroundStyle(.secondary)
                    } else if ApnsKeysForm.Slot.allCases.contains(where: { saved[$0].privateKeySet }) {
                        Text("On").font(.footnote).foregroundStyle(.green)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func slotFields(_ slot: ApnsKeysForm.Slot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(slot.label).font(.subheadline.weight(.semibold))
            let summary = saved[slot].summary
            if !summary.isEmpty { Text(summary).font(.caption).foregroundStyle(.secondary) }
            TextField("Team ID", text: binding(slot, \.teamID)).textInputAutocapitalization(.characters).autocorrectionDisabled()
            TextField("Key ID", text: binding(slot, \.keyID)).textInputAutocapitalization(.characters).autocorrectionDisabled()
            SecureField(draft[slot].privateKeySet ? "Private key (.p8) — saved; paste to replace" : "Private key (.p8)",
                        text: binding(slot, \.privateKey))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
        }
    }

    private func binding(_ slot: ApnsKeysForm.Slot, _ path: WritableKeyPath<ApnsKeysForm.SlotForm, String>) -> Binding<String> {
        Binding(get: { draft[slot][keyPath: path] }, set: { draft[slot][keyPath: path] = $0 })
    }
}

/// The server's Firebase Push (FCM) service account -- the Elm "Firebase Push (FCM)" section, below Apple Push. The Android app's
/// pushes go through it. The key file is write-only (the server only says one is saved, and whose it is; a blank field keeps it) and
/// is removed only by "Remove saved key". Saving replaces the server's `FCM_SERVICE_ACCOUNT_JSON` environment variable entirely.
private struct FcmKeySection: View {
    @ObservedObject var model: ServerSettingsModel
    @State private var draft: FcmKeyForm
    @State private var expanded = false

    init(model: ServerSettingsModel) {
        self.model = model
        _draft = State(initialValue: FcmKeyForm(model.current))
    }

    var body: some View {
        Section {
            DisclosureGroup(isExpanded: $expanded) {
                Text(draft.usingEnvironment
                     ? "No key is saved here, so this server uses the FCM_SERVICE_ACCOUNT_JSON environment variable it was started with. Saving a key here replaces it."
                     : "A key saved here is used instead of the server's FCM_SERVICE_ACCOUNT_JSON environment variable. Paste the service account's .json file (Firebase console > Project settings > Service accounts). It is never shown again; leave the field blank to keep the saved one.")
                    .font(.footnote).foregroundStyle(.secondary)
                if !draft.summary.isEmpty { Text(draft.summary).font(.caption).foregroundStyle(.secondary) }
                SecureField(draft.serviceAccountSet ? "Service account (.json) — saved; paste to replace" : "Service account (.json)",
                            text: $draft.serviceAccountJson)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .disabled(model.saving)
                Button {
                    Task {
                        let form = draft
                        if await model.save({ form.apply(to: &$0) }) {
                            if form.isConfirmed(by: model.current) {
                                draft = FcmKeyForm(model.current)
                            } else {
                                // (An older server accepts the call and ignores the key.)
                                model.notice = nil
                                model.error = "The server didn't store the key. It may be too old to keep it here."
                            }
                        }
                    }
                } label: {
                    BusyLabel(title: "Save Firebase Push key", systemImage: "checkmark", busy: model.saving)
                }
                .disabled(!draft.canSave || model.saving)
                if draft.serviceAccountSet {
                    Button(role: .destructive) {
                        Task {
                            if await model.save({ FcmKeyForm.applyRemoval(to: &$0) }) {
                                if FcmKeyForm.isRemovalConfirmed(by: model.current) {
                                    draft = FcmKeyForm(model.current)
                                } else {
                                    model.notice = nil
                                    model.error = "The server didn't remove the key. It may be too old to keep it here."
                                }
                            }
                        }
                    } label: {
                        Text("Remove saved key")
                    }
                    .disabled(model.saving)
                }
            } label: {
                HStack {
                    Text("Firebase Push (FCM)")
                    Spacer()
                    if draft.usingEnvironment {
                        Text("Environment").font(.footnote).foregroundStyle(.secondary)
                    } else if draft.serviceAccountSet {
                        Text("On").font(.footnote).foregroundStyle(.green)
                    }
                }
            }
        }
    }
}

/// A switch for membership in a set.
private func setBinding<Element: Hashable>(_ set: Binding<Set<Element>>, _ element: Element) -> Binding<Bool> {
    Binding(
        get: { set.wrappedValue.contains(element) },
        set: { if $0 { set.wrappedValue.insert(element) } else { set.wrappedValue.remove(element) } }
    )
}

/// A switch for membership in an ordered list (turning one on appends it, so the order is the order turned on).
private func listBinding<Element: Equatable>(_ list: Binding<[Element]>, _ element: Element) -> Binding<Bool> {
    Binding(
        get: { list.wrappedValue.contains(element) },
        set: {
            if $0 {
                if !list.wrappedValue.contains(element) { list.wrappedValue.append(element) }
            } else {
                list.wrappedValue.removeAll { $0 == element }
            }
        }
    )
}

/// One provider's credentials: an enabled switch, text fields (secrets hidden) and any extra switches. Saves on its own.
private struct ProviderSection<Config: SwiftProtobuf.Message & Equatable>: View {
    @ObservedObject var model: ServerSettingsModel
    let title: String
    let enabled: WritableKeyPath<Config, Bool>
    let texts: [(label: String, path: WritableKeyPath<Config, String>, secret: Bool)]
    let extra: [(label: String, path: WritableKeyPath<Config, Bool>)]
    let write: (inout Rellm_ServerConfiguration, Config) -> Void
    @State private var draft: Config
    @State private var saved: Config
    @State private var expanded = false

    init(model: ServerSettingsModel, title: String, enabled: WritableKeyPath<Config, Bool>,
         texts: [(String, WritableKeyPath<Config, String>, Bool)], extra: [(String, WritableKeyPath<Config, Bool>)],
         read: (Rellm_ServerConfiguration) -> Config, write: @escaping (inout Rellm_ServerConfiguration, Config) -> Void) {
        self.model = model
        self.title = title
        self.enabled = enabled
        self.texts = texts.map { (label: $0.0, path: $0.1, secret: $0.2) }
        self.extra = extra.map { (label: $0.0, path: $0.1) }
        self.write = write
        let initial = read(model.current)
        _draft = State(initialValue: initial)
        _saved = State(initialValue: initial)
    }

    var body: some View {
        Section {
            DisclosureGroup(isExpanded: $expanded) {
                Toggle("Enabled", isOn: binding(enabled))
                ForEach(texts.indices, id: \.self) { index in
                    let field = texts[index]
                    if field.secret {
                        SecureField(field.label, text: binding(field.path)).textInputAutocapitalization(.never).autocorrectionDisabled()
                    } else {
                        TextField(field.label, text: binding(field.path)).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                }
                ForEach(extra.indices, id: \.self) { index in
                    Toggle(extra[index].label, isOn: binding(extra[index].path))
                }
                Button {
                    Task {
                        let value = draft
                        if await model.save({ write(&$0, value) }) { saved = value }
                    }
                } label: {
                    BusyLabel(title: "Save \(title)", systemImage: "checkmark", busy: model.saving)
                }
                .disabled(draft == saved || model.saving)
            } label: {
                HStack {
                    Text(title)
                    Spacer()
                    if draft[keyPath: enabled] { Text("On").font(.footnote).foregroundStyle(.green) }
                }
            }
        }
    }

    private func binding<Value>(_ path: WritableKeyPath<Config, Value>) -> Binding<Value> {
        Binding(get: { draft[keyPath: path] }, set: { draft[keyPath: path] = $0 })
    }
}

// MARK: Market

private struct MarketSettingsForm: View {
    @ObservedObject var model: ServerSettingsModel
    @State private var enabled: Bool
    @State private var saved: Bool

    init(model: ServerSettingsModel) {
        self.model = model
        _enabled = State(initialValue: model.current.marketSettings.enabled)
        _saved = State(initialValue: model.current.marketSettings.enabled)
    }

    var body: some View {
        Form {
            Section {
                Toggle("Open the Market", isOn: $enabled)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.current.marketSettings.stripeConfigured ? "Stripe is set up: the web Market can take payments." : "Stripe isn't set up yet, so the web Market can't take payments.")
                    Text(model.current.marketSettings.appleConfigured ? "The App Store is set up: the iOS app can sell products that have an App Store product ID (create them on the Market page). Their prices are 18% above the web price." : "The App Store isn't set up yet, so the iOS app can't sell anything.")
                }
            }
            SettingsSaveSection(model: model, dirty: enabled != saved) {
                let enabled = enabled
                if await model.save({ $0.marketSettings.enabled = enabled }) { saved = enabled }
            }
            ProviderSection<Rellm_StripeConfig>(model: model, title: "Stripe", enabled: \.stripeEnabled, texts: [
                ("Secret key", \.stripeSecretKey, true), ("Publishable key", \.stripePublishableKey, false), ("Webhook signing secret", \.stripeWebhookSigningSecret, true),
            ], extra: [], read: { $0.stripeConfig }, write: { $0.stripeConfig = $1 })
            AppStoreSettingsSection(model: model)
        }
        .barTitle("Market")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Federation

private struct FederationSettingsForm: View {
    @ObservedObject var model: ServerSettingsModel
    @State private var draft: FederationDraft
    @State private var saved: FederationDraft

    init(model: ServerSettingsModel) {
        self.model = model
        let initial = FederationDraft(model.current)
        _draft = State(initialValue: initial)
        _saved = State(initialValue: initial)
    }

    var body: some View {
        Form {
            hosts("Rellm servers", note: "Servers whose posts and events can be shown alongside this one.", list: $draft.servers, placeholder: "example.com")
            mastodon
            hosts("Bluesky servers", note: "PDS hosts people can sign in with.", list: $draft.bluesky, placeholder: "bsky.social", logo: true)
            Section("Facebook") {
                TextField("App ID", text: $draft.facebookAppId).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("App secret (blank keeps the saved one)", text: $draft.facebookAppSecret)
            }
            Section("X (Twitter)") {
                TextField("Client ID", text: $draft.xClientId).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Client secret (blank keeps the saved one)", text: $draft.xClientSecret)
            }
            Section {
                Toggle("Allow unsecured federated sign-in from localhost", isOn: $draft.allowLocalhostAuth)
            } footer: {
                Text("For development only.")
            }
            SettingsSaveSection(model: model, dirty: draft != saved) {
                let edit = draft
                if await model.save({ edit.apply(to: &$0) }) {
                    saved = edit
                    draft.facebookAppSecret = ""
                    draft.xClientSecret = ""
                    saved.facebookAppSecret = ""
                    saved.xClientSecret = ""
                }
            }
        }
        .barTitle("Federation")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var mastodon: some View {
        Section {
            ForEach($draft.mastodon) { $server in
                VStack(alignment: .leading, spacing: 6) {
                    TextField("mastodon.social", text: $server.host).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("App ID", text: $server.appId).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("App secret (blank keeps the saved one)", text: $server.appSecret)
                    Toggle("Configured by default", isOn: $server.configuredByDefault)
                    Toggle("Pinned by default", isOn: $server.pinnedByDefault)
                }
            }
            .onDelete { draft.mastodon.remove(atOffsets: $0) }
            Button { draft.mastodon.append(FederatedHostDraft()) } label: { Label("Add Mastodon Server", systemImage: "plus") }
        } header: {
            Text("Mastodon servers")
        } footer: {
            Text("Each needs an app registered on that server.")
        }
    }

    private func hosts(_ title: String, note: String, list: Binding<[FederatedHostDraft]>, placeholder: String, logo: Bool = false) -> some View {
        Section {
            ForEach(list) { $server in
                VStack(alignment: .leading, spacing: 6) {
                    TextField(placeholder, text: $server.host).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if logo {
                        TextField("Logo URL (optional)", text: $server.logoUrl).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    Toggle("Configured by default", isOn: $server.configuredByDefault)
                    Toggle("Pinned by default", isOn: $server.pinnedByDefault)
                }
            }
            .onDelete { list.wrappedValue.remove(atOffsets: $0) }
            Button { list.wrappedValue.append(FederatedHostDraft()) } label: { Label("Add Server", systemImage: "plus") }
        } header: {
            Text(title)
        } footer: {
            Text(note)
        }
    }
}

// MARK: CDN and cluster

private struct CdnSettingsForm: View {
    @ObservedObject var model: ServerSettingsModel
    @State private var draft: CdnDraft
    @State private var saved: CdnDraft

    init(model: ServerSettingsModel) {
        self.model = model
        let initial = CdnDraft(model.current)
        _draft = State(initialValue: initial)
        _saved = State(initialValue: initial)
    }

    var body: some View {
        Form {
            Section {
                TextField("Frontend host (e.g. rellm.org)", text: $draft.frontendHost).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Backend host (e.g. backend.rellm.org)", text: $draft.backendHost).textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: {
                Text("Hosts")
            } footer: {
                Text("Leave both blank when the server isn't behind a CDN.")
            }
            Section("Media") {
                Toggle("Secure media", isOn: $draft.secureMedia)
                Toggle("Serve gRPC through the CDN", isOn: $draft.cdnGrpc)
                TextField("Allowed IPv4 ranges", text: $draft.mediaIPv4Allowlist, axis: .vertical).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Allowed IPv6 ranges", text: $draft.mediaIPv6Allowlist, axis: .vertical).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            SettingsSaveSection(model: model, dirty: draft != saved) {
                let edit = draft
                if await model.save({ edit.apply(to: &$0) }) { saved = edit }
            }
        }
        .barTitle("CDN")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ClusterSettingsForm: View {
    @ObservedObject var model: ServerSettingsModel
    @State private var draft: ClusterDraft
    @State private var saved: ClusterDraft

    init(model: ServerSettingsModel) {
        self.model = model
        let initial = ClusterDraft(model.current)
        _draft = State(initialValue: initial)
        _saved = State(initialValue: initial)
    }

    var body: some View {
        Form {
            Section {
                TextField("Namespace ID", text: $draft.namespaceId).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Conductor host", text: $draft.conductorHost).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Shared secret", text: $draft.sharedSecret)
            } footer: {
                Text("Servers in one cluster share heavy work (browsers, ffmpeg, ImageMagick) through the conductor. Needs the cluster-settings permission.")
            }
            SettingsSaveSection(model: model, dirty: draft != saved) {
                let edit = draft
                if await model.save({ edit.apply(to: &$0) }) { saved = edit }
            }
        }
        .barTitle("Cluster")
        .navigationBarTitleDisplayMode(.inline)
    }
}
