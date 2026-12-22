import Foundation
import LoomCoreAnimation
import XCTest

final class ModalDecisionsTests: XCTestCase {
    private let frame = CGRect(x: 100, y: 60, width: 300, height: 200)
    private let unit = CGSize(width: 1, height: 1)

    private func opening(_ appear: LoomModalAppear, fillsBounds: Bool = false, pixelScale: CGFloat = 2) -> LoomModalOpening {
        LoomModalOpening(appear, frame: frame, fillsBounds: fillsBounds, pixelScale: pixelScale)
    }

    private func fade(_ duration: Double) -> LoomModalMotion {
        LoomModalMotion(.opacity(from: 0.1, to: 1), duration: duration, isSpring: true)
    }

    func testContentNeverGetsSmallerThanTwoPoints() {
        XCTAssertEqual(LoomModalLayout.contentSize(CGSize(width: 300, height: 200)), CGSize(width: 300, height: 200))
        XCTAssertEqual(LoomModalLayout.contentSize(CGSize(width: 0, height: 200)), CGSize(width: 2, height: 200))
        XCTAssertEqual(LoomModalLayout.contentSize(CGSize(width: 300, height: -5)), CGSize(width: 300, height: 2))
    }

    func testBorderSurroundsContentWithOnePoint() {
        let content = CGSize(width: 300, height: 200)
        let bordered = LoomModalLayout.containerSize(content: content, hasBorder: true)
        XCTAssertEqual(bordered, CGSize(width: 302, height: 202))
        XCTAssertEqual(LoomModalLayout.contentFrame(in: bordered, hasBorder: true), CGRect(x: 1, y: 1, width: 300, height: 200))
        XCTAssertEqual(LoomModalLayout.containerSize(content: content, hasBorder: false), content)
        XCTAssertEqual(LoomModalLayout.contentFrame(in: content, hasBorder: false), CGRect(origin: .zero, size: content))
    }

    func testCenteringRoundsTheOriginAndKeepsTheSize() {
        XCTAssertEqual(LoomModalLayout.centered(CGSize(width: 302, height: 202), in: CGSize(width: 500, height: 400)),
                       CGRect(x: 99, y: 99, width: 302, height: 202))
        XCTAssertEqual(LoomModalLayout.centered(CGSize(width: 101, height: 50.5), in: CGSize(width: 200, height: 100)),
                       CGRect(x: 50, y: 25, width: 101, height: 50.5))
        XCTAssertEqual(LoomModalLayout.centered(CGSize(width: 301, height: 100), in: CGSize(width: 200, height: 100)),
                       CGRect(x: -51, y: 0, width: 301, height: 100))
    }

    func testFooterSitsAtTheBottomAndNeverOutgrowsTheContent() {
        let content = CGSize(width: 300, height: 200)
        XCTAssertEqual(LoomModalLayout.footer(height: 50, in: content), CGRect(x: 0, y: 150, width: 300, height: 50))
        XCTAssertEqual(LoomModalLayout.footer(height: 260, in: content), CGRect(x: 0, y: 0, width: 300, height: 200))
        XCTAssertEqual(LoomModalLayout.footer(height: 0, in: content), CGRect(x: 0, y: 200, width: 300, height: 0))
    }

    func testBottomToCenterRisesFromAHundredPointsAway() {
        let rise = LoomModalMotion(.position(from: CGPoint(x: 100, y: 160), to: CGPoint(x: 100, y: 60)), duration: 0.2, isSpring: true)
        XCTAssertEqual(opening(.bottomToCenter).container, [fade(0.25), rise])
        XCTAssertNil(opening(.bottomToCenter).effect)
    }

    func testScaleCenterGrowsAroundThePixelAlignedMiddle() {
        func center(_ size: CGSize, _ pixelScale: CGFloat) -> LoomModalMotion? {
            LoomModalOpening(.scaleCenter, frame: CGRect(origin: frame.origin, size: size), fillsBounds: false, pixelScale: pixelScale).container.last
        }
        func grow(_ x: CGFloat, _ y: CGFloat) -> LoomModalMotion {
            LoomModalMotion(.grow(from: 0.5, around: CGPoint(x: x, y: y)), duration: 0.35, isSpring: true)
        }
        XCTAssertEqual(opening(.scaleCenter).container, [fade(0.25), grow(150, 100)])
        XCTAssertEqual(center(CGSize(width: 301, height: 203), 1), grow(150, 101))
        XCTAssertEqual(center(CGSize(width: 301, height: 203), 2), grow(150.5, 101.5))
        XCTAssertEqual(center(CGSize(width: 301.5, height: 203), 2), grow(150.5, 101.5))
    }

