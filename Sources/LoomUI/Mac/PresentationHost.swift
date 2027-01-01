import AppKit
import CLoomBridge
import LoomApp; import LoomCore
import LoomCoreAnimationCA
import LoomNavigation
@_exported import struct LoomNavigation.LoomSwipeTracker

public final class LoomPresentationHost: NSView {
    var blocksMisses = false
    public var followsElementFrame = false
    private(set) var loadedForeground: CALayer?
    weak var owner: LoomView?
    weak var element: Element?

    var foreground: CALayer {
        if let loadedForeground { return loadedForeground }
        let created = CALayer()
        created.zPosition = 1
        layer?.addSublayer(created)
        loadedForeground = created
        return created
    }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    public required init?(coder: NSCoder) { fatalError() }

    public override var isFlipped: Bool { true }
    public override var wantsUpdateLayer: Bool { true }
    public override func updateLayer() {}
    public override func hitTest(_ point: NSPoint) -> NSView? {
        presentedHit(at: convert(point, from: superview)) { $0.resolveNativeHit(super.hitTest(point), point: point, root: self, rootHit: nil)?.appKitView }
    }
    public override func isAccessibilityElement() -> Bool { false }

    func follow(to frame: CGRect, _ curve: LoomCurve) {
        guard let layer else { return self.frame = frame }
        LoomCurve.update(layer, properties: [.position, .bounds], curve: curve) { self.frame = frame }
    }
}

final class LoomHostedPresentation: LoomPresentationRoute {
    weak var originalLayer: CALayer?
    var originalOffset: CGPoint = .zero

    func originalFrame(in root: CALayer) -> CGRect? {
        guard let element, let originalLayer, LoomLayerOrder.reaches(originalLayer, root) else { return nil }
        return originalLayer.convert(LoomPresentationHostPlan.originalFrame(elementFrame: element.frame, offset: originalOffset), to: root)
    }
}

extension LoomFlights {
    static var overlays: [ObjectIdentifier: LoomPresentationHost] = [:]

    static func unclippedHost(frame: CGRect) -> LoomPresentationHost {
        let host = LoomPresentationHost(frame: frame)
        host.layer?.masksToBounds = false
        return host
    }

    static func overlay(in window: LoomHostWindow) -> LoomPresentationHost? {
        guard let content = (window as? NSWindow)?.contentView else { return nil }
        let key = ObjectIdentifier(window)
        if let existing = overlays[key], existing.superview === content {
            if content.subviews.last !== existing { content.addSubview(existing, positioned: .above, relativeTo: nil) }
            return existing
        }
        overlays[key]?.removeFromSuperview()
        let created = unclippedHost(frame: content.bounds)
        created.autoresizingMask = [.width, .height]
        content.addSubview(created, positioned: .above, relativeTo: nil)
        overlays[key] = created
        return created
    }

    static func releaseOverlay(_ window: AnyObject?) {
        guard let window else { return }
        let key = ObjectIdentifier(window)
        guard let overlay = overlays[key] else { return }
        guard LoomPresentationHostPlan.shouldReleaseOverlay(
            usesOverlay: registry.usesOverlay(of: window),
            hasDropAnimation: overlay.layer?.sublayers?.contains(where: { $0.animation(forKey: LoomPresentationHostPlan.dropKey) != nil }) == true
        ) else { return }
        overlay.removeFromSuperview()
        overlays[key] = nil
    }

    static func park(_ launch: LoomFlightLaunch, in window: LoomHostWindow) -> CALayer? {
        guard let snapshot = launch.snapshot, let overlay = overlay(in: window), let layer = overlay.layer else { return nil }
        let parked = CALayer()
        parked.contents = snapshot
        parked.contentsGravity = .resize
        parked.cornerRadius = launch.cornerRadius
        parked.masksToBounds = LoomPresentationHostPlan.shouldMaskParked(cornerRadius: launch.cornerRadius)
        LoomLayerTransaction.still {
            parked.frame = overlay.convert(LoomPresentationHostPlan.parkedFrame(snapshotFrame: launch.snapshotFrame, launchFrame: launch.frame), from: nil)
            layer.addSublayer(parked)
        }
        return parked
    }

