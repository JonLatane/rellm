/// Whether a Rellm server is still making the first copies of a video (smaller ones, a preview picture). Until then there is only the
/// original, which may start slowly or not play everywhere, so the video says so. The web app's `MediaRenderer.stillProcessing` and the
/// Android app's `VideoProcessing` are the twins.
enum VideoProcessing {
    static let note = "Still processing…"

    /// The kinds of video a server makes copies of.
    private static let converted: Set<String> = ["video/mp4", "video/quicktime", "video/webm"]

    /// `processed` is nil when the server doesn't say. (It is false again after an edit, when the earlier copies are still there.)
    static func isPending(_ sizes: [Rellm_MediaSize], processed: Bool?, isExternal: Bool) -> Bool {
        guard processed == false, !isExternal, sizes.count == 1, let only = sizes.first else { return false }
        return only.conversion == .original && converted.contains(only.contentType)
    }
}
