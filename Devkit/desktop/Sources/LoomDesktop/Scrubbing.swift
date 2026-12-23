import Foundation
import LoomCore

final class Scrubbing {
    private(set) weak var hovered: Element?
    private var hoveredValue: Double?
    private weak var previewed: Element?
    private var preview: CGFloat = 0
    private var started: Int32?

    static func takes(_ e: Element) -> Bool { e.kind == .slider && e.style.onScrub != nil && !e.style.vertical && !e.style.disabled }

    static func isBar(_ e: Element) -> Bool { e.kind == .slider && e.style.lineWidth != nil && !e.style.vertical }

    static func isExact(_ e: Element) -> Bool { isBar(e) || Painter.KnobSlider(e) != nil }

    static func fraction(_ e: Element, at local: CGPoint) -> Double {
        if let bar = SeekBar(e) { return bar.fraction(at: local.x) }
        let s = e.style, fraction: CGFloat
        if let slider = Painter.KnobSlider(e) {
            fraction = (local.x - slider.track.minX) / slider.track.width
        } else if s.vertical {
            let travel = e.frame.height - s.padding.top - s.padding.bottom - 16
            fraction = travel > 0 ? (e.frame.height - s.padding.bottom - 8 - local.y) / travel : 1 - local.y / max(1, e.frame.height)
        } else {
            fraction = (local.x - s.padding.leading - 8) / max(1, e.frame.width - s.padding.horizontal - 16)
        }
        return max(0, min(1, Double(fraction)))
    }

    static func value(_ e: Element, at local: CGPoint) -> Double { value(e, fraction(e, at: local)) }

    private static func value(_ e: Element, _ fraction: Double) -> Double { e.style.minValue + fraction * (e.style.maxValue - e.style.minValue) }

    func preview(of e: Element) -> CGFloat? { previewed === e ? preview : nil }

    func hover(_ target: (element: Element, local: CGPoint)?, in runtime: LoomRuntime) {
        if let old = hovered, old !== target?.element {
            hovered = nil
            report(old, "hover", nil, in: runtime)
        }
        guard let (e, local) = target else { return }
        let value = pointed(e, at: local)
        guard hovered !== e || hoveredValue != value else { return }
        hovered = e
        hoveredValue = value
        report(e, "hover", value, in: runtime)
    }

    func track(_ e: Element, to local: CGPoint, began: Bool, in runtime: LoomRuntime) -> Bool {
        guard !e.style.disabled else { return false }
        let isBar = Self.isBar(e), waits = isBar && e.style.linear.fields?["live"]?.isTruthy == false
        if began {
            started = Self.takes(e) && Self.isExact(e) ? e.style.onScrub : nil
            if started != nil { report(e, "start", nil, in: runtime) }
        } else if isBar, hovered === e {
            hover((e, local), in: runtime)
        }
        if waits {
            previewed = e
            preview = CGFloat(Self.fraction(e, at: local))
            report(e, "move", began ? nil : pointed(e, at: local), in: runtime)
        }
        return !waits && !(isBar && began)
    }

    func release(_ e: Element, cancelled: Bool, in runtime: LoomRuntime, write: () -> Void) {
        let action = started
        previewed = nil
        started = nil
        if cancelled {
            if hovered === e { hovered = nil }
            if let action, action == e.style.onScrub { runtime.perform(action: action, on: e, arguments: [.string("end"), .null]) }
        } else if Self.isBar(e) {
            report(e, "end", nil, in: runtime)
            write()
            if e.style.linear != .null { report(e, "move", nil, in: runtime) }
        } else if Self.isExact(e) {
            write()
            report(e, "end", nil, in: runtime)
        }
    }

    private func pointed(_ e: Element, at local: CGPoint) -> Double {
        guard Self.isBar(e), e.style.linear.fields?["scrubUsesControlWidth"]?.isTruthy == true else { return Self.value(e, at: local) }
        return Self.value(e, max(0, min(1, Double(local.x / max(1, e.frame.width)))))
    }

    private func report(_ e: Element, _ phase: String, _ value: Double?, in runtime: LoomRuntime) {
        guard let action = e.style.onScrub, !e.style.disabled else { return }
        runtime.perform(action: action, on: e, arguments: [.string(phase), value.map { .double($0) } ?? .null])
    }
}
