#if canImport(Network)
import Foundation
import Network

/// A session whose every connection is a `CONNECT` tunnel through the `AddressCheckingRelay` on 127.0.0.1 at `port`, never a direct
/// connection: failover to going direct is off, so a relay that isn't answering fails the request instead of skipping the check. The
/// relay's credential goes only to the relay (on the loopback hop), never to the server behind it.
func relayedSession(port: UInt16, username: String, password: String) -> URLSession? {
    guard let relayPort = NWEndpoint.Port(rawValue: port) else { return nil }
    var proxy = ProxyConfiguration(httpCONNECTProxy: .hostPort(host: .ipv4(.loopback), port: relayPort), tlsOptions: nil)
    proxy.allowFailover = false
    proxy.applyCredential(username: username, password: password)
    let configuration = URLSessionConfiguration.default
    configuration.proxyConfigurations = [proxy]
    // The relay checks the address of every connection, a redirect's included, so redirects need only the name rule.
    return URLSession(configuration: configuration, delegate: PublicRedirectsDelegate(checksAddresses: false), delegateQueue: nil)
}
#endif
