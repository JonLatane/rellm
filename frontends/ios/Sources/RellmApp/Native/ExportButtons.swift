import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Puts `text` on the pasteboard.
@MainActor
func copyToPasteboard(_ text: String) {
    #if canImport(UIKit)
    UIPasteboard.general.string = text
    #elseif canImport(AppKit)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #endif
}

/// The small round button of the web app's filter row (`.filter-icon-button`): a glyph on the navigation color.
struct FilterIconButton: View {
    let symbol: String
    let label: String
    var active = false
    var size: CGFloat = 34
    let action: () -> Void
    @Environment(\.appTheme) private var theme

    var body: some View {
        Button(action: action) { glyph }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityAddTraits(active ? .isSelected : [])
            .blocksTabSwipe()
    }

    var glyph: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(active ? theme.navAnchor : Color.primary)
            .frame(width: size, height: size)
            .background(Circle().fill(active ? theme.navAnchor.opacity(0.18) : Color.secondary.opacity(0.14)))
            .overlay(Circle().strokeBorder(theme.navAnchor.opacity(active ? 0.6 : 0.25), lineWidth: 1))
            .contentShape(Circle())
    }
}

/// A "⤓" button that opens a small popover (the web app's `.popover-anchor`) with `content` in it.
struct ExportPopoverButton<Content: View>: View {
    let label: String
    var size: CGFloat = 34
    @ViewBuilder var content: () -> Content
    @State private var open = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        FilterIconButton(symbol: "square.and.arrow.down", label: label, active: open, size: size) { open.toggle() }
            .popover(isPresented: $open, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 10) { content() }
                    .padding(16)
                    .frame(minWidth: 260, maxWidth: 340, alignment: .leading)
                    .presentationCompactAdaptation(.popover)
            }
    }
}

/// A link with a "Copy" button beside it, as the popovers' rows.
struct ExportLinkRow: View {
    let title: String
    let url: URL
    @State private var copied = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // (The system's, never the in-app browser: a feed or calendar file is for the app that subscribes to it.)
            BrowserLink(url: url) {
                Text(url.absoluteString)
                    .font(.footnote)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.leading)
            }
            HStack(spacing: 8) {
                Button {
                    copyToPasteboard(url.absoluteString)
                    withAnimation(Motion.smooth) { copied = true }
                    Task {
                        try? await Task.sleep(for: .seconds(5))
                        withAnimation(Motion.smooth) { copied = false }
                    }
                } label: {
                    Label(copied ? "\(title) Copied!" : "Copy \(title) Link", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.footnote.weight(.semibold))
                }
                .brandProminent()
                .controlSize(.small)
                ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Share \(title) link")
            }
        }
    }
}

/// "Subscribe with iCal": the iCalendar feed of a listing's events (`GET /calendar.ics`, one user's with `user_id`).
struct EventsExportButton: View {
    let target: FeedExportTarget

    var body: some View {
        if let url = ExportLinks.calendar(host: target.host, userId: target.userId) {
            ExportPopoverButton(label: "Export calendar (ICS)") {
                Text("Subscribe with iCal").font(.headline)
                Text("Works with Google Calendar, macOS Calendar, Outlook, and more.").font(.footnote).foregroundStyle(.secondary)
                ExportLinkRow(title: "iCal", url: url)
            }
        }
    }
}

/// "Subscribe to Posts": the RSS and Atom feeds of a listing's posts (`/rss.xml`, `/atom.xml`).
struct PostsExportButton: View {
    let target: FeedExportTarget

    var body: some View {
        ExportPopoverButton(label: "Export posts (RSS/Atom)") {
            Text("Subscribe to Posts").font(.headline)
            Text("Works with Feedly, Inoreader, NetNewsWire, and most feed readers.").font(.footnote).foregroundStyle(.secondary)
            ForEach(ExportLinks.PostFeed.allCases, id: \.self) { kind in
                if let url = ExportLinks.posts(kind, host: target.host, userId: target.userId) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.label).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        ExportLinkRow(title: kind.label, url: url)
                    }
                }
            }
        }
    }
}

/// The "Add to Calendar" button of one event (or one of its dates): this date as an `.ics`, all dates of a series, and Google
/// Calendar's prefilled form (`Components.EventExport`). Only for an event on a Rellm server, which is what serves the `.ics`.
struct EventExportButton: View {
    let host: String
    /// The event's own post id (all its dates) and the occasion's (this date).
    let eventId: String
    let occasionId: String
    let title: String
    /// The text the Google Calendar form gets as its description (the event's own, plain).
    let plainContent: String
    let permalink: URL?
    let start: Date
    let end: Date
    let location: String?
    /// The event has other dates than this one (a listing carries one occasion per card; the detail page lists them all).
    let multipleDates: Bool
    /// The small button for a tile.
    let compact: Bool

