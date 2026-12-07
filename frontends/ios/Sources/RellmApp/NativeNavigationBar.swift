import SwiftUI

/// Sizes of the bottom bar, and where that puts things the page needs to know about (`NativeLayout`).
enum NavBarMetrics {
    /// Height of the tab strip and of the Login/Profiles button beside it.
    static let rowHeight: CGFloat = 56
    static let gap: CGFloat = 8
    static let horizontalPadding: CGFloat = 12
    static let accountsWidth: CGFloat = 76

    /// Space under the bar: floats just above the home indicator, a little off the edge without one.
    static func bottomPadding(safeBottom: CGFloat) -> CGFloat { max(safeBottom - 10, 10) }

    /// Where the bar's top edge is, from the bottom of the screen.
    static func top(safeBottom: CGFloat) -> CGFloat { bottomPadding(safeBottom: safeBottom) + rowHeight }

    static func layout(safeBottom: CGFloat) -> NativeLayout {
        let top = top(safeBottom: safeBottom)
        // The Accounts panel's bottom edge overlaps the button's top by a point, as the web panel does its toggle.
        return NativeLayout(bottom: top, panelBottom: top - 1, panelRight: horizontalPadding)
    }
}

/// The Liquid Glass bar at the bottom: the server's tabs in a scrolling strip (it scrolls when there are more tabs
/// than fit), and beside it a fixed Login/Profiles button that opens the web app's Accounts panel.
struct NativeNavigationBar: View {
    let items: [AppTabItem]
    @Binding var selection: String
    let palette: BrandPalette
    let dark: Bool
    /// The selected tab's page: what its Accounts panel is doing, and the way to press its button.
    @ObservedObject var shell: PageShell

    var body: some View {
        GlassGroup(spacing: NavBarMetrics.gap) {
            HStack(spacing: NavBarMetrics.gap) {
                TabStrip(items: items, selection: $selection, palette: palette, dark: dark)
                AccountsButton(shell: shell, palette: palette)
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
                    .padding(.horizontal, 6)
                    // Few tabs sit in the middle of the strip; many scroll.
                    .frame(minWidth: proxy.size.width)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .clipShape(Capsule())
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
            .frame(minWidth: 64, minHeight: 46)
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

/// Opens and closes the web app's Accounts panel. Reads "Login" until someone is signed in, then "Profiles".
private struct AccountsButton: View {
    @ObservedObject var shell: PageShell
    let palette: BrandPalette

    var body: some View {
        let open = shell.accountsOpen
        Button {
            shell.toggleAccounts()
        } label: {
            VStack(spacing: 2) {
                Image(systemName: shell.signedIn ? "person.crop.circle.fill" : "person.crop.circle")
                    .font(.system(size: 22))
                    .frame(height: 26)
                Text(shell.signedIn ? "Profiles" : "Login")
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
        .accessibilityLabel(shell.signedIn ? "Profiles" : "Login")
        .accessibilityAddTraits(open ? .isSelected : [])
    }
}
