import Foundation
import HostInput
import PlatformServices
import XCTest

final class HostInputTests: XCTestCase {
    private final class Base: PlatformInput {
        let keyboardLanguages = ["en", "ru"]
        let keyboardLanguage: String? = "ru"
        let keyboardSelectionDidChange = Notification.Name("HostInputTests.selection")
        let idleTime: TimeInterval = 0
        let currentEvent: PlatformInputEvent? = nil
        let mouseLocation = CGPoint(x: 3, y: 4)
        let pressedMouseButtons = 1
        var hasMonitoringPermission = true
        var event: PlatformInputEvent?
        var calls: [String] = []

        func requestMonitoringPermission() { calls.append("permission") }
        func latinCharacter(forKeyCode keyCode: UInt16) -> String? { "key \(keyCode)" }
        func pointerEvent(_ kind: PlatformEventKind, at point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent? { event }
        func postEvent(_ event: PlatformInputEvent, atStart: Bool) {}
        func monitorGlobalShortcuts(_ handler: @escaping (PlatformShortcutEvent) -> Void) -> PlatformObservation? { observation("global shortcuts") }
        func monitorLocalShortcuts(_ handler: @escaping (PlatformShortcutEvent, Int) -> Void) -> PlatformObservation? { observation("local shortcuts") }
        func monitorLocal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> PlatformInputEvent?) -> PlatformObservation? { observation("local \(mask)") }
        func monitorGlobal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> Void) -> PlatformObservation? { observation("global \(mask)") }

        private func observation(_ call: String) -> PlatformObservation {
            calls.append(call)
            return PlatformBlockObservation {}
        }
    }

    private final class Window: PlatformWindow {
        let frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        let isKeyWindow = true, canBecomeKey = true, isExposed = true
        let windowNumber = 1
        let backingScaleFactor: CGFloat = 1
        let visibleScreenFrame: CGRect? = nil
        let contentHost: PlatformHost? = nil
        let pointerLocation = CGPoint()
        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        func setCaptureExclusion(_ rect: CGRect?) -> Bool { false }
        func convertToScreen(_ rect: CGRect) -> CGRect { rect }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
        func host(at point: CGPoint) -> PlatformHost? { nil }
    }

    func testThePointerOfTheHostReplacesThatOfTheBase() {
        var location = CGPoint(x: -10, y: 20), buttons = 0
        let input = HostInput(base: Base(), idle: { 0 }, pointer: ({ location }, { buttons }))
        XCTAssertEqual(input.mouseLocation, CGPoint(x: -10, y: 20))
        XCTAssertEqual(input.pressedMouseButtons, 0)
        (location, buttons) = (CGPoint(x: 30, y: 40), 2)
        XCTAssertEqual(input.mouseLocation, CGPoint(x: 30, y: 40))
        XCTAssertEqual(input.pressedMouseButtons, 2)
    }

    func testAPointerEventIsMadeWhenTheBaseHasNone() throws {
        let base = Base(), window = Window()
        let input = HostInput(base: base, idle: { 0 }, pointer: ({ CGPoint() }, { 0 }))
        for kind in [PlatformEventKind.mouseDown, .rightMouseDown, .mouseUp] {
            let event = try XCTUnwrap(input.pointerEvent(kind, at: CGPoint(x: 12, y: 34), in: window))
            XCTAssertEqual(event.kind, kind)
            XCTAssertEqual(event.locationInWindow, CGPoint(x: 12, y: 34))
            XCTAssertTrue(event.hostWindow === window)
            XCTAssertEqual(event.clickCount, 1)
            XCTAssertEqual((event as? DesktopInputEvent)?.typeMask, DesktopInputEvent.mask(for: kind))
        }
        base.event = DesktopInputEvent(typeMask: 1, location: CGPoint())
        XCTAssertTrue(input.pointerEvent(.mouseDown, at: CGPoint(), in: window) === base.event)
    }

    func testWithoutAPointerOfTheHostThePointerEventIsThatOfTheBase() {
        let base = Base(), window = Window()
        let input = HostInput(base: base) { 0 }
        XCTAssertNil(input.pointerEvent(.mouseDown, at: CGPoint(), in: window))
        base.event = DesktopInputEvent(typeMask: 1, location: CGPoint())
        XCTAssertTrue(input.pointerEvent(.mouseDown, at: CGPoint(), in: window) === base.event)
    }

    func testLanguagesOfTheHostReplaceThoseOfTheBase() {
        var languages: (all: [String], selected: String?)?
        let input = HostInput(base: Base(), idle: { 0 }, languages: { languages })
        XCTAssertEqual(input.keyboardLanguages, ["en", "ru"])
        XCTAssertEqual(input.keyboardLanguage, "ru")
        languages = (["de", "uk"], nil)
        XCTAssertEqual(input.keyboardLanguages, ["de", "uk"])
        XCTAssertNil(input.keyboardLanguage)
    }

    func testTheHostNamesItsOwnSelectionNotification() {
        let input = HostInput(base: Base(), idle: { 0 }, selectionDidChange: Notification.Name("HostInputTests.host"))
        XCTAssertEqual(input.keyboardSelectionDidChange.rawValue, "HostInputTests.host")
    }

    func testShortcutsOfTheHostGoBeforeThoseOfTheBase() {
        final class Shortcuts: DesktopShortcutMonitor {
            var works = true
            func monitorShortcuts(_ handler: @escaping (PlatformShortcutEvent) -> Void) -> PlatformObservation? { works ? PlatformBlockObservation {} : nil }
        }
        let base = Base(), shortcuts = Shortcuts()
        base.hasMonitoringPermission = false
        let input = HostInput(base: base, idle: { 0 }, shortcuts: shortcuts)
        XCTAssertTrue(input.hasMonitoringPermission)
        XCTAssertNotNil(input.monitorGlobalShortcuts { _ in })
        XCTAssertEqual(base.calls, [])
        shortcuts.works = false
        XCTAssertNotNil(input.monitorGlobalShortcuts { _ in })
        XCTAssertEqual(base.calls, ["global shortcuts"])
    }

    func testBothIdleTimesAreReadEachTime() {
        var idle: TimeInterval = 5
        let input = HostInput(base: Base()) { idle }
        XCTAssertEqual(input.idleTime, 5)
        idle = 70
        XCTAssertEqual(input.idleTime, 70)
        XCTAssertEqual(input.interactionIdleTime, 70)
    }

    func testEverythingElseComesFromTheInputUnderneath() {
        let base = Base()
        let input = HostInput(base: base) { 5 }
        XCTAssertEqual(input.keyboardLanguages, ["en", "ru"])
        XCTAssertEqual(input.keyboardLanguage, "ru")
        XCTAssertEqual(input.keyboardSelectionDidChange, base.keyboardSelectionDidChange)
        XCTAssertEqual(input.mouseLocation, CGPoint(x: 3, y: 4))
        XCTAssertEqual(input.pressedMouseButtons, 1)
        XCTAssertTrue(input.hasMonitoringPermission)
        XCTAssertEqual(input.latinCharacter(forKeyCode: 7), "key 7")
        input.requestMonitoringPermission()
        XCTAssertNotNil(input.monitorGlobalShortcuts { _ in })
        XCTAssertNotNil(input.monitorLocalShortcuts { _, _ in })
        XCTAssertNotNil(input.monitorLocal(mask: 2) { $0 })
        XCTAssertNotNil(input.monitorGlobal(mask: 4) { _ in })
        XCTAssertEqual(base.calls, ["permission", "global shortcuts", "local shortcuts", "local 2", "global 4"])
    }
}
