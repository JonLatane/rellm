import Foundation
import SwiftProtobuf

/// What someone agrees to before making an account on a server: its description, privacy policy and media policy, as the web
/// app's Create Account confirmation shows them. A blank one is left out. (The Android twin is `SignUpTerms`.)
public struct SignUpTerms: Equatable, Sendable {
    public struct Section: Equatable, Sendable {
        /// Empty for the description, which has no heading.
        public var title: String
        public var markdown: String
    }

    public var serverName: String
    public var sections: [Section]

    init(configuration: Rellm_ServerConfiguration, host: String) {
        let info = configuration.serverInfo
        serverName = info.name.isEmpty ? host : info.name
        sections = [("", info.description_p), ("Privacy Policy", info.privacyPolicy), ("Media Policy", info.mediaPolicy)]
            .compactMap { title, text in
                let markdown = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return markdown.isEmpty ? nil : Section(title: title, markdown: markdown)
            }
    }
}
