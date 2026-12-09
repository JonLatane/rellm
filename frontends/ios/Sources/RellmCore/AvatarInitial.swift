import Foundation

/// The letter an avatar shows when it has no picture, as the web app's `RellmServers.initialLetter`: the first character of
/// the trimmed name, upper-cased, or "?" for a blank one. (The first *character*, so an emoji or an accented letter is
/// kept whole rather than cut into scalars.)
enum AvatarInitial {
    static func letter(for name: String) -> String {
        guard let first = name.trimmingCharacters(in: .whitespacesAndNewlines).first else { return "?" }
        return String(first).uppercased()
    }
}
