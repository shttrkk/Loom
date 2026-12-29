@testable import LoomCore
import XCTest
@testable import LoomUI

final class SwipeWheelTests: XCTestCase {
    func testAHeldEventIsReleasedOnce() {
        let host = Host()
        XCTAssertNil(host.revealWheel.release())
        host.revealWheel.hold("held 7")
        XCTAssertFalse(host.send(.changed, momentum: .changed))
        XCTAssertEqual(host.revealWheel.release(), "held 7")
        XCTAssertNil(host.revealWheel.release())
    }

    private final class Host: LoomSwipeWheelHost {
        var revealWheel = LoomSwipeWheel<String>()
        var revealWheelCandidate: Element?
        var requiresHorizontalRevealStart = false
        var allowsRevealDirection: ((CGFloat) -> Bool)?
        var isRevealScrollInverted = true
        var isRevealActive: Bool { revealedElement != nil }
        var isRevealOpen = false
        var revealedElement: Element?
        var under: Element?
        var begins = true
        var log: [String] = []

        func revealScrollDelta(_ event: CGPoint) -> CGPoint { event }
        func heldRevealScroll(_ event: CGPoint, at point: CGPoint) -> String { "held \(Int(point.x))" }
        func revealElement(at point: CGPoint) -> Element? {
            log.append("find")
            return under
        }
        func beginReveal(_ element: Element, direction: CGFloat) -> Bool {
            log.append("begin \(Int(direction))")
            if begins { revealedElement = element }
            return begins
        }
        func updateReveal(translation: CGFloat, velocity: CGFloat?) { log.append("update \(Int(translation))") }
        func endReveal(translation: CGFloat, velocity: CGFloat?, cancelled: Bool) { log.append("end \(Int(translation)) \(cancelled)") }
        func closeReveal(animated: Bool) { log.append("close \(animated)") }
        func revealScrollStarted() { log.append("started") }
        func claimRevealScroll(_ event: CGPoint) { log.append("claim") }
        func replayRevealScroll(_ held: String) { log.append("replay " + held) }

        func send(_ phase: LoomEventPhase, _ dx: CGFloat = 0, _ dy: CGFloat = 0, momentum: LoomEventPhase = [], at point: CGPoint? = CGPoint(x: 3, y: 0)) -> Bool {
            log = []
            return revealScrollWheel(CGPoint(x: dx, y: dy), phase: phase, momentum: momentum, at: point)
        }
    }

    private func row(rightToLeft: Bool = false) -> Element {
        let row = Element(node: 0, kind: .hstack)
        if rightToLeft { row.storedDirection = Element.directionRTL }
        return row
    }

}
