import SwiftUI

// What a server refused, in a card at the top right of the page -- under its top bar, and beside the Duo's control strip or the
// sidebar -- wherever the page is scrolled to. The view that asked says what went wrong (`reportsError`); the page, sheet or panel it
// is in shows it (`errorPopoverHost`: every tab's page, every page pushed over one and the popovers have one; a sheet needs its own,
// `errorPopover`, or the card would be drawn on the page behind it).
//
// `ErrorLine` stays for what belongs in its place: a page or list that couldn't be loaded (with its "Try Again"), and what is wrong
// with one field.

/// The error a page is showing (the latest one reported on it).
@MainActor
final class ErrorNotices: ObservableObject {
    struct Notice {
        /// Whose it is: only that view's own next try clears it.
        let id: UUID
        let message: String
        let retry: (() -> Void)?
        let onDismiss: (() -> Void)?
    }

    @Published private(set) var current: Notice?

    func report(_ notice: Notice) { current = notice }
    func clear(_ id: UUID) { if current?.id == id { current = nil } }
    func dismiss() {
        let notice = current
        current = nil
        notice?.onDismiss?()
    }
}

private struct ErrorNoticesKey: EnvironmentKey { static let defaultValue: ErrorNotices? = nil }

extension EnvironmentValues {
    /// Where errors of this page, sheet or panel are shown.
    var errorNotices: ErrorNotices? {
        get { self[ErrorNoticesKey.self] }
        set { self[ErrorNoticesKey.self] = newValue }
    }
}

extension View {
    /// Shows `message` in the page's error card when it is set, and takes it away when it is cleared -- so the next try must set it to
    /// nil first, or the same message twice in a row shows once. Put it on a view that is there when the error arrives (not on a
    /// `Section`, which hands its modifiers to each of its rows).
    func reportsError(_ message: String?, retry: (() -> Void)? = nil, onDismiss: (() -> Void)? = nil) -> some View {
        modifier(ErrorReporter(message: message, retry: retry, onDismiss: onDismiss))
    }

    /// Shows, over this view's top right corner, the errors reported inside it.
    func errorPopoverHost() -> some View { modifier(ErrorPopoverHost()) }

    /// Both, for a sheet's own content.
    func errorPopover(_ message: String?) -> some View { reportsError(message).errorPopoverHost() }
}

private struct ErrorReporter: ViewModifier {
    let message: String?
    let retry: (() -> Void)?
    let onDismiss: (() -> Void)?
    @Environment(\.errorNotices) private var notices
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content.onChange(of: message) { _, message in
            if let message {
                notices?.report(ErrorNotices.Notice(id: id, message: message, retry: retry, onDismiss: onDismiss))
            } else {
                notices?.clear(id)
            }
        }
    }
}

private struct ErrorPopoverHost: ViewModifier {
    @StateObject private var notices = ErrorNotices()

    func body(content: Content) -> some View {
        content
            .environment(\.errorNotices, notices)
            // (Inside the page, whose safe area starts under its top bar and leaves out the strip.)
            .overlay(alignment: .topTrailing) {
                if let notice = notices.current {
                    ErrorCard(notice: notice) { notices.dismiss() }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(Motion.panel, value: notices.current?.message)
            .onChange(of: notices.current?.message) { _, message in
                if let message { AccessibilityNotification.Announcement(message).post() }
            }
    }
}

private struct ErrorCard: View {
    let notice: ErrorNotices.Notice
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(notice.message)
                    .foregroundStyle(Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let retry = notice.retry {
                    Button("Try Again") {
                        dismiss()
                        retry()
                    }
                    .buttonStyle(.bordered)
                }
            }
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(Color.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .font(.subheadline)
        .padding(14)
        .glassCard(cornerRadius: 18)
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        .frame(maxWidth: 340, alignment: .trailing)
        .padding(12)
    }
}
