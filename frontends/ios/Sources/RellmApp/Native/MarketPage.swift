import SafariServices
import SwiftUI

/// A web page shown in the system's in-app browser (Safari's own view: the person sees the real address and padlock).
/// Checkout happens only here: the app never sees card details.
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

struct WebLink: Identifiable {
    let url: URL
    var id: URL { url }
}

/// A server's Market: its products (storage, AI access, access, a subdomain, hosting), and the reader's own
/// subscriptions. Buying goes through the App Store (StoreKit): the server prepares each purchase and the app gives it
/// the signed transaction afterwards (`AppStorePurchases`).
@MainActor
final class MarketModel: ObservableObject {
    @Published private(set) var products: [MarketProductItem] = []
    @Published private(set) var subscriptions: [SubscriptionItem] = []
    /// Whether the reader's subscriptions loaded: without them a purchase can't tell a new one from restoring a canceled one.
    @Published private(set) var subscriptionsLoaded = false
    @Published private(set) var isLoading = false
    @Published private(set) var failed = false
    @Published private(set) var buyingId: String?
    @Published var message: String?
    /// The server shown. Changing it empties the catalog at once: nothing from the old server can be bought on the new one.
    @Published var host: String {
        didSet {
            guard oldValue != host else { return }
            catalogHost = nil
            products = []
            subscriptions = []
            subscriptionsLoaded = false
            status = nil
            message = nil
            failed = false
        }
    }
    /// Whose catalog `products` is (nil until it has loaded): a purchase is only started from a catalog of the host shown.
    @Published private(set) var catalogHost: String?
    /// Whether the server's Market is open and can take payments, once known.
    @Published private(set) var status: RellmDataSource.MarketStatus?

    private let session: NativeSession
    private var generation = 0

    init(session: NativeSession) {
        self.session = session
        self.host = session.mainHost
    }

    var account: RellmAccount? { session.book.activeRellmAccount(on: host) }

    /// Why buying isn't offered on this server right now, if it isn't.
    var unavailableReason: String? {
        guard let status else { return nil }
        if !status.enabled { return "This server's Market is closed." }
        if !status.appleConfigured { return "This server doesn't sell through the App Store yet." }
        return nil
    }

    /// Whether the cards on screen are the current server's and loaded.
    private var catalogReady: Bool { catalogHost == host && !isLoading }

    /// Whether `product` can be bought: its catalog is the shown server's and loaded, and either the server sells it through
    /// the App Store or a canceled-but-paid-for subscription to it can be resumed (that needs no new purchase).
    func canBuy(_ product: MarketProductItem) -> Bool {
        // Not before the subscriptions are known: buying a product whose canceled subscription is waiting restores that
        // one at *its* terms, and the reader must be shown them first.
        guard catalogReady, subscriptionsLoaded, !product.delisted, status?.enabled ?? true else { return false }
        if resumable(product) != nil { return true }
        return product.soldInApp && (status?.appleConfigured ?? true)
    }

    /// The App Store subscription to `product` the reader already has, if any: it is managed in the App Store.
    func appleSubscription(_ product: MarketProductItem) -> SubscriptionItem? {
        subscriptions.appleSubscription(forProduct: product.id)
    }

    /// The canceled-but-still-paid subscription to `product`, if any: buying it again restores that subscription, with
    /// *its* price and renewal date, not the catalog's.
    func resumable(_ product: MarketProductItem) -> SubscriptionItem? {
        subscriptions.resumable(forProduct: product.id)
    }

    func reload() async {
        generation += 1
        let gen = generation
        let loadingHost = host
        guard let data = session.dataSource(host: loadingHost) else { return }
        isLoading = true
        failed = false
        message = nil
        async let marketStatus = data.marketStatus()
        do {
            let loaded = try await data.products()
            guard gen == generation else { return }
            products = loaded
            catalogHost = loadingHost
        } catch {
            guard gen == generation else { return }
            products = []
            failed = true
        }
        // Subscriptions only mean something to someone signed in; a failure here just leaves the list out.
        if account != nil {
            let subs = try? await data.mySubscriptions()
            if gen == generation {
                subscriptions = (subs ?? []).filter { $0.state != .canceled }
                subscriptionsLoaded = subs != nil
                // Buying waits for them (see `canBuy`): without saying so, the buttons would just be grey.
                if subs == nil { message = "Couldn't load your subscriptions, so buying is paused. Pull down to try again." }
            }
        } else if gen == generation {
            subscriptions = []
            subscriptionsLoaded = true
        }
        let loadedStatus = await marketStatus
        if gen == generation {
            status = loadedStatus
            isLoading = false
        }
        await session.reload()
    }

