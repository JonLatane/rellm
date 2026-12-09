import Foundation

/// The links the web app's "download / subscribe" buttons offer, so the native app's offer the same ones: the backend's
/// iCalendar feed (`GET /calendar.ics`, `backend/src/web/ical_subscription.rs`), its RSS and Atom feeds of posts
/// (`/rss.xml`, `/atom.xml`) and, for one event, its `.ics` and Google Calendar's prefilled "create event" form.
/// Where a listing's feeds are served from: the server (and, for one user's page, that user) it shows.
struct FeedExportTarget: Equatable, Sendable {
    var host: String
    var userId: String?

    /// A listing of everything on the main server, or of one Rellm user (`filter`); nothing for a listing of someone on
    /// Mastodon or Bluesky, whose servers have no such feeds for us to offer.
    static func of(filter: FeedAuthorFilter?, mainHost: String) -> FeedExportTarget? {
        guard let filter else { return FeedExportTarget(host: mainHost, userId: nil) }
        guard let host = filter.rellmHost, !host.isEmpty else { return nil }
        return FeedExportTarget(host: host, userId: filter.rellmUserId)
    }
}

enum ExportLinks {
    enum PostFeed: String, CaseIterable, Sendable {
        case rss, atom
        var path: String { self == .rss ? "/rss.xml" : "/atom.xml" }
        var label: String { self == .rss ? "RSS" : "Atom" }
    }

    /// Every event of a server (`user_id` set: just that user's), as an iCalendar subscription.
    static func calendar(host: String, userId: String? = nil) -> URL? {
        url(host: host, path: "/calendar.ics", query: userId.map { [("user_id", $0)] } ?? [])
    }

    /// The posts of a server (`user_id` set: just that user's) as an RSS or Atom feed.
    static func posts(_ kind: PostFeed, host: String, userId: String? = nil) -> URL? {
        url(host: host, path: kind.path, query: userId.map { [("user_id", $0)] } ?? [])
    }

    /// One date of an event (`postId` an occasion's id), or all of an event's dates (`postId` the event's own id), as an
    /// `.ics`. An anonymous attendee's private-RSVP token rides along so a location hidden until approval is in it.
    static func eventCalendar(host: String, postId: String, anonymousAuthToken: String? = nil) -> URL? {
        var query = [("post_id", postId)]
        if let token = anonymousAuthToken, !token.isEmpty { query.append(("anonymous_auth_token", token)) }
        return url(host: host, path: "/calendar.ics", query: query)
    }

    /// Google Calendar's "create event" form, prefilled for one occasion. The description is the event's text (at most 1500
    /// characters) and a link back to its page.
    static func googleCalendar(title: String, content: String, eventURL: URL?, start: Date, end: Date, location: String?) -> URL? {
        var details = String(content.prefix(1500))
        if let eventURL { details += "\n\nvia: " + eventURL.absoluteString }
        var query = [
            ("action", "TEMPLATE"),
            ("text", title.isEmpty ? "Event" : title),
            ("details", details),
            ("dates", utcStamp(start) + "/" + utcStamp(end)),
        ]
        if let location, !location.isEmpty { query.append(("location", location)) }
        return URL(string: "https://calendar.google.com/calendar/render" + queryString(query))
    }

    /// `20261025T210000Z`: the UTC form Google Calendar's `dates` takes.
    static func utcStamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func pad(_ value: Int?, _ width: Int) -> String {
            let text = String(value ?? 0)
            return String(repeating: "0", count: max(0, width - text.count)) + text
        }
        return pad(c.year, 4) + pad(c.month, 2) + pad(c.day, 2) + "T" + pad(c.hour, 2) + pad(c.minute, 2) + pad(c.second, 2) + "Z"
    }

    private static func url(host: String, path: String, query: [(String, String)]) -> URL? {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(string: "https://\(trimmed)\(path)\(queryString(query))")
    }

    /// `?a=b&c=d`, percent-encoded as strictly as `Url.Builder.toQuery` does (only unreserved characters stay).
    private static func queryString(_ items: [(String, String)]) -> String {
        guard !items.isEmpty else { return "" }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func encode(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        return "?" + items.map { encode($0.0) + "=" + encode($0.1) }.joined(separator: "&")
    }
}
