import SwiftUI

// The Market page's admin side (the web app's `Components/Pages/MarketPage.elm`): products added, edited and taken off sale, and
// where each stands in the App Store. The rules and words are `RellmCore/Feed/MarketAdmin.swift` and `AppStoreAdmin.swift`.

@MainActor
final class MarketAdminModel: ObservableObject {
    /// How the last thing asked about a product went.
    enum Outcome: Equatable {
        case running
        case done(String)
        case failed(String)
    }

    /// The account acting, once the server has said it is an admin there.
    @Published private(set) var actor: RellmAccount?
    @Published private(set) var products: [Rellm_MarketProduct] = []
    /// The server's App Store settings, while it sells there.
    @Published private(set) var apple: Rellm_AppleConfig?
    @Published private(set) var statuses: [Rellm_AppleProductStatus] = []
    @Published private(set) var statusesAsked = false
    @Published private(set) var readingStatuses = false
    @Published private(set) var statusError: String?
    @Published private(set) var creations: [String: Outcome] = [:]
    @Published private(set) var prices: [String: Outcome] = [:]
    /// Products whose price couldn't be set because the App Store doesn't have them.
    @Published private(set) var missing: Set<String> = []
    /// The products still to create, the one on its way first.
    @Published private(set) var queue: [String] = []
    @Published private(set) var listings: [String: Outcome] = [:]

    private let session: NativeSession
    /// Whose Market this is about; an answer for another one is dropped.
    private var generation = 0
    private var target = ""

    init(session: NativeSession) { self.session = session }

    private func data(_ actor: RellmAccount) -> RellmDataSource? { session.dataSource(host: actor.host, account: actor.id) }

    func load(host: String, account: RellmAccount?) async {
        let wanted = "\(host) \(account?.id ?? "")"
        if wanted != target {
            target = wanted
            generation += 1
            reset()
        }
        let gen = generation
        guard let account, await session.viewer(host: host)?.isAdmin == true, gen == generation else {
            if gen == generation, actor != nil { reset() }
            return
        }
        guard let data = data(account) else { return }
        async let configuration = try? data.serverConfiguration()
        let loaded = try? await data.adminProducts()
        let settings = await configuration?.marketSettings
        guard gen == generation else { return }
        actor = account
        if let loaded { products = loaded }
        if let settings { apple = settings.appleConfig.appleEnabled ? settings.appleConfig : nil }
        await readStatuses()
    }

    private func reset() {
        actor = nil
        products = []
        apple = nil
        statuses = []
        statusesAsked = false
        readingStatuses = false
        statusError = nil
        creations = [:]
        prices = [:]
        missing = []
        queue = []
        listings = [:]
    }

    /// Asks Apple how the products stand (nothing to ask while none has an App Store product ID).
    func readStatuses() async {
        guard let actor, let data = data(actor), apple != nil, !readingStatuses, products.contains(where: { !$0.appleProductID.isEmpty }) else { return }
        let gen = generation
        statusesAsked = true
        readingStatuses = true
        do {
            let read = try await data.appleProductStatuses()
            guard gen == generation else { return }
            statuses = read
            statusError = nil
        } catch {
            guard gen == generation else { return }
            statusError = AppStoreAdmin.message(for: error)
        }
        readingStatuses = false
    }

    func canCreate(_ product: Rellm_MarketProduct) -> Bool {
        if AppStoreAdmin.canCreate(product, statuses: statuses) { return true }
        var failedBefore = missing.contains(product.id)
        if case .failed? = creations[product.id] { failedBefore = true }
        return failedBefore && product.currency == AppStoreAdmin.usd
    }

    var creatable: [Rellm_MarketProduct] { AppStoreAdmin.creatable(products, statuses: statuses) }

    /// Creates products in the App Store one at a time, stopping at the first that fails, then asks how they stand.
    func create(_ list: [Rellm_MarketProduct]) async {
        guard queue.isEmpty, let actor, let data = data(actor) else { return }
        let gen = generation
        queue = list.map(\.id)
        for id in list.map(\.id) {
            creations[id] = .running
            prices[id] = nil
            do {
                let response = try await data.createAppleProduct(productId: id)
                guard gen == generation else { return }
                creations[id] = .done(AppStoreAdmin.createdText(response))
                missing.remove(id)
                if response.hasMarketProduct { replace(response.marketProduct) }
                queue.removeFirst()
            } catch {
                guard gen == generation else { return }
                creations[id] = .failed(AppStoreAdmin.message(for: error))
                queue = []
                break
            }
        }
        await readStatuses()
    }

