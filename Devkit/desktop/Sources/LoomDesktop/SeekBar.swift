import Foundation
import LoomCore

struct SeekBar {
    struct Fills: Equatable {
        var loaded: [CGRect] = []
        var preview: CGRect?
        var progress = CGRect.zero
    }

    let track: CGRect
    private let height: CGFloat
    private let scale: CGFloat
    private let options: [String: Value]

    init?(_ e: Element, scale: CGFloat = 1) {
        let s = e.style
        guard e.kind == .slider, !s.vertical, let lineWidth = s.lineWidth, lineWidth.isFinite, let options = s.linear.fields else { return nil }
        (height, self.scale, self.options) = (e.frame.height, max(1, scale), options)
        let padding = s.logicalPadding, thickness = max(0, lineWidth), y: CGFloat
        switch options["align"]?.text {
        case "center": y = Self.floor((height - thickness) / 2, self.scale)
        case "top": y = 0
        default: y = height - thickness
        }
        track = CGRect(x: padding.leading, y: y, width: max(0, e.frame.width - padding.horizontal), height: thickness)
    }

    var corners: Radii { Radii(options["round"]?.isTruthy == true ? Double(track.height) / 2 : 0) }
    var progressCorners: Radii { number("radius").map { Radii(Double($0)) } ?? corners }
    var scrubber: String { options["scrubber"]?.text ?? "" }
    var loadedColor: ColorRef? { options["fetchingColor"].flatMap { ColorRef($0) } }
    var previewColor: ColorRef? { options["previewColor"].flatMap { ColorRef($0) } }

    func fraction(at x: CGFloat) -> Double {
        track.width > 0 ? Double(Self.unit((x - track.minX) / track.width)) : 0
    }

    func fills(value: CGFloat, played: CGFloat? = nil) -> Fills {
        var fills = Fills()
        if let fetching = number("fetching"), fetching > 0 { fills.loaded.append(part(0, length(fetching))) }
        for range in (options["ranges"]?.asList ?? []).lazy.compactMap({ Self.range($0) }).filter({ $0.contains(value) }).prefix(64) {
            fills.loaded.append(part(Self.unit(range.lowerBound) * track.width, Self.unit(range.upperBound) * track.width))
        }
        if let preview = number("preview"), Self.unit(preview) > value { fills.preview = part(0, length(preview)) }
        fills.progress = part(0, played.map { $0 * track.width } ?? progress(value))
        return fills
    }

    func frame(ofScrubber image: CGSize, value: CGFloat, played: CGFloat? = nil) -> CGRect {
        let middle = track.minX + (played.map { $0 * track.width } ?? progress(value)) - image.width / 2
        let x = played == nil ? max(0, min(middle, track.maxX - image.width)) : middle
        return CGRect(x: x, y: Self.floor((height - image.height) / 2, scale), width: image.width, height: image.height)
    }

    private func progress(_ value: CGFloat) -> CGFloat {
        Self.floor(max(track.width * value, options["minimum"]?.isTruthy == true ? track.height : 0), scale)
    }

    private func length(_ fraction: CGFloat) -> CGFloat { Self.floor(track.width * Self.unit(fraction), scale) }

    private func part(_ from: CGFloat, _ to: CGFloat) -> CGRect {
        CGRect(x: track.minX + from, y: track.minY, width: to - from, height: track.height)
    }

    private func number(_ name: String) -> CGFloat? { options[name]?.asDouble.map { CGFloat($0) } }

    private static func range(_ value: Value) -> Range<CGFloat>? {
        guard let ends = value.asList, ends.count == 2, let low = ends[0].asDouble, let high = ends[1].asDouble, low <= high else { return nil }
        return CGFloat(low)..<CGFloat(high)
    }

    private static func unit(_ x: CGFloat) -> CGFloat { x > 0 ? min(x, 1) : 0 }

    private static func floor(_ x: CGFloat, _ scale: CGFloat) -> CGFloat { (x * scale).rounded(.down) / scale }
}

