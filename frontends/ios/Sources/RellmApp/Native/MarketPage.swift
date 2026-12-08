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
    @Published private(set) var isLoading = false
    @Published private(set) var failed = false
    @Published private(set) var buyingId: String?
    @Published var message: String?
    @Published var host: String

    private let session: NativeSession
    private var generation = 0

    init(session: NativeSession) {
        self.session = session
        self.host = session.mainHost
    }

    var account: RellmAccount? { session.book.activeRellmAccount(on: host) }

    func reload() async {
        generation += 1
        let gen = generation
        guard let data = session.dataSource(host: host) else { return }
        isLoading = true
        failed = false
        message = nil
        do {
            let loaded = try await data.products()
            guard gen == generation else { return }
            products = loaded
        } catch {
            guard gen == generation else { return }
            products = []
            failed = true
        }
        // Subscriptions only mean something to someone signed in; a failure here just leaves the list out.
        if account != nil {
            let subs = (try? await data.mySubscriptions()) ?? []
            if gen == generation { subscriptions = subs.filter { $0.state != .canceled } }
        } else if gen == generation {
            subscriptions = []
        }
        if gen == generation { isLoading = false }
        await session.reload()
    }

    /// Starts a purchase: the checkout page to open, or `nil` (with `message` saying why).
    func buy(_ product: MarketProductItem) async -> URL? {
        guard let data = session.dataSource(host: host), account != nil else { return nil }
        buyingId = product.id
        defer { buyingId = nil }
        do {
            if let url = try await data.checkoutURL(productId: product.id) { return url }
            // No checkout: an earlier subscription was resumed.
            message = "Your subscription is active again."
            await reload()
            return nil
        } catch let error as RPCError {
            message = Self.message(for: error)
            return nil
        } catch {
            message = "Couldn't start the purchase. Check your connection and try again."
            return nil
        }
    }

    private static func message(for error: RPCError) -> String {
        switch error.message {
        case "sold_out", "product_sold_out": return "That one is sold out."
        case "payments_not_configured": return "This server isn't set up to take payments yet."
        default: return "Couldn't start the purchase."
        }
    }
}

struct MarketPage: View {
    @EnvironmentObject private var session: NativeSession
    @StateObject private var holder = Holder()
    @State private var checkout: WebLink?
    @Environment(\.barInset) private var barInset
    @Environment(\.appTheme) private var theme

    var body: some View {
        let model = holder.model(session: session)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if session.activeRellmServers.count > 1 { serverPicker(model) }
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
        .task { await model.reload() }
        .onChange(of: session.book.feedContext) { _, _ in Task { await model.reload() } }
        .onChange(of: model.host) { _, _ in Task { await model.reload() } }
        .sheet(item: $checkout, onDismiss: { Task { await model.reload() } }) { SafariView(url: $0.url).ignoresSafeArea() }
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
                    product: product, signedIn: model.account != nil, buying: model.buyingId == product.id,
                    buy: {
                        Task {
                            if let url = await model.buy(product) { checkout = WebLink(url: url) }
                        }
                    },
                    signIn: { withAnimation(.smooth) { session.accountsOpen = true } },
                    openOnWeb: { if let url = ServerEndpoint(model.host)?.url(path: "/market") { checkout = WebLink(url: url) } })
            }
        }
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

struct ProductCard: View {
    let product: MarketProductItem
    let signedIn: Bool
    let buying: Bool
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
                Text(product.price).font(.title3.weight(.semibold))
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
                if buying { ProgressView() } else { Text("Buy") }
            }
            .buttonStyle(.borderedProminent)
            .disabled(buying)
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
