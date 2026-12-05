import UIKit

/// Tab-bar icons that aren't SF Symbols: a server's emoji icons, and its logo / uploaded icon images.
enum TabIconRenderer {
    /// A tab bar icon is about 30pt square.
    static let pointSize: CGFloat = 30

    /// An emoji drawn as an image that keeps its colors (tab bars would otherwise flatten it to a silhouette).
    static func emoji(_ text: String) -> UIImage? {
        guard let first = text.trimmingCharacters(in: .whitespacesAndNewlines).first else { return nil }
        let size = CGSize(width: pointSize, height: pointSize)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            let attributed = NSAttributedString(
                string: String(first), attributes: [.font: UIFont.systemFont(ofSize: pointSize * 0.8)])
            let bounds = attributed.size()
            attributed.draw(at: CGPoint(x: (size.width - bounds.width) / 2, y: (size.height - bounds.height) / 2))
        }
        return image.withRenderingMode(.alwaysOriginal)
    }

    /// `image` fitted into a tab-bar-sized square, colors kept.
    static func scaled(_ image: UIImage) -> UIImage {
        let box = CGSize(width: pointSize, height: pointSize)
        guard image.size.width > 0, image.size.height > 0 else { return image }
        let ratio = min(box.width / image.size.width, box.height / image.size.height)
        let fitted = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let result = UIGraphicsImageRenderer(size: box).image { _ in
            image.draw(
                in: CGRect(
                    x: (box.width - fitted.width) / 2, y: (box.height - fitted.height) / 2,
                    width: fitted.width, height: fitted.height))
        }
        return result.withRenderingMode(.alwaysOriginal)
    }
}