    static func fadeParked(_ parked: LoomHostLayer, _ drop: LoomFlightDrop, completion: @escaping () -> Void) {
        guard let parked = parked as? CALayer, parked.superlayer != nil else { return parked.removeFromSuperlayer() }
        LoomLayerTransaction.begin()
        CATransaction.setCompletionBlock { [weak parked] in
            parked?.removeFromSuperlayer()
            completion()
        }
        let group = CAAnimationGroup()
        group.animations = dropAnimations(drop)
        group.duration = drop.span
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false
        parked.add(group, forKey: LoomPresentationHostPlan.dropKey)
        LoomLayerTransaction.commit()
    }

    static func dropAnimations(_ drop: LoomFlightDrop) -> [CAAnimation] {
        drop.tracks.map { track in
            let animation = track.curve.animation(keyPath: track.keyPath, from: CGFloat(1), to: track.to)
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
            return animation
        }
    }
}

enum LoomFlightStandIns {
    static var queue = LoomFlightStandInQueue<CALayer, CALayer>()

    static func show(_ snapshot: LoomPixelImage, crop: CGRect, on image: CALayer, until: CFTimeInterval) {
        image.sublayers?.first { $0.name == ImageLayer.placeholderName }?.removeFromSuperlayer()
        let poster = CALayer()
        poster.name = ImageLayer.placeholderName
        poster.contents = snapshot
        poster.contentsGravity = .resize
        poster.contentsRect = crop
        poster.frame = image.bounds
        image.addSublayer(poster)
        queue.add(poster, over: image, until: until)
        check()
    }

    static func check() {
        let pass = queue.check(at: CACurrentMediaTime(), covers: { $0.superlayer === $1 }, isDrawn: { hasVisiblePixels($0.contents) || $0.sublayers?.contains { $0.name != ImageLayer.placeholderName && hasVisiblePixels($0.contents) } == true })
        for poster in pass.dropped { poster.removeFromSuperlayer() }
        for poster in pass.fading { fade(poster) }
        guard pass.schedulesNext else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + LoomPresentationHostPlan.standInPollInterval) {
            queue.pollFired()
            check()
        }
    }

    static func fade(_ poster: CALayer) {
        LoomLayerTransaction.begin(animated: false)
        CATransaction.setCompletionBlock { [weak poster] in poster?.removeFromSuperlayer() }
        poster.opacity = 0
        let fade = CABasicAnimation("opacity", from: 1, to: 0, seconds: LoomPresentationHostPlan.standInFadeDuration, curve: .init(name: .easeInEaseOut))
        poster.add(fade, forKey: LoomPresentationHostPlan.standInFadeKey)
        LoomLayerTransaction.commit()
    }

    static func hasVisiblePixels(_ contents: Any?) -> Bool {
        guard let contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return false }
        let image = contents as! CGImage
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return true
        default:
            let size = LoomPictureSample.side
            let format = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            guard let sample = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format) else { return false }
            sample.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            return (sample.makeImage()?.dataProvider?.data as Data?).map(LoomPictureSample.isVisible(rgba:)) ?? false
        }
    }
}

extension LoomView {
    public func motionLayers(for element: Element) -> [(CALayer, CGFloat)] {
        let drawn = captureLayers(of: element) ?? LoomLayerOrder.topLayers(element)
        var layers: [(CALayer, CGFloat)] = drawn.compactMap { $0.superlayer == nil ? nil : ($0, 1) }
        for (id, control) in natives {
            guard let owner = renderer.controls[id], owner === element || owner.isDescendant(of: element), let layer = control.view.layer else { continue }
            layers.append((layer, control.view.superview?.isFlipped == true ? 1 : -1))
        }
        return layers
    }

    var presentationRoutes: [ObjectIdentifier: LoomHostedPresentation] {
        get { renderer.presentations }
        set { renderer.presentations = newValue }
    }

    func showPresentationRoutes() {
        LoomLayer.geometryGeneration &+= 1
        updateForReorder(animation: 0, curve: nil)
        rustPage?.showRoutesAgain()
    }

    public func unprojectedFrame(of element: Element) -> CGRect? {
        presentationRoutes[ObjectIdentifier(element)]?.originalFrame(in: renderer.root)
    }
}

public extension LoomLayerSlot {
    convenience init(_ control: LoomNativeControl, flipped: Bool = true) {
        self.init(content: control.view, flipped: flipped, interactive: control.hitPolicy != .none)
    }
}