    func setPrice(_ product: Rellm_MarketProduct) async {
        guard let actor, let data = data(actor), prices[product.id] != .running else { return }
        let gen = generation
        prices[product.id] = .running
        do {
            let response = try await data.syncApplePrice(productId: product.id)
            guard gen == generation else { return }
            prices[product.id] = .done(AppStoreAdmin.priceSetText(response, currency: product.currency))
            missing.remove(product.id)
        } catch {
            guard gen == generation else { return }
            prices[product.id] = .failed(AppStoreAdmin.message(for: error))
            if AppStoreAdmin.isMissing(error) { missing.insert(product.id) }
        }
        await readStatuses()
    }

    func setDelisted(_ product: Rellm_MarketProduct, _ delisted: Bool) async {
        guard let actor, let data = data(actor), listings[product.id] != .running else { return }
        let gen = generation
        listings[product.id] = .running
        do {
            let saved = try await data.updateProduct(MarketAdmin.delisting(product, delisted))
            guard gen == generation else { return }
            replace(saved)
            listings[product.id] = nil
        } catch {
            guard gen == generation else { return }
            listings[product.id] = .failed(MarketAdmin.message(for: error))
        }
    }

    /// Saves the form: a new product, or `existing` changed. Returns what went wrong, if anything did.
    func save(_ draft: MarketProductDraft, existing: Rellm_MarketProduct?) async -> String? {
        guard let actor, let data = data(actor) else { return "Sign in as an admin first." }
        let gen = generation
        do {
            // Edited from the product as the page has it now (an App Store product ID may have come in while the form was open).
            let base = existing.flatMap { product in products.first { $0.id == product.id } } ?? existing
            let saved: Rellm_MarketProduct
            if let base { saved = try await data.updateProduct(draft.product(from: base, opened: existing)) } else { saved = try await data.createProduct(draft.product()) }
            guard gen == generation else { return nil }
            replace(saved)
            prices[saved.id] = nil
            creations[saved.id] = nil
            missing.remove(saved.id)
            // Another App Store product ID is another product there.
            if !saved.appleProductID.isEmpty, AppStoreAdmin.status(of: saved, in: statuses) == nil { Task { await readStatuses() } }
            return nil
        } catch {
            return MarketAdmin.message(for: error)
        }
    }

    func aiProviders() async throws -> [AIProviderChoice] {
        guard let actor, let data = data(actor) else { return [] }
        return try await data.ownAIProviders()
    }

    private func replace(_ product: Rellm_MarketProduct) {
        if let index = products.firstIndex(where: { $0.id == product.id }) { products[index] = product } else { products.append(product) }
    }
}

/// What the product form is opened for.
struct ProductFormRequest: Identifiable {
    let id = UUID()
    var existing: Rellm_MarketProduct?
    var type: Rellm_PurchaseType = .mediaStorage
}

/// Links to App Store Connect and Apple's help, each opened in the browser.
struct AppStoreLinks: View {
    let links: [AppStoreAdmin.Link]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(links) { link in
                if let url = URL(string: link.url) { BrowserLink(link.title, url: url).multilineTextAlignment(.leading) }
            }
        }
        .font(.footnote)
        .buttonStyle(.borderless)
    }
}

