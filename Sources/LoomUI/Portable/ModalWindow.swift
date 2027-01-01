import Foundation
import LoomApp
import LoomCore
import LoomNavigation

extension LoomPlatformWindow {
    var modals: ModalWindow {
        if let host = modalHost as? ModalWindow { return host }
        let host = ModalWindow(self)
        modalHost = host
        return host
    }
}

final class ModalWindow {
    typealias Modal = LoomDocumentModal
    private lazy var rules = LoomRules(document: LoomPlans.modal, trust: .app)
    private unowned let window: LoomPlatformWindow
    private(set) var answer = LoomRecord()
    var sheets = LoomWeakSet<Modal>()
    var id: Value { .int(number(window)) }

    init(_ window: LoomPlatformWindow) { self.window = window }

    func number(_ object: AnyObject?) -> Int {
        object.map { Int(bitPattern: ObjectIdentifier($0)) } ?? 0
    }

    @discardableResult
    func ask(_ name: String, _ arguments: [Value]) -> LoomRecord {
        guard var reader = rules.pageSession?.handle?.tell([.string("modal"), .string(name)] + arguments),
              case let .record(reply) = reader.value() else { preconditionFailure("Missing modal reply for \(name)") }
        if case let .record(next) = reply["window"] {
            let previous = answer
            answer = next
            if previous["blur"] != next["blur"] {
                sheet(previous["blur"])?.rootView.set(["blurShown": .bool(false)])
                sheet(next["blur"])?.rootView.set(["blurShown": .bool(true)])
            }
            if (previous["covers"]?.asList ?? []) != next["covers"]?.asList, let parent = window.contentView {
                for view in LoomView.liveViews.live where view.isInside(parent) {
                    view.refreshInlinePlayback()
                }
            }
        }
        return reply
    }

    func sheet(_ value: Value?) -> Modal? {
        guard let owner = value?.asList?[1].asInt else { return nil }
        return sheets.live.first { $0.owner == owner }
    }

    var hasSheets: Bool { answer["active"]?.asList?.isEmpty == false }

    func top(placed: Bool = false) -> Modal? {
        let local = sheet(answer[placed ? "placedTop" : "top"])
        return Modal.presented.last {
            $0.owner > (local?.owner ?? 0) && $0.presentingWindow !== window && $0.blocksContentInteraction
                && $0.presents?(window) == true && (!placed || $0.rootView.view.isPlaced)
        } ?? local
    }

    func coversNavigation(inside own: Modal?) -> Bool {
        if let own, answer["navigationException"] == own.identity { return false }
        return answer["covered"] == .bool(true) || Modal.presented.contains { $0.presents?(window) == true }
    }

    func covers(_ view: LoomPlatformView) -> Bool {
        answer["covers"]?.asList?.contains { sheet($0)?.rootView.view.lies(over: view) == true } == true
    }

    func sibling(_ key: Value?, in parent: LoomPlatformView) -> LoomPlatformView? {
        guard let owner = key?.asInt else { return nil }
        return sheets.live.first { $0.owner == owner }?.rootView.view ?? parent.subviews.first { number($0) == owner }
    }

    func accessible(in parent: LoomPlatformView) -> [LoomPlatformView]? {
        guard window.contentView === parent, let visible = answer["accessible"]?.asList else { return nil }
        return visible.compactMap { layer in
            guard let item = layer.asList else { return nil }
            if item[0] == .string("content") { return sheet(layer)?.content?.view }
            return sibling(item[1], in: parent)
        }
    }
}
