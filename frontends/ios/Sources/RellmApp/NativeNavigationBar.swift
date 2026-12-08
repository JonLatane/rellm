import SwiftUI

/// Sizes of the bottom bar, and where that puts the content above it.
enum NavBarMetrics {
    /// Height of the tab strip and of the Login/Profiles button beside it.
    static let rowHeight: CGFloat = 56
    static let gap: CGFloat = 8
    static let horizontalPadding: CGFloat = 12
    static let accountsWidth: CGFloat = 76

    /// Space under the bar. It sits close to the bottom edge, following the screen's corner as the system tab bar does:
    /// only a little of the home indicator's area (`safeBottom`, 34 pt on a phone with one) is left under it.
    static func bottomPadding(safeBottom: CGFloat) -> CGFloat { max(safeBottom - 22, 6) }

    /// Where the bar's top edge is, from the bottom of the screen.
    static func top(safeBottom: CGFloat) -> CGFloat { bottomPadding(safeBottom: safeBottom) + rowHeight }
}

/// The Liquid Glass bar at the bottom: the server's tabs in a scrolling strip (it scrolls when there are more tabs
/// than fit), and beside it a fixed Login/Profiles button that opens the Accounts panel.
struct NativeNavigationBar: View {
    let items: [AppTabItem]
    @Binding var selection: String
    let palette: BrandPalette
    let dark: Bool
    /// Whether the Accounts panel is open, whether anyone is signed in, and the way to press the button.
    let accountsOpen: Bool
    let signedIn: Bool
    let toggleAccounts: () -> Void

    var body: some View {
        GlassGroup(spacing: NavBarMetrics.gap) {
            HStack(spacing: NavBarMetrics.gap) {
                TabStrip(items: items, selection: $selection, palette: palette, dark: dark)
                AccountsButton(open: accountsOpen, signedIn: signedIn, toggle: toggleAccounts, palette: palette)
            }
        }
        .padding(.horizontal, NavBarMetrics.horizontalPadding)
    }
}

private struct TabStrip: View {
    let items: [AppTabItem]
    @Binding var selection: String
    let palette: BrandPalette
    let dark: Bool

    var body: some View {
        GeometryReader { proxy in
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(items) { item in
                            tabButton(item).id(item.id)
                        }
                    }
                    .padding(.horizontal, 8)
                    // Few tabs sit in the middle of the strip; many scroll.
                    .frame(minWidth: proxy.size.width)
                    // A horizontal ScrollView puts its content at the top; fill the strip's height so the tabs (and the
                    // selected one's highlight) sit centered with the same inset on every side.
                    .frame(height: NavBarMetrics.rowHeight)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .clipShape(Capsule())
                // Tabs scrolled past the ends fade out instead of being cut off flat.
                .mask(
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 14)
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 14)
                    })
                .onChange(of: selection) { _, id in
                    withAnimation(.smooth) { reader.scrollTo(id, anchor: .center) }
                }
            }
        }
        .frame(height: NavBarMetrics.rowHeight)
        .glassSurface(in: Capsule())
    }

    private func tabButton(_ item: AppTabItem) -> some View {
        let selected = item.id == selection
        return Button {
            selection = item.id
        } label: {
            VStack(spacing: 2) {
                icon(item)
                    .frame(width: 28, height: 26)
                Text(item.title)
                    .font(.caption2)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 64, minHeight: NavBarMetrics.rowHeight - 10)
            .background {
                if selected { Capsule().fill(palette.tint.color.opacity(0.18)) }
            }
            .foregroundStyle(selected ? palette.tint.color : Color.primary)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func icon(_ item: AppTabItem) -> some View {
        if let image = (dark ? item.darkImage : nil) ?? item.image {
            // Every icon is drawn at one size, whatever it is (`TabIconRenderer` made them all the same square).
            Image(uiImage: image).renderingMode(.original).resizable().scaledToFit()
        } else {
            Image(systemName: item.systemImage).font(.system(size: 21))
        }
    }
}

/// Opens and closes the Accounts panel. Reads "Login" until someone is signed in, then "Profiles".
private struct AccountsButton: View {
    let open: Bool
    let signedIn: Bool
    let toggle: () -> Void
    let palette: BrandPalette

    var body: some View {
        Button {
            toggle()
        } label: {
            VStack(spacing: 2) {
                Image(systemName: signedIn ? "person.crop.circle.fill" : "person.crop.circle")
                    .font(.system(size: 22))
                    .frame(height: 26)
                Text(signedIn ? "Profiles" : "Login")
                    .font(.caption2)
                    .lineLimit(1)
            }
            .frame(width: NavBarMetrics.accountsWidth, height: NavBarMetrics.rowHeight)
            .background {
                if open { Capsule().fill(palette.tint.color.opacity(0.18)).padding(5) }
            }
            .foregroundStyle(open ? palette.tint.color : Color.primary)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassSurface(in: Capsule(), interactive: true)
        .accessibilityLabel(signedIn ? "Profiles" : "Login")
        .accessibilityAddTraits(open ? .isSelected : [])
    }
}
