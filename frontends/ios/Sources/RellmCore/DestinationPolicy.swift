import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where the app may reach out to *on its own*: a host that arrives in someone else's data -- a profile's linked profiles, the
/// backend a server names for itself, a redirect -- is only contacted when it is a public internet name, never because a profile
/// asked for a service on the reader's own network (a router, a printer, a development machine, a cloud metadata address).
/// A server the reader configured themselves (their own server, one they added or signed in to) is always allowed: that is
/// the explicit local configuration which lets a development server on a private address work.
///
/// This is a check on the *name*: it refuses IP literals, single-label and reserved names (`localhost`, `*.local`, `*.internal`, ...),
/// and does not resolve DNS, so a public name that resolves to a private address is not caught here.
enum DestinationPolicy {
    /// Name suffixes that never mean a public host.
    private static let reservedSuffixes: Set<String> = [
        "localhost", "local", "internal", "lan", "home", "corp", "intranet", "private", "localdomain", "home.arpa", "arpa",
    ]

    /// `host[:port]` as a lower-cased bare name (no port, no brackets, no trailing dot).
    static func hostname(_ host: String) -> String {
        var text = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("[") { return text }  // an IPv6 literal: kept whole, refused by `isPublic`
        if let colon = text.firstIndex(of: ":"), text.firstIndex(of: ":") == text.lastIndex(of: ":") { text = String(text[text.startIndex..<colon]) }
        while text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// Whether `host` looks like a public internet name.
    static func isPublic(_ host: String) -> Bool {
        let name = hostname(host)
        guard !name.isEmpty, !name.contains(":"), !name.hasPrefix("[") else { return false }  // IPv6 literals
        let labels = name.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }) else { return false }  // `localhost`, a bare machine name
        // An IPv4 literal -- decimal, or the hex/octal spellings URL parsers also accept -- ends in a number, which no real TLD does.
        guard let tld = labels.last, tld.contains(where: \.isLetter), !tld.hasPrefix("0x") else { return false }
        if labels.allSatisfy({ $0.allSatisfy(\.isNumber) }) { return false }
        for count in 1...min(2, labels.count) where reservedSuffixes.contains(labels.suffix(count).joined(separator: ".")) { return false }
        return true
    }

    /// Whether the app may contact `host` by itself: a public name, or one of the servers the reader has configured.
    static func allows<S: Sequence>(_ host: String, configured: S) -> Bool where S.Element == String {
        isPublic(host) || configured.contains { hostname($0) == hostname(host) }
    }

    /// Whether a request to `from` may be redirected to `to`: to a public name, or to the same host again (a development server
    /// that sends `/x` to `/y`, or `http` to `https`, stays where it is).
    static func allowsRedirect(from: String, to: String) -> Bool {
        isPublic(to) || hostname(from) == hostname(to)
    }
}

/// A session whose redirects follow `DestinationPolicy.allowsRedirect`: a public server can't send the app on to an address on
/// the reader's own network.
final class PublicRedirectsDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared: URLSession = URLSession(configuration: .default, delegate: PublicRedirectsDelegate(), delegateQueue: nil)

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let from = task.originalRequest?.url?.host ?? response.url?.host ?? ""
        guard let to = request.url?.host, DestinationPolicy.allowsRedirect(from: from, to: to) else {
            completionHandler(nil)  // not followed: the redirect response itself is the answer
            return
        }
        completionHandler(request)
    }
}
