import SwiftProtobuf
import XCTest

@testable import RellmCore

/// The words and per-field writes of the server settings and media editors (the Android twin is `ServerSettingsLabelTests`).
final class ServerSettingsLabelTests: XCTestCase {
    func testEveryChoiceInTheEditorHasItsOwnWords() {
        let groups: [[String]] = [
            FeatureKind.allCases.map(\.label), PermissionSet.allCases.map(\.label), ServerColorField.allCases.map(\.label),
            Rellm_NavigationTab.choosable.map(\.label), Rellm_NavigationTabStyle.choosable.map(\.label), LogoSlot.allCases.map(\.label),
            Rellm_AuthenticationFeature.choosable.map(\.label), Rellm_PrivateUserStrategy.choosable.map(\.label),
            [Rellm_ContactVerificationAPI.twilio, .bird, .telnyx].map(\.label),
            [Rellm_EmailVerificationAPI.postmark, .sendgrid, .mailgun, .stalwart].map(\.label),
            Rellm_Permission.grantable.map(\.label), MediaCreditField.allCases.map(\.label),
            MediaVisibility.allCases.map(\.label), MediaVisibility.allCases.map(\.summary),
            VisibilityChoice.allCases.map(\.label), VisibilityChoice.allCases.map(\.summary),
            RsvpChoice.allCases.map(\.label), RellmDataSource.Recurrence.allCases.map(\.label),
        ]
        for labels in groups {
            XCTAssertEqual(Set(labels).count, labels.count, "\(labels)")
            XCTAssertFalse(labels.contains { $0.isEmpty || $0 == "Unknown" }, "\(labels)")
        }
        XCTAssertEqual(Rellm_ContactVerificationAPI.UNRECOGNIZED(99).label, "Unknown")
        XCTAssertEqual(Rellm_EmailVerificationAPI.UNRECOGNIZED(99).label, "Unknown")
        XCTAssertEqual(Rellm_AuthenticationFeature.UNRECOGNIZED(99).label, "Unknown")
    }

    func testEveryBuiltInTabHasAPathAndAGlyphAndHomeHasNeither() {
        for page in Rellm_NavigationTab.choosable {
            XCTAssertFalse(page.defaultPath.isEmpty)
            XCTAssertFalse(page.defaultEmoji.isEmpty)
        }
        XCTAssertEqual(Rellm_NavigationTab.homeTab.defaultPath, "")
        XCTAssertEqual(Rellm_NavigationTab.homeTab.defaultEmoji, "")
        XCTAssertEqual(Rellm_NavigationTab.homeTab.label, "Home")
    }

    func testEachColorIsReadWrittenAndClearedByItself() {
        var colors = Rellm_ServerColors()
        for (index, field) in ServerColorField.allCases.enumerated() {
            XCTAssertNil(field.argb(in: colors))
            field.set(UInt32(index + 1), in: &colors)
        }
        XCTAssertEqual(ServerColorField.allCases.map { $0.argb(in: colors) }, [1, 2, 3, 4, 5])
        for field in ServerColorField.allCases { field.set(nil, in: &colors) }
        XCTAssertEqual(colors, Rellm_ServerColors())
    }

    func testEachPermissionSetIsReadAndWrittenByItself() {
        var configuration = Rellm_ServerConfiguration()
        for (set, permission) in zip(PermissionSet.allCases, [Rellm_Permission.viewUsers, .viewPosts, .viewMedia]) {
            set.set([permission], in: &configuration)
        }
        XCTAssertEqual(PermissionSet.allCases.map { $0.permissions(in: configuration) }, [[.viewUsers], [.viewPosts], [.viewMedia]])
    }

    func testEachLogoSlotIsReadWrittenAndClearedByItself() {
        var logo = Rellm_ServerLogo()
        for slot in LogoSlot.allCases { slot.set("id-\(slot.rawValue)", in: &logo) }
        XCTAssertEqual(LogoSlot.allCases.map { $0.mediaId(in: logo) }, LogoSlot.allCases.map { "id-\($0.rawValue)" })
        XCTAssertEqual(LogoSlot.allCases.map(\.isWide), [false, false, true, true])
        for slot in LogoSlot.allCases { slot.set(nil, in: &logo) }
        XCTAssertEqual(logo, Rellm_ServerLogo())
    }

    func testEachFeatureRoundTripsWhatItsEditorShows() {
        for kind in FeatureKind.allCases {
            var draft = FeatureDraft()
            draft.visible = false
            draft.defaultModeration = .pending
            draft.defaultVisibility = .globalPublic
            if kind != .media {
                draft.aliasSingular = "One"
                draft.aliasPlural = "Many"
            }
            if kind == .posts || kind == .events { draft.enableReplies = false }
            if kind == .posts {
                draft.defaultSort = .following
                draft.anonymousStars = false
            }
            if kind == .events {
                draft.calendarLookbackDays = "30"
                draft.calendarDisplayMode = .calendarDisplayMonth
                draft.showStartedOrLongEventsByDefault = true
            }
            if kind == .media {
                draft.defaultUserAllocationBytes = 10
                draft.serverAllocationBytes = 20
                draft.blockCorsAnonymousMediaAccess = true
                draft.licensedMediaVisibleGlobally = true
                draft.hlsStreamingEnabled = true
                draft.disableLinkPreviewImages = true
                draft.preferMetadataForLinkPreviewImages = true
            }
            var configuration = Rellm_ServerConfiguration()
            draft.apply(to: &configuration, kind: kind)
            XCTAssertEqual(FeatureDraft(configuration, kind: kind), draft, kind.rawValue)
            // Blank aliases are cleared rather than saved as empty text.
            draft.aliasSingular = " "
            draft.aliasPlural = ""
            draft.apply(to: &configuration, kind: kind)
            XCTAssertEqual(FeatureDraft(configuration, kind: kind).aliasSingular, "")
            XCTAssertEqual(FeatureDraft(configuration, kind: kind).aliasPlural, "")
        }
    }

