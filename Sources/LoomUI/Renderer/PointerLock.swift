import CLoomHost
import Foundation
import LoomCore

public struct PointerCapture {
    public static let system = PointerCapture(lock: loom_pointer_lock, isLocked: loom_pointer_locked, move: {
        let move = loom_pointer_move()
        return CGSize(width: Double(move.dx), height: Double(move.dy))
    }, unlock: loom_pointer_unlock)

    var lock: () -> Bool
    var isLocked: () -> Bool
    var move: () -> CGSize
    var unlock: () -> Void
}

public final class PointerLock {
    static var capture = RenderWindows.current.pointer
    static var hint: String? = "Press Esc to exit"
    public fileprivate(set) static var current: PointerLock?

    public static var active: PointerLock? {
        guard let look = current, look.window === RenderWindows.current else { return nil }
        if look.isValid { return look }
        look.release()
        return nil
    }

    private let window = RenderWindows.current
    private weak var screen: Screen?
    private let place: CGPoint

    fileprivate init(on screen: Screen, at place: CGPoint) {
        self.screen = screen
        self.place = place
    }

    private var hostValid: Bool {
        screen.map { RenderWindows.current.screen === $0.top && !$0.top.showsMenu && !$0.top.editing && $0.isShownInTree } == true
    }

    private var isValid: Bool {
        hostValid && screen?.hostedPage?.observe([.string("lookLock"), .string("valid"), .bool(Self.capture.isLocked())])?.firstFlag == true
    }

    private func send(_ args: [Value], collects: Bool = true, reply: ((inout LoomRustReader) -> Void)? = nil) -> UInt8 {
        let locked = Self.capture.isLocked()
        let move = locked && collects ? Self.capture.move() : .zero
        return screen?.hostedPage?.pointerLock(args + [.bool(locked), .double(move.width), .double(move.height)], reply: reply) ?? 0
    }

    private func finish(unlock: Bool) {
        if Self.current === self { Self.current = nil }
        if unlock { Self.capture.unlock() }
        screen?.endScrollRoute(.ended)
        loom_host_redraw()
    }

    func release() {
        guard Self.current === self else { return }
        finish(unlock: send([.string("release")]) != 0)
    }

    public static func frame(scale: Double) {
        guard let look = active else { return }
        let flags = look.send([.string("frame"), .double(scale), .bool(look.hostValid)])
        if flags & 1 != 0 { look.finish(unlock: flags & 2 != 0) }
    }

    public func route(_ kind: UInt32, _ p: CGPoint, button: UInt32) -> CGPoint? {
        var spot: CGPoint?
        let flags = send([.string("route"), .int(Int(kind)), .double(p.x), .double(p.y), .int(Int(button))], collects: kind == 0 || kind == 1 && button == 1) {
            if let x = $0.double(), let y = $0.double() { spot = CGPoint(x: x, y: y) }
        }
        if flags & 4 != 0 { finish(unlock: flags & 8 != 0) }
        else if flags & 2 != 0 { loom_host_redraw() }
        return spot
    }

    public static func end(in window: LoomRenderWindow) { if current?.window === window { current?.release() } }
    public static func end() { current?.release() }
    public static func end(on screen: Screen) { if current?.screen === screen { current?.release() } }
    public func start(at p: CGPoint) { _ = screen?.hostedPage?.observe([.string("lookLock"), .string("start"), .double(p.x), .double(p.y)]) }
    public func scroll(dx: Double, dy: Double, precise: Bool) { screen?.scrollAction(at: place, dx: dx, dy: dy, precise: precise) }
    public func pinch(by magnification: Double, _ phase: Screen.Pinch) { screen?.pinch(place, by: magnification, phase) }
    public func twist(by degrees: Double, _ phase: Screen.Pinch) { screen?.twist(place, by: degrees, phase) }

    public static func takesKey(_ name: String, modifiers: UInt32) -> Bool {
        guard let look = active else { return false }
        let flags = look.send([.string("key"), .string(name), .int(Int(modifiers))])
        guard flags & 1 != 0 else { return false }
        let root = look.screen?.top
        look.finish(unlock: flags & 4 != 0)
        guard flags & 2 != 0 else { return false }
        if RenderWindows.current.stage?.offersKey(name, modifiers: modifiers) != true { _ = root?.takes(name, modifiers: modifiers) }
        return true
    }

    static func holds(_ screen: Screen) -> Bool { current?.screen === screen }

    static func shownHint(on screen: Screen, at time: Double) -> (text: String, elapsed: Double)? {
        hintQuery(on: screen, at: time).map { ($0.text, $0.elapsed) }
    }

    static func paintHint(on screen: Screen, _ canvas: Canvas, at time: Double) -> Double? {
        guard let info = hintQuery(on: screen, at: time), let opacity = info.opacity, let delay = info.delay else { return nil }
        screen.painter.paint(hint: info.text, opacity: opacity, in: screen.size, on: canvas)
        return delay
    }

    private static func hintQuery(on screen: Screen, at time: Double) -> (text: String, elapsed: Double, opacity: Double?, delay: Double?)? {
        guard let page = screen.hostedPage,
              var r = page.observe([.string("lookLock"), .string("hint"), screen.inputCaptureHint.map(Value.string) ?? .null, hint.map(Value.string) ?? .null, screen.captureHintStart.map(Value.double) ?? .null, .double(time), .double(screen.size.width)]),
              r.byte() == 1, let text = r.text(), let elapsed = r.double(), let canPaint = r.byte() else { return nil }
        return canPaint == 1 ? (text, elapsed, r.double(), r.double()) : (text, elapsed, nil, nil)
    }
}

extension Screen {
    var isShownInTree: Bool { parent == nil || parent?.nested.values.contains { $0 === self } == true && parent?.isShownInTree == true }

    func startsLook(at p: CGPoint, modifiers: UInt32) -> Bool {
        guard let page = hostedPage,
              page.observe([.string("lookLock"), .string("canBegin"), .double(p.x), .double(p.y), .double(size.width), .double(size.height), .int(Int(modifiers)), .bool(painter.isActive()), .bool(top.showsMenu), .bool(PointerLock.current != nil), inputCaptureHint.map(Value.string) ?? .null, PointerLock.hint.map(Value.string) ?? .null])?.firstFlag == true,
              PointerLock.capture.lock() else { return false }
        guard page.pointerLock([.string("begin"), .double(p.x), .double(p.y), .double(clock.now), .double(max(0.01, Double(painter.scale)))]) == 1 else { PointerLock.capture.unlock(); return false }
        PointerLock.current = PointerLock(on: self, at: p)
        loom_host_redraw()
        return true
    }
}

extension Painter {
    func paint(hint text: String, opacity: Double, in size: CGSize, on canvas: Canvas) {
        var face = palette.face(.init())
        (face.size, face.weight) = (12, 500)
        let block = type.block(Typesetter.Key(spans: [Span(text: text, face: face, ink: palette.ink(.token("background"), "background"))], width: Double(max(40, size.width - 40)), limit: 1))
        let plan = LoomCaptureHintPlan(text: block.size, width: size.width, top: 0), canvas = canvas.opaque(opacity)
        canvas.fill(plan.frame, Radii(Double(plan.frame.height / 2)), palette.ink(.token("text"), "text").opaque(0.86))
        canvas.text(block, x: Double(plan.frame.minX + plan.label.minX), y: Double(plan.frame.minY + plan.label.minY), width: Double(plan.label.width), align: .start)
    }
}