extension LoomNativeContainerView {
    static func holding(_ control: LoomNativeControl) -> LoomNativeContainerView { LoomLayerSlot(control).slotView }

    func move(to frame: CGRect, curve: LoomCurve?, with control: LoomNativeControl) {
        guard let layer else { return self.frame = frame }
        var targets: [(CALayer, [LoomLayerProperty])] = [(layer, [.position, .bounds, .sublayerTransform])]
        if let inner = control.view.layer { targets.append((inner, [.position, .bounds])) }
        LoomCurve.update(targets, curve: curve) { self.frame = frame }
    }
}

extension LoomModalMorph {
    static func controlShape(_ view: NSView) -> (radius: CGFloat, corners: CACornerMask) {
        let smallestSide = min(view.bounds.width, view.bounds.height) * 0.7
        return LoomModalMorphGeometry.controlShape(
            root: view,
            allCorners: LoomModalMorph.allCorners,
            boundsSize: { $0.bounds.size },
            overrideRadius: { _ in nil },
            providedShape: { ($0 as? LoomMorphCornerProviding).map { ($0.morphCornerRadius, $0.morphCorners) } },
            layerCornerRadius: { node in
                guard let layer = node.layer else { return 0 }
                return LoomModalMorphGeometry.largestCornerRadius(in: layer, smallestSide: smallestSide, cornerRadius: { $0.cornerRadius },
                                                                  boundsSize: { $0.bounds.size }, sublayers: { $0.sublayers ?? [] })
            },
            children: { $0.subviews }
        )
    }

    static func prepare(_ views: [NSView], attach: () -> Void) -> () -> Void {
        let layers = views.compactMap(\.layer).filter { $0.superlayer == nil }
        let opacities = layers.map(\.opacity)
        layers.forEach { $0.opacity = 0 }
        attach()
        if !layers.isEmpty { LoomLayerTransaction.flush() }
        return {
            for (layer, opacity) in zip(layers, opacities) { layer.opacity = opacity }
        }
    }

    static func arrowCursor() { NSCursor.arrow.set() }
    static func systemBeep() { NSSound.beep() }

    static func start(_ request: LoomDocumentModal.MorphRequest) -> LoomDocumentModalMorphing? {
        guard let animation = ModalAnimation(request) else {
            request.completion()
            return nil
        }
        return animation
    }
}

extension LoomHostWindow {
    var isComposing: Bool {
        ((self as? NSWindow)?.firstResponder as? NSTextInputClient)?.hasMarkedText() == true
    }
}

extension LoomDocumentModalView {
    func layerRect(_ rect: CGRect) -> CGRect { view.convertToLayer(rect) }

    var outline: CGFloat {
        get { layer?.cornerRadius ?? 0 }
        set { layer?.cornerRadius = newValue }
    }
}

private final class ModalAnimation: LoomDocumentModalMorphing {
    private let request: LoomDocumentModal.MorphRequest
    private let flight = ModalFlight()
    private let bubble: NSView, shadow: NSView
    private let paper: CALayer
    private let layers: [String: CALayer]
    private var home: CGRect
    private let unpin: () -> Void
    private(set) var presentedOpeningFrame: CGRect?
    var isOpening: Bool { request.opening }

