import Foundation

/// The decisions behind saving a file the web app offers for download (`<a download>`, `?download=true`) -- kept out
/// of the WebKit code so they can be tested without it.
enum Downloads {
    /// Whether a `Content-Disposition` header asks for the response to be saved rather than shown
    /// (`attachment; filename="song.mp3"`), as the server's `/media/<id>?download=true` does.
    static func isAttachment(contentDisposition: String?) -> Bool {
        guard let value = contentDisposition else { return false }
        let type = value.split(separator: ";", maxSplits: 1).first ?? ""
        return type.trimmingCharacters(in: .whitespaces).lowercased() == "attachment"
    }

    /// The longest file name kept (in characters), extension included.
    static let maxFilenameLength = 120

    /// A name that's safe to create a file under, from the one the server (or the link) suggests: no directories, no
    /// control or invisible characters, no leading dots (hidden files), at most `maxFilenameLength` characters with the
    /// extension kept. Anything left empty becomes `fallback`.
    static func safeFilename(_ suggested: String, fallback: String = "download") -> String {
        let unwanted = CharacterSet.controlCharacters
            .union(.illegalCharacters)
            .union(CharacterSet(charactersIn: "/\\:\u{200B}\u{200C}\u{200D}\u{200E}\u{200F}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}\u{FEFF}"))
        // Only the last path component: a suggestion of `../../x` or `a/b.mp3` keeps `x` / `b.mp3`.
        let lastComponent = suggested.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        var name = String(String.UnicodeScalarView(lastComponent.unicodeScalars.filter { !unwanted.contains($0) }))
        name = name.trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return fallback }
        guard name.count > maxFilenameLength else { return name }

        let ext = (name as NSString).pathExtension
        let keepsExtension = !ext.isEmpty && ext.count <= 16
        let suffix = keepsExtension ? "." + ext : ""
        let stem = keepsExtension ? String(name.dropLast(suffix.count)) : name
        return String(stem.prefix(maxFilenameLength - suffix.count)).trimmingCharacters(in: .whitespaces) + suffix
    }
}
