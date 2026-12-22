import Foundation

public struct LoomModalStack: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public let window: ObjectIdentifier?
        public let receivesInput: Bool
        public let showsDim: Bool

        public init(window: ObjectIdentifier?, receivesInput: Bool, showsDim: Bool) {
            self.window = window
            self.receivesInput = receivesInput
            self.showsDim = showsDim
        }
    }

    public let entries: [Entry]

    public init(_ entries: [Entry]) { self.entries = entries }

    public func top(in window: ObjectIdentifier?) -> Int? { entries.lastIndex { $0.window == window && $0.receivesInput } }

    public func dimOwner(in window: ObjectIdentifier?) -> Int? { entries.lastIndex { $0.window == window && $0.showsDim } }
}

public enum LoomModalDim {
    public static let steps = (0...10).map { CGFloat($0) / 10 }

    public static func isShared(alpha: CGFloat, fillsBounds: Bool, hasEffect: Bool) -> Bool {
        !fillsBounds && !hasEffect && alpha > 0 && alpha < 1
    }

    public static func alphas(own: CGFloat, other: CGFloat, showing: Bool) -> [CGFloat] {
        steps.map { step in
            let otherOpacity = showing ? 1 - step : step
            return max(0, 1 - (1 - own) / (1 - other * otherOpacity))
        }
    }
}