/// The admin's controls over the whole Market: a new product, and the App Store at large.
struct MarketAdminBar: View {
    @ObservedObject var admin: MarketAdminModel
    let add: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 8, lineSpacing: 8) {
                Button(action: add) { Label("New Product", systemImage: "plus") }
                if admin.statusesAsked {
                    Button { Task { await admin.readStatuses() } } label: {
                        BusyLabel(title: admin.readingStatuses ? "Asking App Store Connect…" : "Refresh App Store Status", systemImage: "arrow.clockwise", busy: admin.readingStatuses)
                    }
                    .disabled(admin.readingStatuses)
                }
                if admin.apple != nil, admin.creatable.count > 1 || admin.queue.count > 1 {
                    Button { Task { await admin.create(admin.creatable) } } label: {
                        BusyLabel(title: admin.queue.isEmpty ? "Create All \(admin.creatable.count) In App Store" : "Creating In App Store… (\(admin.queue.count) to go)",
                                  systemImage: "bag.badge.plus", busy: !admin.queue.isEmpty)
                    }
                    .disabled(!admin.queue.isEmpty)
                }
            }
            .buttonStyle(.bordered)
            .font(.subheadline)
            if let error = admin.statusError { ErrorLine(message: "Couldn't read the App Store status. \(error)") }
        }
    }
}

/// Under a product's card: what an admin can do with it.
struct MarketAdminControls: View {
    @ObservedObject var admin: MarketAdminModel
    let product: Rellm_MarketProduct
    let edit: () -> Void
    @Environment(\.appTheme) private var theme

    private var inAppStore: Bool { !product.appleProductID.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if inAppStore {
                Text("\(Money.format(amount: product.amount, currency: product.currency)) on the web · App Store product ID \(product.appleProductID)")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if let status = AppStoreAdmin.status(of: product, in: admin.statuses) { statusView(AppStoreAdmin.productStatus(product, status)) }
            FlowLayout(spacing: 8, lineSpacing: 8) {
                Button("Edit", action: edit)
                Button(product.hasDelistedAt ? "Relist" : "Delist") { Task { await admin.setDelisted(product, !product.hasDelistedAt) } }
                    .disabled(admin.listings[product.id] == .running)
                if admin.apple != nil, admin.canCreate(product) {
                    Button { Task { await admin.create([product]) } } label: {
                        BusyLabel(title: admin.creations[product.id] == .running ? "Creating In App Store…" : "Create In App Store",
                                  systemImage: "bag.badge.plus", busy: admin.creations[product.id] == .running)
                    }
                    .disabled(!admin.queue.isEmpty)
                }
                if inAppStore {
                    Button { Task { await admin.setPrice(product) } } label: {
                        BusyLabel(title: "Set App Store Price", systemImage: "tag", busy: admin.prices[product.id] == .running)
                    }
                    .disabled(admin.prices[product.id] == .running)
                }
            }
            .buttonStyle(.bordered)
            .font(.subheadline)
            if admin.creations[product.id] == .running {
                Text("This can take a few minutes: a price is set for every country.").font(.caption).foregroundStyle(.secondary)
            }
            if inAppStore, product.period == .indefinite { Text(AppStoreAdmin.priceNote).font(.caption).foregroundStyle(.secondary) }
            outcome(admin.listings[product.id])
            outcome(admin.creations[product.id])
            outcome(admin.prices[product.id])
            if inAppStore, let apple = admin.apple { AppStoreLinks(links: [AppStoreAdmin.productsLink(appId: apple.appleAppID, period: product.period)]) }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statusView(_ status: AppStoreAdmin.ProductStatus) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("App Store: \(status.state)").font(.subheadline.weight(.semibold))
            if let price = status.price { Text(price).font(.caption).foregroundStyle(.secondary) }
            if let next = status.next { Text(next).font(.caption).foregroundStyle(.secondary) }
            if status.needsSubmitting { AppStoreLinks(links: [AppStoreAdmin.reviewHelpLink]) }
        }
    }

    @ViewBuilder
    private func outcome(_ outcome: MarketAdminModel.Outcome?) -> some View {
        switch outcome {
        case .done(let text)?: Label(text, systemImage: "checkmark.circle").font(.footnote).foregroundStyle(.green)
        case .failed(let text)?: ErrorLine(message: text)
        default: EmptyView()
        }
    }
}

/// A new product, or an edit of one.
struct ProductFormSheet: View {
    @ObservedObject var admin: MarketAdminModel
    let existing: Rellm_MarketProduct?
    @State private var draft: MarketProductDraft
    @State private var saving = false
    @State private var error: String?
    @State private var providers: [AIProviderChoice]?
    @State private var providersError: String?
    @Environment(\.dismiss) private var dismiss

