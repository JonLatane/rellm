import SwiftUI

// One way to pick a single picture from My Media, whatever it is for: a profile picture, a server logo, a navigation tab's
// icon. The Elm app does the same with one `Shared.MyMediaPanel` in its `SingleSelect` mode; here that is
// `MediaAttachSheet`'s choose mode, wrapped by `MediaChooserSheet`, and `MediaChoice` (RellmCore) says what each place accepts.
// Anything new that needs "an image from the reader's media" should be one more `MediaChoice` and one more
// `MediaChooserSheet`, never a second picker.

/// The sheet that picks one image from `account`'s My Media (or uploads a new one from Photos): tapping an image closes the
/// sheet and hands it to `onChoose`. `currentMediaId` is highlighted. What can be picked is `choice`'s rule.
struct MediaChooserSheet: View {
    let account: RellmAccount
    let choice: MediaChoice
    var currentMediaId: String?
    let onChoose: (MediaItem) -> Void

    var body: some View {
        MediaAttachSheet(
            account: account, selected: .constant([]), allowsMultiple: false, choice: choice, currentMediaId: currentMediaId, onChoose: onChoose)
    }
}

/// A picture of a server's media drawn from its bare ID (a stored logo, a tab's icon, an account's picture): the thumbnail,
/// or a placeholder while it loads or when the media is gone.
struct MediaIdImage: View {
    let host: String
    let mediaId: String
    /// The server's rendition: "small" for a row, "medium" for a preview.
    var size = "small"
    var contentMode: ContentMode = .fill

    var body: some View {
        if let url = ServerEndpoint(host)?.mediaURL(id: mediaId, size: size) {
            MediaImage(url: url) { phase in
                switch phase {
                case .success(let image):
                        if contentMode == .fill { image.filling() } else { image.resizable().scaledToFit() }
                default: placeholder
                }
            }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        Color.gray.opacity(0.2).overlay(Image(systemName: "photo").foregroundStyle(.secondary))
    }
}

/// What a navigation tab's icon looks like in the editor: its image, else its emoji, else a dot.
struct TabIconPreview: View {
    let tab: NavigationTabDraft
    let host: String
    var size: CGFloat = 30

    var body: some View {
        Group {
            if tab.usesImage, let id = tab.iconMediaId {
                MediaIdImage(host: host, mediaId: id)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.24))
            } else {
                Text(tab.emoji.isEmpty ? "•" : tab.emoji).font(.system(size: size * 0.8))
                    .frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }
}
