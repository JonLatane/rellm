import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// How tall the Events calendar is: it takes the room its page has left below it (a Mac window, an iPad), and never less than it
/// needs to be usable, in which case the page scrolls. `room` is the height the page shows at once, `top` how far below the start of
/// the page's content the grid begins (nil: not measured yet). A strip (Home's, a profile's) has the fixed, shorter size.
public enum CalendarFill {
    /// What is left free between the calendar and the end of the page.
    public static let bottomGap: CGFloat = 12

    private static func rest(room: CGFloat, top: CGFloat?) -> CGFloat {
        guard let top, room.isFinite, top.isFinite else { return 0 }
        return max(0, room - top - bottomGap)
    }

    /// The hours' own scroll view, for a day `content` points tall. At least 55% of the page up to 460 (300 in a strip) -- on a phone on
    /// its side it is already a scrolling thing in a page barely taller than it -- and never under 180, the least that is usable.
    public static func hours(room: CGFloat, top: CGFloat?, strip: Bool, content: CGFloat) -> CGFloat {
        let least = max(180, min(strip ? 300 : 460, room * 0.55))
        guard !strip else { return least }
        return max(least, min(content, rest(room: room, top: top)))
    }

    /// One day's cell in a month of `weeks` weeks. (Months of different lengths fill the same room, so sliding from one to the next
    /// changes nothing below them.)
    public static func monthCell(weeks: Int, room: CGFloat, top: CGFloat?, strip: Bool) -> CGFloat {
        guard !strip else { return 74 }
        return max(96, rest(room: room, top: top) / CGFloat(max(weeks, 1)))
    }

    /// How many events a month's cell lists under the day's number, with room for "+N more".
    public static func chips(cellHeight: CGFloat) -> Int {
        max(1, Int((cellHeight - 38) / 15.5))
    }
}