    func testFederationDraftsRoundTripAndDropBlankAndRepeatedHosts() {
        var draft = FederationDraft()
        draft.servers = [FederatedHostDraft(host: " A.Example ", configuredByDefault: true), FederatedHostDraft(host: "a.example"), FederatedHostDraft()]
        draft.mastodon = [FederatedHostDraft(host: "m.example", pinnedByDefault: true, appId: "id", appSecret: "s")]
        draft.bluesky = [FederatedHostDraft(host: "b.example", configuredByDefault: true, pinnedByDefault: true, logoUrl: " https://b.example/l.png ")]
        draft.allowLocalhostAuth = true
        draft.facebookAppId = "f"
        draft.facebookAppSecret = "fs"
        draft.xClientId = "x"
        draft.xClientSecret = "xs"
        var configuration = Rellm_ServerConfiguration()
        draft.apply(to: &configuration)
        let read = FederationDraft(configuration)
        XCTAssertEqual(read.servers.map(\.host), ["a.example"])
        XCTAssertEqual(read.mastodon.first?.appId, "id")
        XCTAssertEqual(read.bluesky.first?.logoUrl, "https://b.example/l.png")
        XCTAssertTrue(read.allowLocalhostAuth)
        XCTAssertEqual([read.facebookAppId, read.xClientId], ["f", "x"])
        var cleared = read
        cleared.facebookAppId = ""
        cleared.xClientId = " "
        cleared.apply(to: &configuration)
        XCTAssertFalse(configuration.federationInfo.hasFacebookAuthConfig)
        XCTAssertFalse(configuration.federationInfo.hasXTwitterAuthConfig)
    }

    func testClusterDraftRoundTripsWithoutTheConductorsState() {
        var configuration = Rellm_ServerConfiguration()
        XCTAssertEqual(ClusterDraft(configuration), ClusterDraft())
        var draft = ClusterDraft()
        draft.namespaceId = " ns "
        draft.conductorHost = "c.example "
        draft.sharedSecret = " keep "
        draft.apply(to: &configuration)
        XCTAssertEqual(ClusterDraft(configuration).namespaceId, "ns")
        XCTAssertEqual(ClusterDraft(configuration).conductorHost, "c.example")
        XCTAssertEqual(ClusterDraft(configuration).sharedSecret, " keep ")
    }

    func testEveryCreditFieldWritesAndClearsItsOwnValue() {
        for field in MediaCreditField.allCases {
            var metadata = Rellm_MediaMetadata()
            XCTAssertEqual(field.text(in: metadata), "", field.rawValue)
            let value: String
            switch field.style {
            case .text: value = "Someone"
            case .bpm: value = "120"
            case .key: value = "F♯m"
            }
            field.write(" \(value) ", to: &metadata)
            XCTAssertEqual(field.text(in: metadata), value, field.rawValue)
            XCTAssertEqual(MediaCreditField.allCases.filter { !$0.text(in: metadata).isEmpty }, [field])
            field.write(" ", to: &metadata)
            XCTAssertEqual(metadata, Rellm_MediaMetadata(), field.rawValue)
            XCTAssertFalse(field.placeholder.isEmpty)
        }
        XCTAssertEqual(MediaCreditField.offered(for: .audio), MediaCreditField.allCases)
        XCTAssertFalse(MediaCreditField.offered(for: .video).contains(.startKey))
    }

    func testVisibilitiesGoToTheProtoAndBack() {
        for choice in MediaVisibility.allCases { XCTAssertEqual(MediaVisibility(choice.proto), choice) }
        XCTAssertNil(MediaVisibility(.direct))
        for choice in VisibilityChoice.allCases { XCTAssertEqual(VisibilityChoice(choice.proto), choice) }
        XCTAssertNil(VisibilityChoice(.licensed))
        for choice in RsvpChoice.allCases { XCTAssertEqual(RsvpChoice(choice.proto), choice) }
        XCTAssertNil(RsvpChoice(.requested))
    }

    func testStoredVersionsAndRefusalsHaveWords() {
        let conversions: [Rellm_MediaConversion] = [
            .original, .small, .medium, .large, .videoPreviewThumbnailSmall, .videoPreviewThumbnailMedium, .videoPreviewThumbnailLarge,
            .audioPreviewThumbnailSmall, .audioPreviewThumbnailMedium, .audioPreviewThumbnailLarge, .audioCoverArtSmall, .audioCoverArtMedium,
            .audioCoverArtLarge, .unlicensedPreviewMedium,
        ]
        let labels = conversions.map { StoredVersion(conversion: $0, bytes: 0).label }
        XCTAssertEqual(Set(labels).count, conversions.count)
        XCTAssertEqual(StoredVersion(conversion: .UNRECOGNIZED(99), bytes: 0).label, "Unknown")
        let codes = [
            "invalid_start_bpm", "min_bpm_exceeds_max_bpm", "invalid_start_key", "cover_art_not_found", "cover_art_must_be_image",
            "unlicensed_preview_requires_audio_or_video", "unlicensed_preview_end_must_be_after_start", "invalid_visibility",
            "would_leave_media_with_no_sizes", "media_not_found",
        ]
        XCTAssertEqual(Set(codes.compactMap { MediaDraft.message(forCode: $0) }).count, codes.count)
        XCTAssertNil(MediaDraft.message(forCode: "something_else"))
        XCTAssertNil(MediaDraft.message(forCode: nil))
    }
}
