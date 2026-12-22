import Foundation
import LoomCore

struct PressScale {
    static let duration = 0.3
    private static let steps = 64.0
    private static let spring: LoomSpringCurve = {
        let mass = 5.0, stiffness = 900.0, damping = 88.0
        let omega = (stiffness / mass).squareRoot(), ratio = damping / (2 * (stiffness * mass).squareRoot())
        let decay = ratio * omega, damped = omega * (1 - ratio * ratio).squareRoot()
        let settling = log((1 + decay / damped) * 1000) / decay
        return LoomSpringCurve(omega: omega * settling / duration, damping: ratio)
    }()

    private struct Motion {
        let element: Element
        let target: Double
        let down: Bool
        var start: Double?
        var progress = 0.0
        var settled = false

        var scale: Double { 1 + (target - 1) * (down ? progress : 1 - progress) }
    }

    private var motions: [Motion] = []

    static func applies(to e: Element) -> Bool {
        switch e.kind {
        case .toggle, .slider, .stepSlider, .segments: return false
        default: return e.style.pressScale != 1 && !Field.takes(e)
        }
    }

    private static func progress(after elapsed: Double) -> Double {
        guard elapsed < duration else { return 1 }
        return ((1 - spring.remaining(at: max(0, elapsed))) * steps).rounded() / steps
    }

    mutating func set(_ e: Element, down: Bool) {
        let index = motions.firstIndex { $0.element === e }
        if let index, motions[index].down {
            if !down { motions[index] = Motion(element: e, target: motions[index].target, down: false) }
            return
        }
        guard down, Self.applies(to: e) else { return }
        if let index { motions.remove(at: index) }
        motions.append(Motion(element: e, target: Double(e.style.pressScale), down: true))
    }

    mutating func advance(to time: Double) -> Bool {
        for i in motions.indices {
            let start = motions[i].start ?? time
            motions[i].start = start
            motions[i].progress = Self.progress(after: time - start)
            motions[i].settled = time - start >= Self.duration
        }
        motions.removeAll { $0.settled && !$0.down }
        return motions.contains { !$0.settled }
    }

    func moves(_ e: Element) -> Bool { motions.contains { $0.element === e } }

    func pose(_ e: Element) -> Affine {
        let pose = Painter.pose(e)
        guard let scale = motions.first(where: { $0.element === e })?.scale, scale != 1 else { return pose }
        let x = Double(e.frame.width) / 2, y = Double(e.frame.height) / 2
        return Affine.translation(-x, -y).then(.scale(scale, scale)).then(.translation(x, y)).then(pose)
    }
}