    /// Buys `product` with the App Store, or -- when `confirmed` is a canceled subscription the reader approved the terms of --
    /// resumes that subscription. `message` says how it went.
    func buy(_ product: MarketProductItem, confirmed: ResumeRequest? = nil) async {
        // Only from the catalog of the server shown, once it has loaded: ids are per server.
        let buyingHost = host
        guard canBuy(product), catalogHost == buyingHost, let buyer = account else { return }
        // What was approved was one account's subscription: another account (the first one signed out meanwhile) isn't it.
        if let confirmed, confirmed.accountId != buyer.id {
            // Refresh first (it clears the message), then say why nothing was bought.
            await reload()
            message = "The account changed. Review the subscription and try again."
            return
        }
        // The RPC acts as exactly this account, never another one that happens to be active by then.
        guard let data = session.dataSource(host: buyingHost, account: buyer.id) else { return }
        buyingId = product.id
        defer { buyingId = nil }
        do {
            // The server restores a canceled subscription *instead of* a new purchase, at that subscription's terms. Look
            // again right before asking: what restores must be what the reader approved (nothing, for a new purchase).
            let fresh = try await data.mySubscriptions()
            // The reader may have switched server or account while that was in flight: nothing below is theirs to see then.
            guard await stillBuying(on: buyingHost, as: buyer.id) else { return }
            let current = fresh.resumable(forProduct: product.id)
            if current != confirmed?.subscription {
                subscriptions = fresh.filter { $0.state != .canceled }
                message = current == nil
                    ? "Your subscription changed. Try again."
                    : "You have a canceled subscription to this. Review its terms and resume it."
                return
            }
            if confirmed != nil {
                // Resuming an earlier (web-billed) subscription takes no payment: the server just turns billing back on.
                guard case .resumed = try await data.startPurchase(productId: product.id) else {
                    message = "Couldn't resume the subscription. Try again later."
                    return
                }
                await reload()
                message = "Your subscription is active again."
                return
            }
            guard product.soldInApp else {
                message = "That isn't sold in the app."
                return
            }
            // The App Store would charge the reader again for a product they already hold; send them to manage it instead.
            if fresh.appleSubscription(forProduct: product.id) != nil {
                subscriptions = fresh.filter { $0.state != .canceled }
                message = "You already have this through the App Store. Manage it in your App Store subscription settings."
                return
            }
            guard case .apple(let purchase) = try await data.startPurchase(productId: product.id, provider: .apple) else {
                message = "The server couldn't start an App Store purchase. Try again later."
                return
            }
            // The App Store's own sheet shows the price and takes the payment; nothing is charged before the reader confirms it.
            guard await stillBuying(on: buyingHost, as: buyer.id) else { return }
            let outcome = await session.purchases.buy(purchase, host: buyingHost, accountId: buyer.id)
            // Refresh first (it clears the message), then say how it went.
            switch outcome {
            case .purchased:
                await reload()
                message = "Thank you! Your purchase is active."
            case .paidServerPending:
                message = "Your purchase went through with the App Store. It will show up here as soon as the server can be reached."
            case .paidServerRejected:
                message = "The App Store charged you, but the server couldn't apply this purchase. Ask Apple for a refund (reportaproblem.apple.com) or contact the server's admin."
            case .alreadySubscribed:
                message = "Your Apple Account already has this product, from an earlier purchase or another Rellm account. Nothing new was charged."
            case .cancelled:
                break
            case .pending:
                message = "Your purchase is waiting for approval. It will show up here once it is approved."
            case .productUnavailable:
                message = "The App Store doesn't offer this product yet. Try again later."
            case .failed:
                message = "The purchase didn't go through. Nothing was charged."
            }
        } catch let error as RPCError {
            message = Self.message(for: error)
        } catch {
            message = "Couldn't start the purchase. Check your connection and try again."
        }
    }

    /// Whether the server shown and the account acting on it are still the ones a purchase began with.
    /// The account is read from the account service itself, not `session.book` (which lags a change until it reloads).
    private func stillBuying(on buyingHost: String, as accountId: String) async -> Bool {
        let book = await session.accounts.book
        // Checked after the hop: the picker may have moved on while it ran.
        guard host == buyingHost else { return false }
        return book.activeRellmAccount(on: buyingHost)?.id == accountId
    }

    private static func message(for error: RPCError) -> String {
        switch error.message {
        case "sold_out", "product_sold_out": return "That one is sold out."
        case "payments_not_configured", "stripe_not_configured", "apple_not_configured":
            return "This server isn't set up to take payments yet."
        case "product_not_sold_in_app_store": return "That isn't sold in the app."
        case "manage_in_app_store": return "That subscription is managed in your App Store subscription settings."
        case "market_disabled": return "This server's Market is closed."
        default: return "Couldn't start the purchase."
        }
    }
}

