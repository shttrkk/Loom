import CLoomHost
import Foundation
import LoomCore

struct Crossfade {
    struct Picture {
        let name: String
        let tint: Ink?
        let color: Ink

        init(_ name: String, tint: Ink?, color: Ink) {
            self.name = name
            self.tint = name.isEmpty ? nil : tint
            self.color = color
        }

        func matches(_ o: Picture) -> Bool { name == o.name && tint == o.tint }
    }

    struct Layer {
        let picture: Picture
        let share: Double
    }

    enum State { case missing, loading, ready }

    private enum Step { case cut, hold, fade }

    private static let appearing = LoomTimingCurve(.named("easeOut"))
    private static let longest = 600.0
    private static let most = 4

    private(set) var picture: Picture
    var drawn = false
    private let owner: ElementLink
    private var frame: Int
    private var under: [Layer] = []
    private var covers = false
    private var start = 0.0, duration = 0.0

    init(_ picture: Picture, of e: Element, in frame: Int) {
        self.picture = picture
        self.frame = frame
        owner = e.link
    }

    func runs(at time: Double) -> Bool { time >= start && time - start < duration }

    func layers(at time: Double) -> [Layer] {
        guard runs(at: time) else { return [Layer(picture: picture, share: 1)] }
        let part = (time - start) / duration, left = covers ? 1 : 1 - part
        return under.map { Layer(picture: $0.picture, share: $0.share * left) } + [Layer(picture: picture, share: under.isEmpty ? Self.appearing.value(at: part) : part)]
    }

    func next(_ picture: Picture, of e: Element, in frame: Int, at time: Double, host: (String) -> UInt32?, state: (Picture) -> State) -> Crossfade {
        guard owner.element === e, frame - self.frame <= 1 else { return Crossfade(picture, of: e, in: frame) }
        var kept = self
        kept.frame = frame
        guard !picture.matches(self.picture) else {
            kept.picture = picture
            return kept
        }
        switch step(to: picture, e.style, host, state) {
        case .hold: return kept
        case .cut: return Crossfade(picture, of: e, in: frame)
        case .fade:
            var next = Crossfade(picture, of: e, in: frame)
            if drawn { next.under = layers(at: time).filter { $0.share > 0 && !$0.picture.name.isEmpty } }
            if next.under.count > Self.most, let faintest = next.under.indices.min(by: { next.under[$0].share < next.under[$1].share }) { next.under.remove(at: faintest) }
            next.covers = host(picture.name) != nil || picture.name == self.picture.name && !runs(at: time)
            (next.start, next.duration, next.drawn) = (time, min(e.style.crossfade, Self.longest), true)
            return next
        }
    }

    private func step(to new: Picture, _ s: ElementStyle, _ host: (String) -> UInt32?, _ state: (Picture) -> State) -> Step {
        guard s.crossfade > 0 else { return .cut }
        let from = host(picture.name), to = host(new.name)
        guard (from == nil) == (to == nil), to == nil || s.crossfadesHosted && drawn && from != to else { return .cut }
        if new.name.isEmpty { return drawn ? .fade : .cut }
        switch state(new) {
        case .missing: return .cut
        case .loading: return drawn || picture.name.isEmpty ? .hold : .cut
        case .ready: return .fade
        }
    }
}

extension Painter {
    func crossfade(_ e: Element, to picture: Crossfade.Picture, _ c: Canvas, _ rect: CGRect, _ draw: (Crossfade.Picture, Canvas) -> Bool) {
        let area = c.t.bounds(rect), look = look(e)
        guard area.intersects(window), c.clip?.rect.intersects(area) != false else {
            _ = draw(picture, c)
            return
        }
        var fade = look.fade?.next(picture, of: e, in: frames, at: time, host: images.picture) { state($0, c, rect) } ?? Crossfade(picture, of: e, in: frames)
        if fade.runs(at: time) {
            for layer in fade.layers(at: time) where layer.share > 0 {
                var c = c
                c.alpha *= layer.share
                _ = draw(layer.picture, c)
            }
            again(1.0 / 60)
        } else {
            fade.drawn = draw(fade.picture, c)
        }
        look.fade = fade
    }

    private func state(_ picture: Crossfade.Picture, _ c: Canvas, _ rect: CGRect) -> Crossfade.State {
        guard case let .bitmap(id, _)? = images.art(picture.name) else { return .ready }
        guard loom_image_state(id) < 2 else { return .missing }
        loom_clip_push(0, 0, 0, 0)
        defer { loom_clip_pop() }
        return c.image(id, rect, picture: rect, Radii(), time: time, tint: picture.tint) ? .ready : .loading
    }
}
