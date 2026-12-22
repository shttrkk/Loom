import Foundation

public enum LoomModalAppear: Equatable, Sendable {
    case bottomToCenter
    case scaleCenter
    case scaleFrom(CGRect)
    case alpha
    case none
    case animateBackground
}

public struct LoomModalMotion: Equatable, Sendable {
    public enum Change: Equatable, Sendable {
        case opacity(from: Double, to: Double)
        case position(from: CGPoint, to: CGPoint)
        case stretch(from: CGSize, to: CGSize)
        case grow(from: CGFloat, around: CGPoint)
    }

    public let change: Change
    public let duration: Double
    public let isSpring: Bool
    public let holdsEnd: Bool

    public init(_ change: Change, duration: Double, isSpring: Bool = false, holdsEnd: Bool = false) {
        self.change = change
        self.duration = duration
        self.isSpring = isSpring
        self.holdsEnd = holdsEnd
    }

    public static let backdropOpening = LoomModalMotion(.opacity(from: 0, to: 1), duration: 0.15)
    public static let contentBelowOpening = LoomModalMotion(.opacity(from: 0.1, to: 1), duration: 0.4, isSpring: true)
    public static let closing = LoomModalMotion(.opacity(from: 1, to: 0), duration: 0.25, holdsEnd: true)

    public static func landing(from start: CGRect, on target: CGRect) -> [LoomModalMotion] {
        [
            LoomModalMotion(.position(from: start.origin, to: target.origin), duration: 0.25, isSpring: true, holdsEnd: true),
            LoomModalMotion(.stretch(from: CGSize(width: 1, height: 1), to: ratio(target, to: start)), duration: 0.25, isSpring: true, holdsEnd: true),
        ]
    }

    static func ratio(_ rect: CGRect, to full: CGRect) -> CGSize {
        CGSize(width: rect.width / max(1, full.width), height: rect.height / max(1, full.height))
    }
}

public struct LoomModalOpening: Equatable, Sendable {
    public let container: [LoomModalMotion]
    public let effect: LoomModalMotion?

    public init(_ appear: LoomModalAppear, frame: CGRect, fillsBounds: Bool, pixelScale: CGFloat) {
        func fade(_ duration: Double) -> LoomModalMotion { LoomModalMotion(.opacity(from: 0.1, to: 1), duration: duration, isSpring: true) }
        effect = appear == .animateBackground ? LoomModalMotion(.opacity(from: 0, to: 1), duration: 0.2) : nil
        switch appear {
        case .alpha, .animateBackground:
            container = []
        case _ where fillsBounds, .none:
            container = [fade(0.25)]
        case .bottomToCenter:
            let start = CGPoint(x: frame.origin.x, y: frame.origin.y + 100)
            container = [fade(0.25), LoomModalMotion(.position(from: start, to: frame.origin), duration: 0.2, isSpring: true)]
        case .scaleCenter:
            let center = CGPoint(x: (frame.width / 2 * pixelScale).rounded(.down) / pixelScale, y: (frame.height / 2 * pixelScale).rounded(.down) / pixelScale)
            container = [fade(0.25), LoomModalMotion(.grow(from: 0.5, around: center), duration: 0.35, isSpring: true)]
        case let .scaleFrom(rect):
            let start = LoomModalMotion.ratio(rect, to: frame)
            container = [
                fade(0.15),
                LoomModalMotion(.position(from: rect.origin, to: frame.origin), duration: 0.3, isSpring: true),
                LoomModalMotion(.stretch(from: start, to: CGSize(width: 1, height: 1)), duration: 0.3, isSpring: true),
            ]
        }
    }
}
