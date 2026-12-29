import LoomCore

enum ShaderEffect: String {
    case grayscale, tint, shimmer, noise, wave, ripple, pixellate, mosaic, glow, identity, scatter, document

    init?(_ e: Element) {
        let spec = LoomShaderSpec(e.style.shader)
        guard Self.covers(e), !spec.fill, spec.instances == .null, !spec.name.isEmpty, let passes = Self.passes(of: spec.passes),
              spec.name != "identity" || !passes.isEmpty else { return nil }
        self = Self(rawValue: spec.name) ?? .document
    }

    static func passes(of value: Value) -> [LoomShaderPass]? {
        value == .null ? [] : LoomShaderPass.list(value, trusted: false) { _ in [] }
    }

    static func covers(_ e: Element) -> Bool {
        #if LOOM_ANDROID_DEMO
        return false
        #else
        switch e.kind {
        case .scroll, .hscroll, .textField, .searchField, .tokenField, .media: return false
        default: return true
        }
        #endif
    }
}

extension LoomShaderPass {
    var blurFlags: UInt32 { (extendsEdges ? 1 : 0) | (linearLight ? 2 : 0) | (within == nil ? 0 : 4) }
}

final class EffectClock {
    fileprivate weak var owner: Element?
    fileprivate let time = ShaderTime()
    fileprivate var frames = 0

    var isNeeded: Bool { owner.map { ShaderEffect($0) != nil } ?? false }

    fileprivate init(_ owner: Element) { self.owner = owner }
}

extension Painter {
    func shownEffectFrames(_ e: Element) -> Int { effectClock(e, starts: false)?.frames ?? 0 }

    fileprivate func effectClock(_ e: Element, starts: Bool) -> EffectClock? {
        let id = ObjectIdentifier(e)
        if let known = effectClocks[id], known.owner === e { return known }
        guard starts else { return nil }
        let clock = EffectClock(e)
        effectClocks[id] = clock
        return clock
    }

    fileprivate func effectTime(_ e: Element, running: Bool, start: Double, end: Double) -> (seconds: Double, moving: Bool)? {
        guard let clock = effectClock(e, starts: running) else { return nil }
        clock.frames += 1
        let moving = clock.time.sample(LoomShaderSpec(e.style.shader).clock, running: running, in: self, start: start, end: end)
        return (clock.time.seconds, moving)
    }
}