    init(admin: MarketAdminModel, request: ProductFormRequest) {
        self.admin = admin
        existing = request.existing
        var draft = request.existing.map { MarketProductDraft($0) } ?? MarketProductDraft()
        if request.existing == nil { draft.type = request.type }
        _draft = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                kindSection
                priceSection
                detailsSection
                Section {
                    if let error { ErrorLine(message: error) }
                    if let problem = draft.problem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
                    Button(action: save) { BusyLabel(title: existing == nil ? "Add Product" : "Save", systemImage: "checkmark", busy: saving) }
                        .disabled(saving || draft.problem != nil)
                }
            }
            .disabled(saving)
            .navigationTitle(existing == nil ? "New Product" : "Edit Product")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) } }
        }
        .interactiveDismissDisabled(saving)
        .task(id: draft.type) { if draft.type == .aiGrants, providers == nil { await loadProviders() } }
    }

    private func save() {
        saving = true
        error = nil
        let draft = draft
        Task {
            error = await admin.save(draft, existing: existing)
            saving = false
            if error == nil { dismiss() }
        }
    }

    private func loadProviders() async {
        do {
            providers = try await admin.aiProviders()
            providersError = nil
        } catch {
            providersError = WriteFailure.message(for: error)
        }
    }

    @ViewBuilder
    private var kindSection: some View {
        if existing == nil {
            Section {
                Picker("Type", selection: $draft.type) { ForEach(MarketAdmin.types, id: \.self) { Text(MarketAdmin.label($0)).tag($0) } }
                Picker("Period", selection: $draft.period) { ForEach(MarketAdmin.periods, id: \.self) { Text(MarketAdmin.label($0)).tag($0) } }
            }
        } else {
            Section {
                LabeledContent("Type", value: MarketAdmin.label(draft.type))
                LabeledContent("Period", value: MarketAdmin.label(draft.period))
            } footer: {
                Text("A product's type and period can't be changed. Delist it and add another instead.")
            }
        }
    }

    private var priceSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 2) {
                Text(MarketAdmin.amountLabel(currency: draft.currency)).font(.caption).foregroundStyle(.secondary)
                TextField("500", text: $draft.amountText).keyboardType(.numberPad)
            }
            Picker("Currency", selection: $draft.currency) {
                ForEach(MarketAdmin.currencies.map(\.code), id: \.self) { Text(MarketAdmin.currencyLabel($0)).tag($0) }
                if !MarketAdmin.currencies.contains(where: { $0.code == draft.currency }) { Text(String(draft.currency)).tag(draft.currency) }
            }
            TextField("Available slots (blank = unlimited)", text: $draft.slotsText).keyboardType(.numberPad)
            TextField("App Store product ID (blank = not sold there yet)", text: $draft.appleProductId)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
        } footer: {
            if let hint = draft.applePriceHint { Text(hint) }
        }
    }

    @ViewBuilder
    private var detailsSection: some View {
        switch draft.type {
        case .mediaStorage: Section { sizeRow("Storage", $draft.storage) }
        case .aiGrants: aiSection
        case .rellmHosting:
            Section {
                sizeRow("Database size", $draft.databaseSize)
                sizeRow("Object storage size", $draft.objectStorageSize)
                TextField("Additional description (Markdown)", text: $draft.hostingDescription, axis: .vertical).lineLimit(3...10)
            }
        case .permissionsAccess: permissionsSection
        case .subdomain:
            Section { Text("A subdomain has no settings of its own: the buyer's username becomes the subdomain.").font(.footnote).foregroundStyle(.secondary) }
        default: EmptyView()
        }
    }

    private func sizeRow(_ title: String, _ size: Binding<MarketProductDraft.Size>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("0", text: size.text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 110)
            Picker("Unit", selection: size.unit) { ForEach(ByteUnit.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden()
        }
    }

    private var aiSection: some View {
        Section {
            if let providers {
                if providers.isEmpty && draft.aiProviderId.isEmpty {
                    Text("You have no AI providers configured yet. Add one on your profile first.").font(.footnote).foregroundStyle(.secondary)
                } else {
                    Picker("AI provider", selection: Binding(get: { draft.aiProviderId }, set: { draft.chooseProvider($0) })) {
                        Text("Select an AI Provider").tag("")
                        ForEach(providers) { Text($0.name).tag($0.id) }
                        // (Another admin's provider: what the product has stays until another is chosen.)
                        if !draft.aiProviderId.isEmpty, !providers.contains(where: { $0.id == draft.aiProviderId }) { Text("Provider \(draft.aiProviderId)").tag(draft.aiProviderId) }
                    }
                    let offered = providers.first { $0.id == draft.aiProviderId }?.models ?? []
                    let models = offered + draft.aiModels.filter { !offered.contains($0) }
                    if models.isEmpty && !draft.aiProviderId.isEmpty { Text("This provider has no models yet.").font(.footnote).foregroundStyle(.secondary) }
                    ForEach(models, id: \.self) { model in
                        Toggle(model, isOn: Binding(get: { draft.aiModels.contains(model) }, set: { _ in draft.toggleModel(model) }))
                    }
                }
            } else if let providersError {
                ErrorLine(message: providersError)
                Button("Try Again") { Task { await loadProviders() } }
            } else {
                ProgressView()
            }
            TextField("Tokens", text: $draft.aiTokensText).keyboardType(.numberPad)
        }
    }

    private var permissionsSection: some View {
        Section {
            TextField("Name", text: $draft.name)
            TextField("Description (Markdown)", text: $draft.permissionsDescription, axis: .vertical).lineLimit(3...10)
            ForEach(draft.permissions, id: \.self) { permission in
                HStack {
                    Text(permission.label)
                    Spacer()
                    Button { draft.permissions.removeAll { $0 == permission } } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.red) }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(permission.label)")
                }
            }
            Menu {
                ForEach(draft.addablePermissions, id: \.self) { permission in
                    Button(permission.label) { draft.permissions.append(permission) }
                }
            } label: {
                Label("Add Permission", systemImage: "plus")
            }
        }
    }
}

