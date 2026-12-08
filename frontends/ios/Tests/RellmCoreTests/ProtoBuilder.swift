import Foundation

@testable import RellmCore

/// Builds protobuf bytes for tests, so decoding is checked against independently-encoded messages.
enum PB {
    static func varint(_ value: UInt64) -> [UInt8] {
        var out: [UInt8] = []
        var rest = value
        repeat {
            var byte = UInt8(rest & 0x7F)
            rest >>= 7
            if rest != 0 { byte |= 0x80 }
            out.append(byte)
        } while rest != 0
        return out
    }

    static func tag(_ number: Int, _ wireType: Int) -> [UInt8] { varint(UInt64(number << 3 | wireType)) }
    static func uint(_ number: Int, _ value: UInt64) -> [UInt8] { tag(number, 0) + varint(value) }
    static func bytes(_ number: Int, _ payload: [UInt8]) -> [UInt8] {
        tag(number, 2) + varint(UInt64(payload.count)) + payload
    }
    static func string(_ number: Int, _ value: String) -> [UInt8] { bytes(number, Array(value.utf8)) }

    static func tab(
        page: Int? = nil, postId: String? = nil, profile: Bool = false, emoji: String? = nil,
        iconMediaId: String? = nil, title: String? = nil, path: String
    ) -> [UInt8] {
        var out: [UInt8] = []
        if let page { out += uint(1, UInt64(page)) }
        if let postId { out += string(2, postId) }
        if profile { out += uint(3, 1) }
        if let emoji { out += string(10, emoji) }
        if let iconMediaId { out += string(11, iconMediaId) }
        if let title { out += string(12, title) }
        out += string(13, path)
        return out
    }

    /// `CustomHomePage`.
    static func homePage(
        tab: Int? = nil, postId: String? = nil, pinned: [String] = [], strip: Bool = false, row: Bool = false, span: Int? = nil
    ) -> [UInt8] {
        var out: [UInt8] = []
        if let tab { out += uint(1, UInt64(tab)) }
        if let postId { out += string(2, postId) }
        for id in pinned { out += string(3, id) }
        if strip { out += uint(4, 1) }
        if row { out += uint(5, 1) }
        if let span { out += uint(6, UInt64(span)) }
        return out
    }

    /// `FederationInfo`: federated servers, Mastodon instances and Bluesky AppViews as (host, configured, pinned[, logo]).
    static func federationInfo(
        servers: [(String, Bool, Bool)] = [], mastodon: [(String, Bool, Bool)] = [], bluesky: [(String, Bool, Bool, String?)] = []
    ) -> [UInt8] {
        var out: [UInt8] = []
        for (host, configured, pinned) in servers {
            out += bytes(1, string(1, host) + uint(2, configured ? 1 : 0) + uint(3, pinned ? 1 : 0))
        }
        for (domain, configured, pinned) in mastodon {
            // `app_secret = 3` is never sent to clients; a server that did must not leak it into the app.
            out += bytes(4, string(1, domain) + string(2, "app-id") + uint(4, configured ? 1 : 0) + uint(5, pinned ? 1 : 0))
        }
        for (host, configured, pinned, logo) in bluesky {
            out += bytes(6, string(1, host) + uint(2, configured ? 1 : 0) + uint(3, pinned ? 1 : 0) + (logo.map { string(4, $0) } ?? []))
        }
        return out
    }

    /// A `ServerConfiguration` with the fields the app reads, plus noise it must skip.
    static func serverConfiguration(
        name: String? = "Rellm", primary: UInt32? = nil, navigation: UInt32? = nil,
        squareLogo: String? = nil, darkLogo: String? = nil, tabs: [[UInt8]] = [], federation: [UInt8]? = nil, home: [UInt8]? = nil
    ) -> [UInt8] {
        var logo: [UInt8] = []
        if let squareLogo { logo += string(1, squareLogo) }
        if let darkLogo { logo += string(2, darkLogo) }
        var colors: [UInt8] = []
        if let primary { colors += uint(1, UInt64(primary)) }
        if let navigation { colors += uint(2, UInt64(navigation)) }
        // Colors the app ignores, and a fixed32 + fixed64 + varint in a field it doesn't know.
        colors += uint(3, 0x00FF00)

        var info: [UInt8] = []
        if let name { info += string(1, name) }
        info += string(2, "short")
        info += string(3, "A description")
        info += string(4, "privacy policy the app doesn't read")
        if !logo.isEmpty { info += bytes(5, logo) }
        info += uint(6, 3)
        info += bytes(7, colors)
        info += uint(9, 1)

        var out = bytes(1, info)
        out += bytes(2, federation ?? (uint(5, 1) + string(9, "federation noise")))
        out += uint(10, 1) + uint(10, 2)
        out += tag(40, 5) + [1, 2, 3, 4]
        out += tag(41, 1) + [1, 2, 3, 4, 5, 6, 7, 8]
        if !tabs.isEmpty || home != nil {
            var set: [UInt8] = []
            if let home { set += bytes(1, home) }
            for tab in tabs { set += bytes(2, tab) }
            set += uint(3, 2)
            out += bytes(19, set)
        }
        return out
    }
}
