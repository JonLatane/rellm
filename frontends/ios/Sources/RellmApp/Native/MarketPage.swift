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
/// subscriptions. Buying opens the server's web checkout.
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
        if !status.stripeConfigured { return "This server isn't set up to take payments yet." }
        return nil
    }

    /// Whether the cards on screen are the current server's and loaded.
    private var catalogReady: Bool { catalogHost == host && !isLoading }

    /// Whether `product` can be bought: its catalog is the shown server's and loaded, and the server takes orders. Without
    /// payments set up, a canceled-but-paid-for subscription can still be resumed -- that needs no checkout.
    func canBuy(_ product: MarketProductItem) -> Bool {
        // Not before the subscriptions are known: buying a product whose canceled subscription is waiting restores that
        // one at *its* terms, and the reader must be shown them first.
        guard catalogReady, subscriptionsLoaded, status?.enabled ?? true else { return false }
        if status?.stripeConfigured ?? true { return true }
        return resumable(product) != nil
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

    /// Starts a purchase: the checkout page to open, or `nil` (with `message` saying why, or that a subscription resumed).
    /// `confirmed` is the restore the reader approved the terms of, if this purchase is one.
    func buy(_ product: MarketProductItem, confirmed: ResumeRequest? = nil) async -> URL? {
        // Only from the catalog of the server shown, once it has loaded: ids are per server.
        let buyingHost = host
        guard canBuy(product), catalogHost == buyingHost, let buyer = account else { return nil }
        // What was approved was one account's subscription: another account (the first one signed out meanwhile) isn't it.
        if let confirmed, confirmed.accountId != buyer.id {
            // Refresh first (it clears the message), then say why nothing was bought.
            await reload()
            message = "The account changed. Review the subscription and try again."
            return nil
        }
        // The RPC acts as exactly this account, never another one that happens to be active by then.
        guard let data = session.dataSource(host: buyingHost, account: buyer.id) else { return nil }
        buyingId = product.id
        defer { buyingId = nil }
        do {
            // The server restores a canceled subscription *instead of* checking out, at that subscription's terms. Look
            // again right before asking: what restores must be what the reader approved (nothing, for a new purchase).
            let fresh = try await data.mySubscriptions()
            // The reader may have switched server or account while that was in flight: nothing below is theirs to see then.
            guard await stillBuying(on: buyingHost, as: buyer.id) else { return nil }
            let current = fresh.resumable(forProduct: product.id)
            if current != confirmed?.subscription {
                subscriptions = fresh.filter { $0.state != .canceled }
                message = current == nil
                    ? "Your subscription changed. Try again."
                    : "You have a canceled subscription to this. Review its terms and resume it."
                return nil
            }
            let outcome = try await data.startPurchase(productId: product.id)
            switch outcome {
            case .checkout(let url):
                // A checkout page for a selection the reader has left isn't opened over the new one.
                return await stillBuying(on: buyingHost, as: buyer.id) ? url : nil
            case .resumed:
                // Refresh first (it clears the message), then say so.
                await reload()
                message = "Your subscription is active again."
                return nil
            case .invalid:
                message = "The server didn't send a checkout page. Try again later."
                return nil
            }
        } catch let error as RPCError {
            message = Self.message(for: error)
            return nil
        } catch {
            message = "Couldn't start the purchase. Check your connection and try again."
            return nil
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
        case "payments_not_configured", "stripe_not_configured": return "This server isn't set up to take payments yet."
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
        MarketContent(model: holder.model(session: session))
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
    }
}

private struct MarketContent: View {
    @ObservedObject var model: MarketModel
    @EnvironmentObject private var session: NativeSession
    @State private var checkout: WebLink?
    /// A subscription the reader asked to restore, awaiting their confirmation of its terms.
    @State private var resuming: ResumeRequest?
    /// Whether this page is on screen: a checkout that finishes starting after the reader has left isn't opened over
    /// whatever they went to.
    @State private var isShown = false
    @Environment(\.tabIsSelected) private var tabIsSelected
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
                Text("Products").font(.title3.weight(.bold))
                products(model)
            }
            .padding(12)
        }
        .contentMargins(.bottom, barInset, for: .scrollContent)
        .contentMargins(.bottom, barInset, for: .scrollIndicators)
        .refreshable { await model.reload() }
        .onChange(of: tabIsSelected, initial: true) { _, selected in isShown = selected }
        .task { await model.reload() }
        .onChange(of: session.book.feedContext) { _, _ in Task { await model.reload() } }
        .onChange(of: model.host) { _, _ in Task { await model.reload() } }
        .sheet(item: $checkout, onDismiss: { Task { await model.reload() } }) { SafariView(url: $0.url).ignoresSafeArea() }
        .confirmationDialog(
            "Resume this subscription?", isPresented: Binding(get: { resuming != nil }, set: { if !$0 { resuming = nil } }),
            titleVisibility: .visible, presenting: resuming
        ) { request in
            Button("Resume · \(request.subscription.price)") {
                Task {
                    if let url = await model.buy(request.product, confirmed: request), isShown { checkout = WebLink(url: url) }
                }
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
            ForEach(model.products) { product in
                ProductCard(
                    product: product, signedIn: model.account != nil, canBuy: model.canBuy(product), buying: model.buyingId == product.id,
                    resumable: model.resumable(product),
                    buy: {
                        // Restoring a canceled subscription restarts billing at *its* terms: say what they are first.
                        if let subscription = model.resumable(product) {
                            guard let account = model.account else { return }
                            resuming = ResumeRequest(product: product, subscription: subscription, accountId: account.id)
                            return
                        }
                        Task {
                            if let url = await model.buy(product), isShown { checkout = WebLink(url: url) }
                        }
                    },
                    signIn: { withAnimation(.smooth) { session.accountsOpen = true } },
                    openOnWeb: { if let url = ServerEndpoint(model.host)?.url(path: "/market") { checkout = WebLink(url: url) } })
            }
        }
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
    let buy: () -> Void
    let signIn: () -> Void
    let openOnWeb: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: product.kind.systemImage).font(.title2).foregroundStyle(theme.accent).frame(width: 34)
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
        if product.soldOut {
            Text("Sold out").font(.subheadline).foregroundStyle(.secondary)
        } else if product.needsWebForm {
            Button("Set up on the web", action: openOnWeb).buttonStyle(.bordered)
        } else if !signedIn {
            Button("Sign in to buy", action: signIn).buttonStyle(.bordered)
        } else {
            Button(action: buy) {
                if buying { ProgressView() } else { Text(resumable == nil ? "Buy" : "Resume") }
            }
            .buttonStyle(.borderedProminent)
            .disabled(buying || !canBuy)
        }
    }
}

struct SubscriptionRow: View {
    let item: SubscriptionItem
    @Environment(\.appTheme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.kind.systemImage).foregroundStyle(theme.accent).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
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