// MARK: - Settings

/// The App Store part of a server's Market settings: the app purchases come from, the App Store Connect API key, and connecting
/// the two. (The web app's Market tab, `ServerInformationPage/MarketTab.elm`.)
struct AppStoreSettingsSection: View {
    @ObservedObject var model: ServerSettingsModel
    @State private var draft: AppStoreSettingsDraft
    @State private var opened: AppStoreSettingsDraft
    @State private var expanded = false
    @State private var listed: Rellm_SetUpAppStoreResponse?
    @State private var connected: Rellm_SetUpAppStoreResponse?
    @State private var asking = false
    @State private var error: String?

    init(model: ServerSettingsModel) {
        self.model = model
        let form = AppStoreSettingsDraft(model.current)
        _draft = State(initialValue: form)
        _opened = State(initialValue: form)
    }

    private var appId: String { model.current.marketSettings.appleConfig.appleAppID }

    var body: some View {
        Section {
            DisclosureGroup(isExpanded: $expanded) {
                Toggle("Enabled", isOn: $draft.enabled)
                field("Bundle ID of the iOS app", $draft.bundleId)
                Toggle("Accept sandbox (TestFlight) purchases", isOn: $draft.allowSandbox)
                note(AppStoreSettingsDraft.sandboxNote)
                LabeledContent("App Store Connect API key", value: AppStoreSettingsDraft.keySummary(model.current)).font(.footnote)
                field("Issuer ID", $draft.issuerId)
                field("Key ID", $draft.keyId)
                SecureField(model.current.appStoreConnectConfig.connectPrivateKeySet ? "Private key (.p8), saved; paste to replace" : "Private key (.p8 file's contents)", text: $draft.privateKey)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                note(AppStoreSettingsDraft.keyNote)
                if let error = model.error { ErrorLine(message: error) }
                Button {
                    Task {
                        let form = draft, from = opened
                        if await model.save({ form.apply(to: &$0, opened: from) }) { reopen() }
                    }
                } label: {
                    BusyLabel(title: "Save App Store", systemImage: "checkmark", busy: model.saving)
                }
                .disabled(draft == opened || model.saving || asking)
                if AppStoreSettingsDraft.hasKey(model.current) { connecting }
                AppStoreLinks(links: [
                    AppStoreAdmin.apiKeysLink, AppStoreAdmin.agreementsLink, AppStoreAdmin.appInfoLink(appId: appId),
                    AppStoreAdmin.notificationsHelpLink, AppStoreAdmin.reviewHelpLink,
                ])
            } label: {
                HStack {
                    Text("App Store")
                    Spacer()
                    if opened.enabled { Text("On").font(.footnote).foregroundStyle(.green) }
                }
            }
        }
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        TextField(title, text: text).textInputAutocapitalization(.never).autocorrectionDisabled()
    }

