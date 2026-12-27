import Foundation

/// What one place that picks a *single* item from My Media accepts -- the iOS counterpart of the Elm app's
/// `MyMediaPanel.SelectionType` `SingleSelect { imagesOnly }`: a profile picture, a server logo, a navigation tab's icon, a track's cover art.
/// Every one of them goes through the same chooser (`MediaAttachSheet` in its choose mode), so what differs between them
/// is only this rule: which kind of media can be picked, and whether it has to be visible to everyone.
struct MediaChoice: Equatable, Sendable {
    /// The chooser's title.
    var title: String
    /// Only this kind is listed and offered for upload (nil: anything).
    var kind: MediaKind?
    /// The picture is fetched without signing in (the app's own launch, every other reader's screen), so a media item that
    /// isn't `GLOBAL_PUBLIC` would show as a hole. Such items are listed but can't be picked.
    var requiresPublic: Bool
    /// A line under the grid saying why some items can't be picked, or what the choice is used for.
    var footer: String?

    enum Refusal: Equatable, Sendable {
        case notAnImage
        case notPublic
    }

    /// Why `item` can't be picked here (nil: it can).
    func refusal(for item: MediaItem) -> Refusal? {
        if let kind, item.kind != kind { return .notAnImage }
        if item.isExternal { return .notAnImage }
        if requiresPublic && item.visibility != .globalPublic { return .notPublic }
        return nil
    }

    func accepts(_ item: MediaItem) -> Bool { refusal(for: item) == nil }

    /// A profile picture: any image; everyone who can see the profile can see it, whatever its own visibility.
    static let avatar = MediaChoice(
        title: "Profile picture", kind: .image, requiresPublic: false,
        footer: "Pick an image from your media, or upload a new one.")

    /// One of a server's logos: shown on the sign-in screen and every visitor's tab bar, so it has to be public.
    static let logo = MediaChoice(
        title: "Logo", kind: .image, requiresPublic: true,
        footer: "Logos are shown to everyone, so only images visible to everyone can be used.")

    /// A navigation tab's icon image: drawn in the tab bar of every reader, signed in or not.
    static let tabIcon = MediaChoice(
        title: "Tab icon", kind: .image, requiresPublic: true,
        footer: "Tab icons are shown to everyone, so only images visible to everyone can be used.")

    /// A track's cover art: any image of the reader's own. It is drawn with the viewer's own access, so it doesn't have to be public.
    static let coverArt = MediaChoice(
        title: "Cover art", kind: .image, requiresPublic: false,
        footer: "People who can play the track but can't see this image won't see its cover, so pick one that is at least as visible as the track.")
}
