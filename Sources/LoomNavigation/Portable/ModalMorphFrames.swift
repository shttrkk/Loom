import Foundation
import LoomBridge
import LoomCore

package final class ModalFlight {
    private let rules = LoomRules(document: LoomPlans.morph, trust: .app)
    package init() {}
    package var id: UInt64? { rules.pageSession?.handle?.id }

    package static func rect(_ r: CGRect) -> Value {
        .list([r.minX, r.minY, r.width, r.height].map { .double($0) })
    }

    package static func frame(_ reply: LoomRecord) -> CGRect? {
        guard let r = reply["frame"]?.asList?.compactMap(\.asCoordinate), r.count == 4 else { return nil }
        return CGRect(x: r[0], y: r[1], width: r[2], height: r[3])
    }

    package func send(_ event: String, _ fields: [Value] = []) -> LoomRecord {
        guard var reader = rules.pageSession?.handle?.tell([.string("modal"), .string("flight"), .string(event)] + fields),
              case let .record(reply) = reader.value() else { return LoomRecord() }
        return reply
    }

    package func start(opening: Bool, control: CGRect, modal: CGRect, starting: CGRect?, size: CGSize, anchor: CGPoint,
                       radius: CGFloat, controlRadius: CGFloat, corners: UInt, border: CGFloat, alpha: CGFloat?, picture: Bool,
                       landing: Value?, reduced: Bool, scale: Double, surfaces: Value = .null) -> LoomRecord {
        send("start", [.bool(opening), Self.rect(control), Self.rect(modal), starting.map(Self.rect) ?? .null,
                       .list([.double(size.width), .double(size.height)]), .list([.double(anchor.x), .double(anchor.y)]),
                       .list([.double(radius), .double(controlRadius), .int(Int(corners & 15)), .double(border),
                              .double(alpha ?? 1), .double(NavigationLayout.shadowOpacity), .bool(picture)]),
                       landing ?? .null, .bool(reduced), .double(scale), surfaces])
    }

    package func resize(_ modal: CGRect, _ size: CGSize, time: Double, scale: Double) -> LoomRecord {
        send("resize", [Self.rect(modal), .list([.double(size.width), .double(size.height)]),
                        .double(time), .double(scale), .double(NavigationLayout.shadowOpacity)])
    }
}