    private func note(_ text: String) -> some View { Text(text).font(.footnote).foregroundStyle(.secondary) }

    /// The form as the server has it now.
    private func reopen() {
        let fresh = AppStoreSettingsDraft(model.current)
        draft = fresh
        opened = fresh
    }

    /// "Connect to App Store Connect": the apps the API key can see, one of which the server is set up with.
    @ViewBuilder
    private var connecting: some View {
        if let connected {
            Label(AppStoreAdmin.connectedText(connected), systemImage: "checkmark.circle").font(.footnote).foregroundStyle(.green)
        } else {
            Button { Task { await ask() } } label: {
                BusyLabel(title: asking ? "Asking App Store Connect…" : "Connect to App Store Connect", systemImage: "link", busy: asking)
            }
            .disabled(asking || model.saving)
            if let listed {
                if listed.apps.isEmpty { note("The API key's team has no apps in App Store Connect.") }
                ForEach(listed.apps, id: \.appID) { app in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(app.name) (\(app.bundleID))").font(.subheadline.weight(.semibold))
                        note(AppStoreAdmin.appStatus(listed.notificationURL, app) + ".")
                        Button(AppStoreAdmin.useAppTitle(listed.notificationURL, app)) {
                            Task { await ask(app.bundleID, replacing: AppStoreAdmin.needsReplacing(listed.notificationURL, app)) }
                        }
                        .buttonStyle(.bordered)
                        .disabled(asking || model.saving)
                    }
                }
            }
        }
        if let error { ErrorLine(message: error) }
    }

    private func ask(_ bundleId: String = "", replacing: Bool = false) async {
        asking = true
        error = nil
        defer { asking = false }
        do {
            let response = try await model.setUpAppStore(bundleId: bundleId, replacing: replacing)
            if bundleId.isEmpty {
                listed = response
            } else {
                connected = response
                reopen()
            }
        } catch {
            self.error = AppStoreAdmin.message(for: error)
        }
    }
}

// MARK: - A person's subscriptions

@MainActor
final class ProfileMarketModel: ObservableObject {
    @Published private(set) var market: ProfileMarket?
    @Published private(set) var failed = false
    /// The subscription (or "subdomain") something is being asked about.
    @Published private(set) var busy: String?
    @Published private(set) var error: String?
    private var generation = 0

    func load(_ data: RellmDataSource?, userId: String) async {
        generation += 1
        let gen = generation
        guard let data else { return }
        do {
            let loaded = try await data.profileMarket(userId: userId)
            guard gen == generation else { return }
            market = loaded
            failed = loaded == nil
        } catch {
            if gen == generation { failed = market == nil }
        }
    }

    func act(_ id: String, _ data: RellmDataSource?, userId: String, _ work: (RellmDataSource) async throws -> Void) async {
        guard let data, busy == nil else { return }
        busy = id
        error = nil
        do { try await work(data) } catch { self.error = MarketAdmin.message(for: error) }
        await load(data, userId: userId)
        busy = nil
    }
}

/// What a person holds on the Market, on their profile: their subscriptions and their subdomain. Shown to them, and to the server's
/// admins, who may cancel a subscription or let the person have a subdomain without one.
struct ProfileMarketSection: View {
    let host: String
    let userId: String
    /// Whose request it is: the person's own account, or an admin's.
    let actor: RellmAccount
    let isSelf: Bool
    let isAdmin: Bool
    @EnvironmentObject private var session: NativeSession
    @StateObject private var model = ProfileMarketModel()
    @State private var canceling: ProfileSubscription?
    @State private var expanded = false

