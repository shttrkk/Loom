import Foundation
import LoomCore

struct ScrollIndicator {
    static let hold = 0.9
    static let fade = 0.3

    struct Track {
        static let hitWidth: CGFloat = 12
        static let margin: CGFloat = 2
        static let shortestThumb: CGFloat = 24

        let edge: CGFloat
        let top: CGFloat
        let length: CGFloat
        let thumb: CGFloat
        let page: CGFloat
        let maxOffset: CGFloat

        init?(_ e: Element) {
            guard e.kind == .scroll, e.style.scrollIndicators, e.maxScrollOffset > 1, e.maxScrollOffset.isFinite else { return nil }
            let insets = e.styleScrollerInsets, above = max(0, insets?.top ?? 0)
            let room = e.frame.height - above - max(0, insets?.bottom ?? 0)
            edge = e.frame.width
            top = above + Self.margin
            length = room - 2 * Self.margin
            thumb = min(length, max(Self.shortestThumb, length * e.frame.height / e.contentSize.height))
            page = max(1, e.frame.height - e.contentInsetTop - e.contentInsetBottom - 24)
            maxOffset = e.maxScrollOffset
            guard length > 0 else { return nil }
        }

        func contains(_ p: CGPoint) -> Bool { p.x >= edge - Self.hitWidth && p.y >= top && p.y < top + length }
        func limited(_ offset: CGFloat) -> CGFloat { min(max(0, offset), maxOffset) }
        func thumbTop(at offset: CGFloat) -> CGFloat { top + (length - thumb) * limited(offset) / maxOffset }
        func offset(thumbTop y: CGFloat) -> CGFloat { limited((y - top) / (length - thumb) * maxOffset) }
        func thumbFrame(at offset: CGFloat, width: CGFloat = 6) -> CGRect {
            CGRect(x: edge - Self.margin - width, y: thumbTop(at: offset), width: width, height: thumb)
        }
    }

    private enum Press { case thumb(grab: CGFloat), track }

    private(set) weak var hovered: Element?
    private var isShown = false
    private weak var scrolled: Element?
    private var scrolledAt = 0.0
    private var press: Press?

    var isPressed: Bool { press != nil }

    mutating func flash(_ e: Element, at time: Double) {
        scrolled = e
        scrolledAt = time
    }

    mutating func hover(_ e: Element?, at time: Double) {
        guard press == nil, hovered !== e else { return }
        if isShown, let hovered { flash(hovered, at: time) }
        (hovered, isShown) = (e, false)
    }

    func opacity(of e: Element, at time: Double) -> Double {
        guard hovered === e || scrolled === e, Track(e) != nil else { return 0 }
        if hovered === e { return 1 }
        return max(0, min(1, (Self.hold + Self.fade - (time - scrolledAt)) / Self.fade))
    }

    mutating func paint(_ e: Element, _ palette: Palette, at time: Double, on c: Canvas) -> Double? {
        let opacity = opacity(of: e, at: time), hovers = hovered === e
        guard opacity > 0, let track = Track(e) else { return nil }
        let frame = track.thumbFrame(at: e.scrollOffset.y, width: hovers ? 7 : 6)
        c.fill(frame, Radii(Double(frame.width) / 2), palette.ink(.token("text"), "text").faded(0.35 * opacity))
        if hovers {
            isShown = true
            return nil
        }
        let rest = Self.hold - (time - scrolledAt)
        return rest > 0 ? rest : 1.0 / 60
    }

    mutating func press(at p: CGPoint, jumps: Bool) -> CGFloat? {
        press = nil
        guard let e = hovered, let track = Track(e), track.contains(p) else { return nil }
        let y = track.thumbTop(at: e.scrollOffset.y)
        if p.y >= y, p.y <= y + track.thumb {
            press = .thumb(grab: (p.y - y) / track.thumb)
            return e.scrollOffset.y
        }
        if jumps {
            press = .thumb(grab: 0.5)
            return drag(to: p) ?? e.scrollOffset.y
        }
        press = .track
        return track.limited(e.scrollOffset.y + (p.y < y ? -track.page : track.page))
    }

    func drag(to p: CGPoint) -> CGFloat? {
        guard case let .thumb(grab)? = press, let track = hovered.flatMap(Track.init), track.length > track.thumb else { return nil }
        return track.offset(thumbTop: p.y - track.thumb * grab)
    }

    mutating func release() { press = nil }
}

extension Screen {
    func scrollView(at p: CGPoint) -> (element: Element, local: CGPoint)? { hit(p) { $0.kind == .scroll && $0.maxScrollOffset > 0 } }

    func scrollIndicator(at p: CGPoint) -> Element? {
        guard let (e, local) = scrollView(at: p), ScrollIndicator.Track(e)?.contains(local) == true else { return nil }
        var top: Element? = hit(p) { $0 === e || takesPointer($0) }?.element ?? e
        while let x = top, x !== e { top = x.parent }
        return top
    }
}