    func testScaleFromStretchesTheSourceRectIntoTheFrame() {
        let source = CGRect(x: 10, y: 20, width: 75, height: 100)
        XCTAssertEqual(opening(.scaleFrom(source)).container, [
            fade(0.15),
            LoomModalMotion(.position(from: source.origin, to: frame.origin), duration: 0.3, isSpring: true),
            LoomModalMotion(.stretch(from: CGSize(width: 0.25, height: 0.5), to: unit), duration: 0.3, isSpring: true),
        ])
        let empty = LoomModalOpening(.scaleFrom(source), frame: .zero, fillsBounds: false, pixelScale: 2)
        XCTAssertEqual(empty.container.last?.change, .stretch(from: CGSize(width: 75, height: 100), to: unit))
    }

    func testQuietOpeningsLeaveTheContainerStill() {
        XCTAssertEqual(opening(.none).container, [fade(0.25)])
        XCTAssertEqual(opening(.alpha).container, [])
        XCTAssertNil(opening(.alpha).effect)
        for fillsBounds in [false, true] {
            let background = opening(.animateBackground, fillsBounds: fillsBounds)
            XCTAssertEqual(background.container, [])
            XCTAssertEqual(background.effect, LoomModalMotion(.opacity(from: 0, to: 1), duration: 0.2))
        }
    }

    func testFullScreenOnlyFades() {
        for appear in [LoomModalAppear.bottomToCenter, .scaleCenter, .scaleFrom(frame), .none] {
            XCTAssertEqual(opening(appear, fillsBounds: true), LoomModalOpening(.none, frame: frame, fillsBounds: false, pixelScale: 2))
        }
        XCTAssertEqual(opening(.alpha, fillsBounds: true).container, [])
    }

    func testBackdropAndContentBelowFades() {
        XCTAssertEqual(LoomModalMotion.backdropOpening, LoomModalMotion(.opacity(from: 0, to: 1), duration: 0.15))
        XCTAssertEqual(LoomModalMotion.contentBelowOpening, fade(0.4))
        XCTAssertEqual(LoomModalMotion.closing, LoomModalMotion(.opacity(from: 1, to: 0), duration: 0.25, holdsEnd: true))
    }

    func testLandingHoldsTheTargetRect() {
        let target = CGRect(x: 10, y: 20, width: 75, height: 50)
        XCTAssertEqual(LoomModalMotion.landing(from: frame, on: target), [
            LoomModalMotion(.position(from: frame.origin, to: target.origin), duration: 0.25, isSpring: true, holdsEnd: true),
            LoomModalMotion(.stretch(from: unit, to: CGSize(width: 0.25, height: 0.25)), duration: 0.25, isSpring: true, holdsEnd: true),
        ])
        XCTAssertEqual(LoomModalMotion.landing(from: .zero, on: target).last?.change, .stretch(from: unit, to: CGSize(width: 75, height: 50)))
    }

    func testInputAndDimBelongToTheLastEligibleModalOfTheWindow() {
        let first = NSObject(), second = NSObject()
        let a = ObjectIdentifier(first), b = ObjectIdentifier(second)
        let stack = LoomModalStack([
            .init(window: a, receivesInput: true, showsDim: true),
            .init(window: a, receivesInput: true, showsDim: false),
            .init(window: a, receivesInput: false, showsDim: false),
            .init(window: b, receivesInput: false, showsDim: true),
            .init(window: nil, receivesInput: true, showsDim: false),
        ])
        XCTAssertEqual(stack.top(in: a), 1)
        XCTAssertEqual(stack.dimOwner(in: a), 0)
        XCTAssertNil(stack.top(in: b))
        XCTAssertEqual(stack.dimOwner(in: b), 3)
        XCTAssertEqual(stack.top(in: nil), 4)
        XCTAssertNil(stack.dimOwner(in: nil))
        XCTAssertNil(LoomModalStack([]).top(in: a))
    }

