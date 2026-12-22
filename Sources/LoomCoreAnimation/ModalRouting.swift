import Foundation

public enum LoomModalRouting {
    public enum Key: Equatable, Sendable { case pass, consume, close, escape }
    public enum Click: Equatable, Sendable { case ignore, report, close }

    public static let escapeKey: UInt16 = 53

    public static func key(_ code: UInt16, receivesInput: Bool, closesOnInput: Bool, isComposing: @autoclosure () -> Bool, popover: ((UInt16) -> Bool)?) -> Key {
        guard receivesInput else { return .pass }
        if closesOnInput { return .close }
        if isComposing() { return .pass }
        if popover?(code) == true { return .consume }
        return code == escapeKey ? .escape : .pass
    }

    public static func isOutside(_ point: CGPoint, bounds: CGRect, container: CGRect) -> Bool {
        bounds.contains(point) && !container.contains(point)
    }

    public static func click(beganOutside: Bool, endsOutside: @autoclosure () -> Bool, isReported: Bool, isClosable: Bool) -> Click {
        guard beganOutside, endsOutside() else { return .ignore }
        return isReported ? .report : isClosable ? .close : .ignore
    }
}
