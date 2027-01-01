#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

final class LoomModalBubble: LoomDocumentModalMorphing, LoomHostMotionPlayer {
    private let request: LoomDocumentModal.MorphRequest
    private let player = ModalFlight()
    private let bubble = LoomNativeContainerView(nil, takesHits: true)
    private let lens = LoomHostView(frame: .zero)
    private let picture = LoomLayerView(SimpleLayer())
    private let source: AnyObject?
    private let dim: LoomHostView?
    private var plan: LoomRecord
    private var begin: TimeInterval?
    private(set) var presentedOpeningFrame: CGRect?

    init?(_ request: LoomDocumentModal.MorphRequest, reducesMotion: Bool = LoomModalMorph.reduceMotion()) {
        self.request = request
        let live = request.liveControl, host = request.host, content = request.liveContent
        dim = live != nil && host.backgroundColor.alpha > 0 ? LoomHostView(frame: host.bounds) : nil
        source = live.map { target -> AnyObject in
            if target.layer is LoomViewLayer { return target.layer.keeper ?? target.host }
            return target.layer
        }
        func id(_ object: AnyObject?) -> Value { .int(object.map { Int(bitPattern: ObjectIdentifier($0)) } ?? 0) }
        func color(_ color: LoomColor?) -> Value {
            .int((color?.components ?? []).reduce(0) { ($0 << 8) | Int((min(1, max(0, $1)) * 255).rounded()) })
        }
        let landing = live.map { target in
            Value.list([ModalFlight.rect(request.control), ModalFlight.rect(host.convert(target.host.viewport ?? target.host.bounds, from: target.host)),
                         .list([.int(0), .int(0)]), .list([.int(1), .int(1)])])
        }
        let size = content.frame.size
        plan = player.start(opening: request.opening, control: request.control, modal: request.modal, starting: request.startingFrame,
                            size: size, anchor: CGPoint(x: 0.5, y: 0.5), radius: request.cornerRadius,
                            controlRadius: request.controlCornerRadius, corners: request.controlCorners.rawValue, border: request.borderWidth,
                            alpha: request.background?.alpha, picture: request.image != nil, landing: landing, reduced: reducesMotion, scale: 1,
                            surfaces: .list([id(lens), id(picture), id(source), id(dim),
                                             color(request.background), color(request.borderColor), .double(NavigationLayout.shadowRadius)]))
        guard plan["accepted"] == .bool(true) else { return nil }
        bubble.frame = request.modal
        bubble.masksToBounds = false
        lens.isEventLess = true
        lens.modalLens = true
        lens.frame = CGRect(origin: .zero, size: size)
        if let dim {
            dim.isEventLess = true
            dim.autoresizingMask = [.width, .height]
            dim.backgroundColor = host.backgroundColor
            host.backgroundColor = .clear
            host.addSubview(dim, positioned: .below, relativeTo: nil)
        }
        host.addSubview(bubble)
        bubble.addSubview(lens)
        lens.takeSubview(content)
        content.frame = lens.bounds
        if let image = request.image {
            let layer = picture.hosted
            picture.frame = CGRect(origin: .zero, size: request.control.size)
            layer.frame = picture.bounds
            (layer.contents, layer.cornerRadius, layer.maskedCorners, layer.masksToBounds) = (image, request.controlCornerRadius, request.controlCorners, true)
            bubble.addSubview(picture)
        }
        live?.layer.isHidden = false
        attach(player)
        LoomHostMotion.play(self)
    }

    var movesIn: LoomHostWindow? { request.host.window }
    var isOpening: Bool { request.opening }
    var isTracked: Bool { true }

    private func attach(_ flight: ModalFlight?) {
        lens.modalFlight = flight
        picture.modalFlight = flight
        dim?.modalFlight = flight
        if let view = source as? LoomHostView, flight != nil || view.modalFlight === player { view.modalFlight = flight }
        if let layer = source as? SimpleLayer, flight != nil || layer.modalFlight === player { layer.modalFlight = flight }
    }

    func advance(to time: TimeInterval) -> Bool {
        guard let begin else { self.begin = time; return true }
        guard time - begin >= (plan["duration"]?.asDouble ?? 0) else { return true }
        finish(player.send("end", [plan["generation"] ?? .null]))
        request.completion()
        return false
    }

    func cancel() {
        LoomHostMotion.stop(self)
        let ending = player.send("cancel")
        finish(ending)
        presentedOpeningFrame = ModalFlight.frame(ending)
    }

    func retarget(to modal: CGRect, contentSize: CGSize) {
        let next = player.resize(modal, contentSize, time: LoomHostMotion.now(), scale: 1)
        guard next["accepted"] == .bool(true) else { return }
        (plan, begin, bubble.frame) = (next, nil, modal)
        lens.frame = CGRect(origin: .zero, size: contentSize)
        request.liveContent.frame = lens.bounds
    }

    private func finish(_ ending: LoomRecord) {
        if ending["hold"] == .bool(true) { return }
        attach(nil)
        guard ending["restore"] == .bool(true) else { return }
        dim?.removeFromSuperview()
        request.restore(request.liveContent)
        if ending["remove"] == .bool(true) { bubble.removeFromSuperview() }
    }
}
#endif