    /// A listing's card for one occasion of an event on a Rellm server (nothing for a Mastodon or Bluesky event).
    init?(event: FeedEvent, compact: Bool = false) {
        guard event.source.kind == .rellm else { return nil }
        self.compact = compact
        host = event.source.host
        eventId = event.eventId
        occasionId = event.occasionId
        title = event.title
        plainContent = event.content.map(\.plainText).joined(separator: "\n\n")
        permalink = event.permalink
        start = event.startsAt
        end = event.endsAt
        location = event.location
        multipleDates = event.occasionCount > 1
    }

    /// The detail page: the event and the occasion it is showing.
    init(host: String, detail: EventDetail, occasion: OccasionDetail) {
        self.host = host
        compact = false
        eventId = detail.id
        occasionId = occasion.id
        title = occasion.post.title ?? detail.post.title ?? "Event"
        plainContent = detail.post.content.map(\.plainText).joined(separator: "\n\n")
        permalink = detail.permalink
        start = occasion.startsAt
        end = occasion.endsAt
        location = occasion.location
        multipleDates = detail.occasions.count > 1
    }

    var body: some View {
        ExportPopoverButton(label: "Add to calendar", size: compact ? 28 : 34) {
            Text("Add to Calendar").font(.headline)
            if let url = ExportLinks.eventCalendar(host: host, postId: occasionId) {
                option(multipleDates ? "This date (iCal)" : "iCal (.ics)", symbol: "calendar.badge.plus", url: url)
            }
            if multipleDates, let url = ExportLinks.eventCalendar(host: host, postId: eventId) {
                option("All dates (iCal)", symbol: "calendar", url: url)
            }
            if let url = ExportLinks.googleCalendar(
                title: title, content: plainContent, eventURL: URL(string: "https://\(host)/event/\(occasionId)"), start: start,
                end: end, location: location)
            {
                option("Google Calendar", symbol: "arrow.up.forward.square", url: url)
            }
        }
    }

    private func option(_ title: String, symbol: String, url: URL) -> some View {
        // (The system's: a calendar file or Google Calendar, not a page for the in-app browser.)
        Button { Browser.open(url) } label: {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.bordered)
    }
}

/// The Events listing's filter ("▽" on the web: hide events that have already started, or in the calendar the long ones) and,
/// to its right, the calendar's "Group Crowded Events". They sit at the left of the Events header / controls row, and each grows
/// in when it has something to do, and out again when it hasn't: the filter when there is something for it to hide, the
/// grouping in the calendar.
struct EventFilterToolbarButton: View {
    @ObservedObject var model: EventsModel
    @EnvironmentObject private var session: NativeSession

    var body: some View {
        Buttons(model: model, preferences: session.preferences)
    }

    private struct Buttons: View {
        @ObservedObject var model: EventsModel
        @ObservedObject var preferences: UserPreferences

        private var showsFilter: Bool { model.canFilter && model.endsAfter == nil }
        private var showsGrouping: Bool { model.layout.showsMonth }

        var body: some View {
            HStack(spacing: 10) {
                if showsFilter {
                    FilterIconButton(
                        symbol: model.hidesStartedOrLong ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle",
                        label: model.filterLabel, active: model.hidesStartedOrLong
                    ) {
                        withAnimation(Motion.smooth) { model.toggleFilter() }
                    }
                    .help(model.filterLabel)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
                if showsGrouping {
                    FilterIconButton(
                        symbol: preferences.groupsCrowdedEvents ? "square.stack.fill" : "square.stack",
                        label: groupingLabel, active: preferences.groupsCrowdedEvents
                    ) {
                        withAnimation(Motion.smooth) { preferences.setGroupsCrowdedEvents(!preferences.groupsCrowdedEvents) }
                    }
                    .help(groupingLabel)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            // Where there is no button, take back the gap its row would still leave after it (those rows space their children by 10).
            .padding(.trailing, showsFilter || showsGrouping ? 0 : -10)
            .animation(Motion.smooth, value: showsFilter)
            .animation(Motion.smooth, value: showsGrouping)
        }

        private var groupingLabel: String {
            preferences.groupsCrowdedEvents ? "Showing crowded events grouped" : "Group crowded events"
        }
    }
}

/// The Events listing's export button (download / subscribe).
struct EventToolbarButtons: View {
    @ObservedObject var model: EventsModel

    var body: some View {
        if let target = model.exportTarget { EventsExportButton(target: target) }
    }
}