    private var data: RellmDataSource? { session.dataSource(host: host, account: actor.id) }

    var body: some View {
        DisclosureGroup("Subscriptions", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 12) {
                if let error = model.error { ErrorLine(message: error) }
                if let market = model.market {
                    if market.subscriptions.isEmpty { Text("No subscriptions.").font(.subheadline).foregroundStyle(.secondary) }
                    ForEach(market.subscriptions) { subscription($0) }
                    if let subdomain = market.subdomain, isAdmin || subdomain.enabled { subdomainRow(subdomain) }
                } else if model.failed {
                    HStack {
                        ErrorLine(message: "Couldn't load the subscriptions.")
                        Button("Try Again") { Task { await model.load(data, userId: userId) } }.buttonStyle(.bordered)
                    }
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        }
        .font(.subheadline)
        // Read only once it is opened, and again when something was bought.
        .task(id: "\(expanded) \(actor.id) \(userId) \(session.marketRevision)") { if expanded { await model.load(data, userId: userId) } }
        .confirmationDialog(
            "Cancel this subscription?", isPresented: Binding(get: { canceling != nil }, set: { if !$0 { canceling = nil } }),
            titleVisibility: .visible, presenting: canceling
        ) { subscription in
            Button("Cancel Subscription", role: .destructive) {
                Task { await model.act(subscription.id, data, userId: userId) { try await $0.cancelSubscription(id: subscription.id) } }
            }
            Button("Keep It", role: .cancel) {}
        } message: { subscription in
            Text(subscription.item.renewsAt.map { "It goes on until \(Self.date($0)), then ends." } ?? "It ends right away.")
        }
    }

    private static func date(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .omitted) }

    private func subscription(_ subscription: ProfileSubscription) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(subscription.title).font(.subheadline.weight(.semibold))
            Text(state(subscription)).font(.caption).foregroundStyle(.secondary)
            ForEach(Array(subscription.billing.enumerated()), id: \.offset) { _, billing in
                Text("\(Self.date(billing.date)) · \(billing.text)").font(.caption2).foregroundStyle(.secondary)
            }
            if subscription.canCancel {
                Button { canceling = subscription } label: {
                    BusyLabel(title: model.busy == subscription.id ? "Canceling…" : "Cancel Subscription", systemImage: "xmark", busy: model.busy == subscription.id)
                }
                .buttonStyle(.bordered)
                .disabled(model.busy != nil)
            } else if subscription.managedByApple {
                if isSelf {
                    BrowserLink("Manage in App Store", url: SubscriptionItem.appStoreManagementURL).buttonStyle(.bordered)
                } else {
                    Text("Billed by the App Store: only its owner can cancel it.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private func state(_ subscription: ProfileSubscription) -> String {
        switch subscription.item.state {
        case .active: return "Active" + (subscription.item.renewsAt.map { " · renews \(Self.date($0))" } ?? "")
        case .endsAtRenewal:
            let until = subscription.item.renewsAt.map { " until \(Self.date($0))" } ?? ""
            return "Canceled: service continues\(until)." + (isSelf && !subscription.item.billedByApple ? " Resume it on the Market page any time before then at no charge." : "")
        case .canceled:
            return "Canceled" + (subscription.canceledAt.map { " \(Self.date($0))" } ?? "") + (subscription.endedAt.map { " · service ended \(Self.date($0))" } ?? "")
        }
    }

    private func subdomainRow(_ subdomain: ProfileSubdomain) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Rellm Subdomain").font(.subheadline.weight(.semibold))
            Text("Address: \(subdomain.address ?? "None")").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            Text(subdomain.why).font(.caption).foregroundStyle(.secondary)
            if isAdmin {
                Button {
                    Task { await model.act("subdomain", data, userId: userId) { _ = try await $0.setSubdomain(userId: userId, enabled: !subdomain.grantedByAdmin) } }
                } label: {
                    BusyLabel(title: subdomain.adminActionTitle, systemImage: "globe", busy: model.busy == "subdomain")
                }
                .buttonStyle(.bordered)
                .disabled(model.busy != nil)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}
