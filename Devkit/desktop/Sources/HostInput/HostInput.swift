import Foundation
import PlatformServices

public final class HostInput: PlatformInput {
    private let base: PlatformInput
    private let idle: () -> TimeInterval
    private let languages: () -> (all: [String], selected: String?)?
    private let selectionDidChange: Notification.Name?
    private let shortcuts: DesktopShortcutMonitor?
    private let pointer: (location: () -> CGPoint, buttons: () -> Int)?

    public init(base: PlatformInput, idle: @escaping () -> TimeInterval, languages: @escaping () -> (all: [String], selected: String?)? = { nil },
                selectionDidChange: Notification.Name? = nil, shortcuts: DesktopShortcutMonitor? = nil,
                pointer: (location: () -> CGPoint, buttons: () -> Int)? = nil) {
        self.base = base
        self.idle = idle
        self.languages = languages
        self.selectionDidChange = selectionDidChange
        self.shortcuts = shortcuts
        self.pointer = pointer
    }

    public var idleTime: TimeInterval { idle() }
    public var interactionIdleTime: TimeInterval { idle() }
    public var keyboardLanguages: [String] { languages()?.all ?? base.keyboardLanguages }
    public var keyboardLanguage: String? {
        guard let languages = languages() else { return base.keyboardLanguage }
        return languages.selected
    }
    public var keyboardSelectionDidChange: Notification.Name { selectionDidChange ?? base.keyboardSelectionDidChange }
    public var currentEvent: PlatformInputEvent? { base.currentEvent }
    public var mouseLocation: CGPoint { pointer?.location() ?? base.mouseLocation }
    public var pressedMouseButtons: Int { pointer?.buttons() ?? base.pressedMouseButtons }
    public var hasMonitoringPermission: Bool { shortcuts != nil || base.hasMonitoringPermission }

    public func requestMonitoringPermission() { base.requestMonitoringPermission() }
    public func latinCharacter(forKeyCode keyCode: UInt16) -> String? { base.latinCharacter(forKeyCode: keyCode) }
    public func pointerEvent(_ kind: PlatformEventKind, at point: CGPoint, in window: PlatformWindow) -> PlatformInputEvent? {
        base.pointerEvent(kind, at: point, in: window) ?? pointer.map { _ in
            DesktopInputEvent(typeMask: DesktopInputEvent.mask(for: kind), kind: kind, hostWindow: window, clickCount: 1, location: point)
        }
    }
    public func postEvent(_ event: PlatformInputEvent, atStart: Bool) { base.postEvent(event, atStart: atStart) }
    public func monitorGlobalShortcuts(_ handler: @escaping (PlatformShortcutEvent) -> Void) -> PlatformObservation? { shortcuts?.monitorShortcuts(handler) ?? base.monitorGlobalShortcuts(handler) }
    public func monitorLocalShortcuts(_ handler: @escaping (PlatformShortcutEvent, Int) -> Void) -> PlatformObservation? { base.monitorLocalShortcuts(handler) }
    public func monitorLocal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> PlatformInputEvent?) -> PlatformObservation? { base.monitorLocal(mask: mask, handler: handler) }
    public func monitorGlobal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> Void) -> PlatformObservation? { base.monitorGlobal(mask: mask, handler: handler) }
}