    init?(_ request: LoomDocumentModal.MorphRequest) {
        self.request = request
        let content = request.liveContent, host = request.host
        home = content.frame
        guard let card = LoomCoreAnimationCA.LoomLayerHost.make(frame: request.modal),
              let backdrop = LoomCoreAnimationCA.LoomLayerHost.make(frame: request.modal),
              let bubble = card.view.appKitView, let shadow = backdrop.view.appKitView else { return nil }
        let paper = card.layer, shade = backdrop.layer
        (self.bubble, self.shadow, self.paper) = (bubble, shadow, paper)
        let landing = request.liveControl.map { live in
            let points = [CGFloat.zero, 1].map { live.host.convert(CGPoint(x: $0, y: $0), from: host) }
            return Value.list([ModalFlight.rect(live.host.convert(request.control, from: host)), ModalFlight.rect(live.host.visibleRect)]
                              + points.map { .list([.double($0.x), .double($0.y)]) })
        }
        let plan = flight.start(opening: request.opening, control: request.control, modal: request.modal, starting: request.startingFrame,
                                size: home.size, anchor: content.layer?.anchorPoint ?? .zero, radius: request.cornerRadius,
                                controlRadius: request.controlCornerRadius, corners: request.controlCorners.rawValue, border: request.borderWidth,
                                alpha: request.background?.alpha, picture: request.image != nil, landing: landing, reduced: LoomModalMorph.reduceMotion(),
                                scale: 1, surfaces: .list([.double(paper.anchorPoint.x), .double(paper.anchorPoint.y)]))
        guard plan["accepted"] == .bool(true) else { return nil }
        let mask = LoomPathMask(), picture = CALayer(), scale = host.window?.backingScaleFactor ?? 2
        mask.anchorPoint = .zero
        mask.contentsScale = scale
        shade.shadowColor = CGColor(gray: 0, alpha: 1)
        shade.shadowOffset = .zero
        shade.shadowRadius = NavigationLayout.shadowRadius
        paper.borderColor = request.borderColor
        picture.contents = request.image
        picture.cornerRadius = request.controlCornerRadius
        picture.maskedCorners = request.controlCorners
        picture.zPosition = 1
        for layer in [paper, picture] {
            layer.masksToBounds = true
            layer.contentsScale = scale
            if #available(macOS 10.15, *) { layer.cornerCurve = .continuous }
        }
        let attach = {
            host.addSubview(shadow)
            host.addSubview(bubble)
            paper.addSublayer(picture)
        }
        var reveal: (() -> Void)?
        if request.liveControl == nil { reveal = LoomModalMorph.prepare([shadow, bubble], attach: attach) }
        else { attach() }
        unpin = content.pinSize()
        content.frame.origin = .zero
        bubble.addSubview(content)
        let targets: [String: CALayer?] = [
            "shadow": shade, "bubble": paper, "mask": mask, "control": picture, "content": content.layer,
            "landing": request.liveControl?.layer, "dim": host.layer
        ]
        layers = targets.compactMapValues { $0 }
        play(plan)
        reveal?()
    }

    func retarget(to modal: CGRect, contentSize: CGSize) {
        let start = paper.animation(forKey: "modalMorph.position")?.beginTime ?? 0
        let elapsed = start > 0 ? paper.convertTime(CACurrentMediaTime(), from: nil) - start : 0
        let plan = flight.resize(modal, contentSize, time: elapsed, scale: 1)
        guard let w = plan["width"]?.asCoordinate, let h = plan["height"]?.asCoordinate else { return }
        bubble.frame = modal
        shadow.frame = modal
        home.size = CGSize(width: w, height: h)
        request.liveContent.frame = CGRect(origin: .zero, size: home.size)
        request.liveContent.layoutSubtreeIfNeeded()
        play(plan)
    }

    private func play(_ plan: LoomRecord) {
        guard case let .record(tracks)? = plan["tracks"], let seconds = plan["duration"]?.asDouble,
              let times = plan["times"]?.asList?.compactMap({ $0.asDouble.map { NSNumber(value: $0) } }),
              let generation = plan["generation"] else { return }
        LoomLayerTransaction.begin(animated: false)
        defer { LoomLayerTransaction.commit() }
        for (name, column) in tracks {
            let parts = name.components(separatedBy: ".")
            guard parts.count == 2, let layer = layers[parts[0]], let rows = column.asList else { continue }
            let key = parts[1], color = parts[0] == "dim" ? layer.presentation()?.backgroundColor ?? layer.backgroundColor : request.background
            let values = rows.compactMap { row -> Any? in
                guard let v = row.asList?.compactMap(\.asCoordinate), let first = v.first else { return nil }
                switch key {
                case "position": return NSValue(point: CGPoint(x: first, y: v[1]))
                case "bounds": return NSValue(rect: CGRect(x: 0, y: 0, width: first, height: v[1]))
                case "transform": return NSValue(caTransform3D: CATransform3DMakeScale(first, first, 1))
                case "backgroundColor": return color.flatMap { $0.copy(alpha: $0.alpha * first) ?? $0 }
                case "path", "shadowPath": return Self.path(v)
                default: return NSNumber(value: Double(first))
                }
            }
            guard values.count == times.count else { continue }
            let animation = CAKeyframeAnimation(key, values: values, times: times, seconds: seconds)
            animation.isRemovedOnCompletion = false
            animation.fillMode = .forwards
            if name == "mask.path" { paper.mask = layer }
            if name == "landing.position" {
                animation.isAdditive = true
                layer.isHidden = false
            } else {
                layer.setValue(values.last, forKey: key)
            }
            if name == "bubble.position" {
                animation.delegate = LoomAnimationCompletion { [weak self] _ in
                    guard let self else { return }
                    let ending = self.flight.send("end", [generation])
                    guard ending["accepted"] == .bool(true) else { return }
                    self.finish(ending)
                    self.request.completion()
                }
            }
            let suffix = ["landing.position": "liveControl", "dim.backgroundColor": "dim", "mask.path": "maskPath"]
            layer.add(animation, forKey: "modalMorph." + (suffix[name] ?? key))
        }
    }

