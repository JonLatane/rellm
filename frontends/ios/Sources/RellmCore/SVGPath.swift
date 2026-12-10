import Foundation

/// A tiny reader for the subset of SVG path data a bundled logo needs (move, line, cubic curve, close -- absolute and relative;
/// an arc is drawn as the straight line to its end, which is all the butterfly's one tiny arc is), so a logo can be drawn as a
/// vector in the app without an image file or a web view.
enum SVGPath {
    enum Command: Equatable, Sendable {
        case move(x: Double, y: Double)
        case line(x: Double, y: Double)
        case curve(x1: Double, y1: Double, x2: Double, y2: Double, x: Double, y: Double)
        case close
    }

    /// The commands of `data`, in absolute coordinates; nil if it uses anything this doesn't read.
    static func parse(_ data: String) -> [Command]? {
        var tokens: [Token] = []
        var number = ""
        func flush() {
            if !number.isEmpty { tokens.append(.number(Double(number) ?? 0)); number = "" }
        }
        for character in data {
            switch character {
            case "a"..."z", "A"..."Z":
                if character == "e" || character == "E", !number.isEmpty {
                    number.append(character)
                } else {
                    flush()
                    tokens.append(.letter(character))
                }
            case "-", "+":
                // A sign starts a new number, unless it follows an exponent's `e`.
                if let last = number.last, last == "e" || last == "E" { number.append(character) } else { flush(); number.append(character) }
            case ".":
                // A second dot starts a new number (".69.378" is .69 and .378).
                if number.contains(".") { flush() }
                number.append(character)
            case "0"..."9":
                number.append(character)
            default:
                flush()
            }
        }
        flush()

        var commands: [Command] = []
        var index = 0
        var current = (x: 0.0, y: 0.0)
        var start = (x: 0.0, y: 0.0)
        var letter: Character?

        func take(_ count: Int) -> [Double]? {
            guard index + count <= tokens.count else { return nil }
            var values: [Double] = []
            for offset in 0..<count {
                guard case .number(let value) = tokens[index + offset] else { return nil }
                values.append(value)
            }
            index += count
            return values
        }
        func hasNumber() -> Bool {
            if index < tokens.count, case .number = tokens[index] { return true }
            return false
        }

        while index < tokens.count {
            if case .letter(let next) = tokens[index] {
                letter = next
                index += 1
                if next == "Z" || next == "z" {
                    commands.append(.close)
                    current = start
                    continue
                }
            }
            guard let active = letter else { return nil }
            let relative = active.isLowercase
            let dx = relative ? current.x : 0
            let dy = relative ? current.y : 0
            switch active {
            case "M", "m":
                guard let v = take(2) else { return nil }
                current = (v[0] + dx, v[1] + dy)
                start = current
                commands.append(.move(x: current.x, y: current.y))
                // More pairs after a move are lines.
                letter = relative ? "l" : "L"
            case "L", "l":
                guard let v = take(2) else { return nil }
                current = (v[0] + dx, v[1] + dy)
                commands.append(.line(x: current.x, y: current.y))
            case "H", "h":
                guard let v = take(1) else { return nil }
                current.x = v[0] + dx
                commands.append(.line(x: current.x, y: current.y))
            case "V", "v":
                guard let v = take(1) else { return nil }
                current.y = v[0] + dy
                commands.append(.line(x: current.x, y: current.y))
            case "C", "c":
                guard let v = take(6) else { return nil }
                commands.append(.curve(x1: v[0] + dx, y1: v[1] + dy, x2: v[2] + dx, y2: v[3] + dy, x: v[4] + dx, y: v[5] + dy))
                current = (v[4] + dx, v[5] + dy)
            case "A", "a":
                guard let v = take(7) else { return nil }
                current = (v[5] + dx, v[6] + dy)
                commands.append(.line(x: current.x, y: current.y))
            default:
                return nil
            }
            if !hasNumber() && index < tokens.count, case .number = tokens[index] { return nil }
        }
        return commands
    }

    private enum Token: Equatable {
        case letter(Character)
        case number(Double)
    }
}

/// The marks drawn in place of a logo image for networks that have none to download.
enum NetworkMark {
    /// Bluesky's butterfly (24 x 24), as the web app draws it for the bsky.app server.
    static let butterflyPath =
        "M12 10.8c-1.087-2.114-4.046-6.053-6.798-7.995C2.566.944 1.561 1.266.902 1.565.139 1.908 0 3.08 0 3.768c0 .69.378 5.65.624 6.479.815 2.736 3.713 3.66 6.383 3.364.136-.02.275-.039.415-.056-.138.022-.276.04-.415.056-3.912.58-7.387 2.005-2.83 7.078 5.013 5.19 6.87-1.113 7.823-4.308.953 3.195 2.05 9.271 7.733 4.308 4.267-4.308 1.172-6.498-2.74-7.078a8.741 8.741 0 0 1-.415-.056c.14.017.279.036.415.056 2.67.297 5.568-.628 6.383-3.364.246-.828.624-5.79.624-6.478 0-.69-.139-1.861-.902-2.206-.659-.298-1.664-.62-4.3 1.24C16.046 4.748 13.087 8.687 12 10.8Z"
    static let butterflySize = 24.0
}