struct MarketPage: View {
    @EnvironmentObject private var session: NativeSession
    @StateObject private var holder = Holder()

    var body: some View {
        // The model is held (it needs the session); the content observes it, so what it publishes redraws the page.
        MarketContent(model: holder.model(session: session), admin: holder.adminModel(session: session))
    }

    @MainActor
    final class Holder: ObservableObject {
        private var created: MarketModel?
        func model(session: NativeSession) -> MarketModel {
            if let created { return created }
            let model = MarketModel(session: session)
            created = model
            return model
        }

        private var createdAdmin: MarketAdminModel?
        func adminModel(session: NativeSession) -> MarketAdminModel {
            if let createdAdmin { return createdAdmin }
            let model = MarketAdminModel(session: session)
            createdAdmin = model
            return model
        }
    }
}

private struct MarketContent: View {
    @ObservedObject var model: MarketModel
    /// What an admin of the server shown can do; empty for anyone else.
    @ObservedObject var admin: MarketAdminModel
    @State private var editing: ProductFormRequest?
    @EnvironmentObject private var session: NativeSession
    @State private var checkout: WebLink?
    /// A subscription the reader asked to restore, awaiting their confirmation of its terms.
    @State private var resuming: ResumeRequest?
    @Environment(\.barInset) private var barInset
    @Environment(\.appTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if session.activeRellmServers.count > 1 { serverPicker(model) }
                if let reason = model.unavailableReason {
                    Label(reason, systemImage: "exclamationmark.circle").font(.footnote).padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.wash, in: RoundedRectangle(cornerRadius: 10))
                }
                if let message = model.message {
                    Label(message, systemImage: "info.circle").font(.footnote).padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.wash, in: RoundedRectangle(cornerRadius: 10))
                }
                if !model.subscriptions.isEmpty {
                    Text("Your Subscriptions").font(.title3.weight(.bold))
                    ForEach(model.subscriptions) { SubscriptionRow(item: $0) }
                }
                if admin.actor != nil {
                    MarketAdminBar(admin: admin) { editing = ProductFormRequest() }
                    adminProducts
                } else {
                    Text("Products").font(.title3.weight(.bold))
                    products(model)
                }
            }
            .padding(12)
        }
        .reportsScroll()
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .refreshable { await reload() }
        .onChange(of: session.marketRevision) { _, _ in Task { await reload() } }
        .task { await reload() }
        // Another server picked, or the reader switched accounts on the one shown (not on some other one).
        .onChange(of: [model.host] + session.book.context(for: FeedSource(kind: .rellm, host: model.host))) { _, _ in
            Task { await reload() }
        }
        .sheet(item: $editing) { ProductFormSheet(admin: admin, request: $0) }
        .sheet(item: $checkout, onDismiss: { Task { await model.reload() } }) { SafariView(url: $0.url).ignoresSafeArea() }
        .confirmationDialog(
            "Resume this subscription?", isPresented: Binding(get: { resuming != nil }, set: { if !$0 { resuming = nil } }),
            titleVisibility: .visible, presenting: resuming
        ) { request in
            Button("Resume · \(request.subscription.price)") {
                Task { await model.buy(request.product, confirmed: request) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { request in
            Text(request.message)
        }
    }

    private func serverPicker(_ model: MarketModel) -> some View {
        Picker("Server", selection: Binding(get: { model.host }, set: { model.host = $0 })) {
            ForEach(session.activeRellmServers, id: \.self) { Text($0).tag($0) }
        }
        .pickerStyle(.menu)
    }

    @ViewBuilder
    private func products(_ model: MarketModel) -> some View {
        if model.isLoading && model.products.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding()
        } else if model.failed {
            ContentUnavailableView {
                Label("Couldn't load the market", systemImage: "cart")
            } actions: {
                Button("Try Again") { Task { await model.reload() } }
            }
        } else if model.products.isEmpty {
            ContentUnavailableView("Nothing for sale", systemImage: "cart", description: Text("This server has no products listed."))
        } else {
            ForEach(model.products) { card($0) }
        }
    }

    /// What the page shows, and (for an admin) what they can do with it.
    private func reload() async {
        let model = model
        async let catalog: Void = model.reload()
        await admin.load(host: model.host, account: model.account)
        await catalog
    }

    /// Every kind of product, delisted ones too, each with the admin's controls.
    private var adminProducts: some View {
        ForEach(MarketAdmin.sections(admin.products)) { section in
            HStack {
                Text(section.title).font(.title3.weight(.bold))
                Spacer()
                Button { editing = ProductFormRequest(type: section.type) } label: { Image(systemName: "plus.circle") }
                    .accessibilityLabel("New \(section.title) product")
            }
            if section.products.isEmpty {
                Text("You have not added any products of this type yet.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(section.products, id: \.id) { product in
                card(MarketAdapter.product(product))
                MarketAdminControls(admin: admin, product: product) { editing = ProductFormRequest(existing: product) }
            }
        }
    }

    private func card(_ product: MarketProductItem) -> some View {
        ProductCard(
            product: product, signedIn: model.account != nil, canBuy: model.canBuy(product), buying: model.buyingId == product.id,
            resumable: model.resumable(product), appleSubscription: model.appleSubscription(product),
            buy: {
                // Restoring a canceled subscription restarts billing at *its* terms: say what they are first.
                if let subscription = model.resumable(product) {
                    guard let account = model.account else { return }
                    resuming = ResumeRequest(product: product, subscription: subscription, accountId: account.id)
                    return
                }
                Task { await model.buy(product) }
            },
            signIn: { withAnimation(Motion.panel) { session.accountsOpen = true } },
            openOnWeb: { if let url = ServerEndpoint(model.host)?.url(path: "/market") { checkout = WebLink(url: url) } })
    }
}

/// A canceled subscription the reader may restore, and what restoring it means.
struct ResumeRequest: Identifiable {
    let product: MarketProductItem
    let subscription: SubscriptionItem
    /// The account whose subscription it is, and whose terms were shown.
    let accountId: String
    var id: String { subscription.id }

    var message: String {
        var text = "Automatic billing starts again at \(subscription.price), the price you subscribed at."
        if let renews = subscription.renewsAt {
            text += " It renews on \(renews.formatted(date: .abbreviated, time: .omitted))."
        }
        return text
    }
}

struct ProductCard: View {
    let product: MarketProductItem
    let signedIn: Bool
    /// The catalog on screen is the current server's, loaded, and the server takes orders.
    let canBuy: Bool
    let buying: Bool
    /// The canceled subscription this card's Buy would restore instead of starting a purchase.
    var resumable: SubscriptionItem?
    /// The reader's running App Store subscription to this product, if any: managed in the App Store.
    var appleSubscription: SubscriptionItem?
    let buy: () -> Void
    let signIn: () -> Void
    let openOnWeb: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: product.kind.systemImage).font(.title2).foregroundStyle(theme.anchor).frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(product.title).font(.headline)
                    if !product.summary.isEmpty { Text(product.summary).font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            HStack {
                if let resumable {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(resumable.price).font(.title3.weight(.semibold))
                        Text("your current price").font(.caption2).foregroundStyle(.secondary)
                    }
                } else {
                    Text(product.price).font(.title3.weight(.semibold))
                }
                Spacer()
                action
            }
            if let available = product.available {
                Text("\(max(0, available - product.sold)) of \(available) left").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var action: some View {
        if product.delisted {
            Text("Delisted").font(.subheadline).foregroundStyle(.secondary)
        } else if product.soldOut {
            Text("Sold out").font(.subheadline).foregroundStyle(.secondary)
        } else if product.needsWebForm {
            Button("Set up on the web", action: openOnWeb).buttonStyle(.bordered)
        } else if appleSubscription != nil {
            Link("Manage in App Store", destination: SubscriptionItem.appStoreManagementURL).buttonStyle(.bordered)
        } else if !signedIn {
            Button("Sign in to buy", action: signIn).buttonStyle(.bordered)
        } else if !product.soldInApp && resumable == nil {
            Text("Not sold in the app").font(.subheadline).foregroundStyle(.secondary)
        } else {
            Button(action: buy) {
                if buying { ProgressView() } else { Text(resumable == nil ? "Buy" : "Resume") }
            }
            .brandProminent()
            .disabled(buying || !canBuy)
        }
    }
}

struct SubscriptionRow: View {
    let item: SubscriptionItem
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.kind.systemImage).foregroundStyle(theme.anchor).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if item.billedByApple {
                // Billed and cancelled by the App Store, never by the server.
                Link("Manage", destination: SubscriptionItem.appStoreManagementURL).font(.caption.weight(.semibold))
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts = [item.stateText, item.price]
        if let renews = item.renewsAt {
            parts.append("\(item.state == .active ? "renews" : "ends") \(renews.formatted(date: .abbreviated, time: .omitted))")
        }
        return parts.joined(separator: " · ")
    }
}
