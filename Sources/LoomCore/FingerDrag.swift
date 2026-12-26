import Foundation

public enum LoomFingerReach {
    case scrolls
    case pressesAtOnce
    case dragsAtOnce
    case dragsAfterHold

    public static func of(isInScroll: Bool, isInteractive: @escaping (Element) -> Bool, hit: ((Element) -> Bool) -> Element?) -> Self {
        if let control = hit(isInteractive), control.kind == .chartPreview || RowDrag.leavesPress(to: control.kind) {
            return [.slider, .stepSlider, .colorPicker, .chartPreview].contains(control.kind) && !control.style.disabled ? .dragsAtOnce : .scrolls
        }
        if let (loop, row) = hit({ _ in true })?.reorderableRow, let index = loop.reorderIndex(of: row), loop.movableRange(around: index) != nil { return .dragsAfterHold }
        guard let dragged = hit({ $0.style.onDrag != nil && !$0.style.disabled }), !(dragged.style.yieldsToControls && dragged.isBelowControl(isInteractive: isInteractive, hit: hit)) else { return .scrolls }
        let holds = dragged.style.onLongPress != nil
        let waits = isInScroll || hit { !holds && $0.style.onMenu != nil && !$0.style.disabled || $0.scrollsContent } != nil
        return waits ? .dragsAfterHold : holds ? .pressesAtOnce : .dragsAtOnce
    }
}

public struct LoomFingerDrag {
    public enum Event: UInt32 {
        case down
        case held
        case moved
        case up
        case cancelled
    }

    public enum Step: Equatable {
        case press(CGPoint, lifts: Bool)
        case move(CGPoint)
        case release(CGPoint)
        case menu(CGPoint)
        case cancel
    }

    static let slop: CGFloat = 8

    private var claim: (point: CGPoint, slop: CGFloat, isPressed: Bool)?

    public init() {}

    public var isClaimed: Bool { claim != nil }

    public mutating func follow(_ event: Event, at point: CGPoint, reach: (CGPoint) -> LoomFingerReach) -> [Step] {
        if event == .down || event == .held {
            let reach = reach(point), isPressed = event == .down
            let claims = isPressed ? reach == .pressesAtOnce || reach == .dragsAtOnce : reach == .dragsAfterHold
            claim = claims ? (point, reach == .dragsAtOnce ? 0 : Self.slop, isPressed) : nil
            return claims && isPressed ? [.press(point, lifts: false)] : []
        }
        guard let (last, slop, isPressed) = claim else { return [] }
        let leaves = hypot(point.x - last.x, point.y - last.y) > slop
        if event != .moved { claim = nil } else if leaves { claim = (point, 0, true) }
        switch event {
        case .cancelled: return isPressed ? [.cancel] : []
        case .up where !isPressed: return [.menu(last)]
        case .up: return leaves ? [.move(point), .release(point)] : [.release(last)]
        default: return leaves ? (isPressed ? [] : [.press(last, lifts: true)]) + [.move(point)] : []
        }
    }
}