    func testOnlyATranslucentDimWithoutEffectIsShared() {
        XCTAssertTrue(LoomModalDim.isShared(alpha: 0.4, fillsBounds: false, hasEffect: false))
        XCTAssertFalse(LoomModalDim.isShared(alpha: 0, fillsBounds: false, hasEffect: false))
        XCTAssertFalse(LoomModalDim.isShared(alpha: 1, fillsBounds: false, hasEffect: false))
        XCTAssertFalse(LoomModalDim.isShared(alpha: 0.4, fillsBounds: true, hasEffect: false))
        XCTAssertFalse(LoomModalDim.isShared(alpha: 0.4, fillsBounds: false, hasEffect: true))
    }

    func testStackedDimsKeepTheirCombinedOpacityWhileHandingOver() {
        for showing in [true, false] {
            let alphas = LoomModalDim.alphas(own: 0.4, other: 0.4, showing: showing)
            XCTAssertEqual(alphas.count, LoomModalDim.steps.count)
            for (step, alpha) in zip(LoomModalDim.steps, alphas) {
                let other = 0.4 * (showing ? 1 - step : step)
                XCTAssertEqual(1 - (1 - alpha) * (1 - other), 0.4, accuracy: 1e-9)
            }
            XCTAssertEqual(alphas.first ?? -1, showing ? 0 : 0.4, accuracy: 1e-9)
            XCTAssertEqual(alphas.last ?? -1, showing ? 0.4 : 0, accuracy: 1e-9)
        }
        XCTAssertEqual(LoomModalDim.alphas(own: 0.2, other: 0.6, showing: true).first, 0)
        XCTAssertEqual(LoomModalDim.steps.first, 0)
        XCTAssertEqual(LoomModalDim.steps.last, 1)
    }

    func testKeysReachOnlyTheModalThatReceivesInput() {
        var asked: [UInt16] = []
        func route(_ code: UInt16, receives: Bool = true, closes: Bool = false, composing: Bool = false, handled: Bool? = nil) -> LoomModalRouting.Key {
            let popover = handled.map { handled in { (code: UInt16) -> Bool in asked.append(code); return handled } }
            return LoomModalRouting.key(code, receivesInput: receives, closesOnInput: closes, isComposing: composing, popover: popover)
        }
        XCTAssertEqual(route(53), .escape)
        XCTAssertEqual(route(36), .pass)
        XCTAssertEqual(route(53, receives: false, closes: true, handled: true), .pass)
        XCTAssertEqual(route(36, closes: true, composing: true, handled: true), .close)
        XCTAssertEqual(route(53, composing: true, handled: true), .pass)
        XCTAssertEqual(asked, [])
        XCTAssertEqual(route(53, handled: true), .consume)
        XCTAssertEqual(route(125, handled: true), .consume)
        XCTAssertEqual(route(53, handled: false), .escape)
        XCTAssertEqual(route(125, handled: false), .pass)
        XCTAssertEqual(asked, [53, 125, 53, 125])
    }

    func testOutsideMeansInsideTheBackdropButNotTheContainer() {
        let bounds = CGRect(x: 0, y: 0, width: 500, height: 400)
        func outside(_ x: CGFloat, _ y: CGFloat) -> Bool { LoomModalRouting.isOutside(CGPoint(x: x, y: y), bounds: bounds, container: frame) }
        XCTAssertTrue(outside(10, 10))
        XCTAssertFalse(outside(100, 60))
        XCTAssertFalse(outside(399, 259))
        XCTAssertTrue(outside(400, 260))
        XCTAssertFalse(outside(500, 10))
        XCTAssertFalse(outside(-1, 10))
    }

    func testABackgroundClickMustBeginAndEndOutside() {
        func click(_ began: Bool, _ ends: Bool, reported: Bool = false, closable: Bool = true) -> LoomModalRouting.Click {
            LoomModalRouting.click(beganOutside: began, endsOutside: ends, isReported: reported, isClosable: closable)
        }
        XCTAssertEqual(click(true, true), .close)
        XCTAssertEqual(click(false, true), .ignore)
        XCTAssertEqual(click(true, false, reported: true), .ignore)
        XCTAssertEqual(click(true, true, reported: true), .report)
        XCTAssertEqual(click(true, true, reported: true, closable: false), .report)
        XCTAssertEqual(click(true, true, closable: false), .ignore)
    }
}