final class Playbacks {
    struct Run {
        private let begin: Double
        private let offset: Double
        private let speed: Double
        private let duration: Double
        private let seek: Double?

        init?(_ playback: Value, at time: Double, uptime: Double) {
            guard let fields = playback.fields, let duration = fields["duration"]?.asDouble, duration.isFinite, duration > 0 else { return nil }
            begin = fields["begin"]?.asDouble.map { $0 - uptime + time } ?? time
            offset = fields["offset"]?.asDouble ?? 0
            speed = fields["speed"]?.asDouble ?? 1
            seek = fields["seek"]?.asDouble?.rounded(.towardZero)
            self.duration = duration
            guard begin.isFinite, offset.isFinite, speed.isFinite else { return nil }
        }

        private func elapsed(at time: Double) -> Double { offset + (time - begin) * speed }

        func played(at time: Double) -> CGFloat { CGFloat(max(0, min(1, elapsed(at: time) / duration))) }

        func continues(as next: Run, at time: Double) -> Bool {
            (seek, speed, duration) == (next.seek, next.speed, next.duration) && (speed <= 0 || elapsed(at: time) < duration) && abs(elapsed(at: time) - next.elapsed(at: time)) < 0.2
        }

        func wait(at time: Double, steps: Double) -> Double? {
            guard speed != 0 else { return nil }
            let done = speed > 0 ? elapsed(at: time) : duration - elapsed(at: time)
            guard done < duration else { return nil }
            return (done < 0 ? -done : min(duration / max(1, steps), duration - done)) / abs(speed)
        }
    }

    private struct Entry {
        weak var element: Element?
        let source: Value
        let run: Run
    }

    private var entries: [ObjectIdentifier: Entry] = [:]

    func run(of e: Element, at time: Double, uptime: Double) -> Run? {
        let id = ObjectIdentifier(e), source = e.style.playback
        guard source != .null else {
            entries[id] = nil
            return nil
        }
        let known = entries[id].flatMap { $0.element === e ? $0 : nil }
        if let known, known.source == source { return known.run }
        guard let next = Run(source, at: time, uptime: uptime) else {
            entries[id] = nil
            return nil
        }
        if known == nil { entries = entries.filter { $0.value.element != nil } }
        let run = known.flatMap { $0.run.continues(as: next, at: time) ? $0.run : nil } ?? next
        entries[id] = Entry(element: e, source: source, run: run)
        return run
    }
}

extension Painter {
    func playback(of e: Element) -> Playbacks.Run? { scrubbing.preview(of: e) == nil ? playbacks.run(of: e, at: time, uptime: uptime) : nil }

    func seekBar(_ bar: SeekBar, _ e: Element, _ c: Canvas, _ bounds: CGRect, _ radii: Radii) {
        guard radii.isZero else { return c.clipping(bounds, radii) { seekBar(bar, e, $0, bounds, Radii()) } }
        let value = sliderFraction(e), run = playback(of: e), played = run?.played(at: time)
        let fills = bar.fills(value: value, played: played)
        c.fill(bar.track, bar.corners, palette.ink(e.style.background))
        c.clipping(bar.track, bar.corners) { c in
            func fill(_ part: CGRect, _ corners: Radii, _ ink: Ink?) { c.fill(part, corners.clamped(part.size), ink) }
            for part in fills.loaded { fill(part, bar.corners, palette.ink(bar.loadedColor, "disabledTrack")) }
            if let part = fills.preview { fill(part, Radii(), palette.ink(bar.previewColor)) }
            fill(fills.progress, bar.progressCorners, palette.ink(e.style.tint, "accent"))
        }
        if !bar.scrubber.isEmpty, let size = images.size(bar.scrubber) { image(e, bar.scrubber, c, bar.frame(ofScrubber: size, value: value, played: played), Radii(), isPlain: true) }
        if let wait = run?.wait(at: time, steps: Double(bar.track.width) * scale * 4) { again(max(1.0 / 60, min(60, wait))) }
    }
}