    private static func path(_ v: [CGFloat]) -> CGPath {
        let rect = CGRect(x: 0, y: 0, width: v[0], height: v[1])
        if v.count == 3 { return CGPath(roundedRect: rect, cornerWidth: v[2], cornerHeight: v[2], transform: nil) }
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: rect.midY))
        path.addArc(tangent1End: .zero, tangent2End: CGPoint(x: rect.midX, y: 0), radius: v[2])
        path.addArc(tangent1End: CGPoint(x: rect.width, y: 0), tangent2End: CGPoint(x: rect.width, y: rect.midY), radius: v[3])
        path.addArc(tangent1End: CGPoint(x: rect.width, y: rect.height), tangent2End: CGPoint(x: rect.midX, y: rect.height), radius: v[4])
        path.addArc(tangent1End: CGPoint(x: 0, y: rect.height), tangent2End: CGPoint(x: 0, y: rect.midY), radius: v[5])
        path.closeSubpath()
        return path
    }

    func cancel() {
        presentedOpeningFrame = paper.presentation()?.frame ?? request.control
        let ending = flight.send("cancel")
        paper.removeAnimation(forKey: "modalMorph.position")
        finish(ending)
    }

    private func finish(_ ending: LoomRecord) {
        guard ending["restore"] == .bool(true) else { return }
        layers["landing"]?.removeAnimation(forKey: "modalMorph.liveControl")
        if let layer = layers["content"] {
            for key in ["position", "transform", "opacity"] { layer.removeAnimation(forKey: "modalMorph." + key) }
            layer.transform = CATransform3DIdentity
            layer.opacity = 1
        }
        unpin()
        request.liveContent.frame = home
        request.restore(request.liveContent)
        if ending["remove"] == .bool(true) {
            bubble.removeFromSuperview()
            shadow.removeFromSuperview()
        }
    }
}

private extension NSView {
    var hostsVisualEffect: Bool { self is NSVisualEffectView || subviews.contains(where: \.hostsVisualEffect) }
}

public typealias LoomPlatformLayer = CALayer
public typealias LoomPlatformCorners = CACornerMask

extension LoomDocumentModal {
    static func hideSource(_ view: NSView) -> () -> Void {
        if view.hostsVisualEffect {
            let hidden = view.isHidden
            view.isHidden = true
            return { [weak view] in view?.isHidden = hidden }
        }
        guard let opacity = view.layer?.opacity else { return {} }
        view.layer?.opacity = 0
        return { [weak view] in view?.layer?.opacity = opacity }
    }

    static let engineMorph = LoomModalMorph.start
}

public typealias LoomDocumentModalBase = LoomPresentationSlot

extension LoomDocumentModalView {
    static func makeContentView() -> NSView {
        let view = LoomLayerSlot(interactive: true).view
        view.autoresizesSubviews = false
        view.setAccessibilityElement(false)
        view.layerContentsRedrawPolicy = .never
        return view
    }

    func configureChrome() {
        route = { [weak self] hit, _ in
            guard let self else { return hit }
            return passesThrough(hit: hit) ? nil : hit
        }
        view.layerContentsRedrawPolicy = .never
        cursor = { LoomDocumentModal.host.arrowCursor() }
    }

    func attachContainerHost() { loomView.addSubview(containerHost) }
    func prepareContentRefresh() {}

    public static func joinRunLoopCommit() {
        CATransaction.setValue(true, forKey: "modal.chrome")
    }
}

extension NSWindow {
    func rect(fromScreen rect: CGRect) -> CGRect { convertFromScreen(rect) }
    func rect(toScreen rect: CGRect) -> CGRect { convertToScreen(rect) }
}
