import Foundation
import LoomApp; import LoomCore
import LoomNavigation

extension LoomHostWindow {
    var currentFocus: LoomFocusReturn { LoomFocusReturn(focusTarget, host: focusedHost) }
    public func focusRestorer() -> () -> Bool {
        let saved = currentFocus
        return { [weak self] in
            guard let self, let target = saved.target(in: self, allowing: { _ in true }) else { return false }
            return self.focus(target)
        }
    }
}

public protocol LoomMorphCornerProviding: AnyObject {
    var morphCornerRadius: CGFloat { get }
    var morphCorners: LoomPlatformCorners { get }
}

public protocol LoomDocumentModalContent: AnyObject {
    var view: LoomPlatformView { get }
    var modalFrame: CGRect { get set }
    var modalSize: CGSize { get }
    var modalTraits: LoomDocumentModal.Traits { get }
    var modalCornerRadius: CGFloat { get }
    var modalBackgroundColor: LoomColor? { get }
    func modalChrome(bounds: CGSize) -> LoomDocumentModal.Chrome
    func modalAttach(_ modal: LoomDocumentModal?, window: LoomHostWindow)
    func modalLoad()
    func modalWhenReady(_ ready: @escaping () -> Void) -> () -> Void
    func modalWillAppear()
    func modalDidAppear(_ animated: Bool)
    func modalWillDisappear()
    func modalDidDisappear()
    func modalMeasure(_ size: CGSize)
    func modalLayout(_ frame: CGRect, duration: Double?, curve: String)
    func modalDidResize(_ size: CGSize, animated: Bool)
    func modalPerform(_ action: String, _ arguments: [Value], in modal: LoomDocumentModal) -> LoomDocumentModal.KeyResult?
    func modalFirstResponder() -> LoomFocusTarget?
}

public extension LoomDocumentModalContent {
    func modalAttach(_ modal: LoomDocumentModal?, window: LoomHostWindow) {}
    func modalLoad() {}
    func modalWhenReady(_ ready: @escaping () -> Void) -> () -> Void { ready(); return {} }
    func modalWillAppear() {}
    func modalDidAppear(_ animated: Bool) {}
    func modalWillDisappear() {}
    func modalDidDisappear() {}
    func modalMeasure(_ size: CGSize) {}
    func modalDidResize(_ size: CGSize, animated: Bool) {}
}

extension LoomDocumentModal {
    public struct Chrome {
        public var document: Document
        public var state: [String: Value]
        public var context: LoomUIContext
        public var images: [String: LoomPixelImage]
        public var footerView: LoomPlatformView?

        public init(document: Document, state: [String: Value], context: LoomUIContext, images: [String: LoomPixelImage] = [:], footerView: LoomPlatformView? = nil) {
            self.document = document
            self.state = state
            self.context = context
            self.images = images
            self.footerView = footerView
        }
    }

    public struct Bindings {
        public var responder: (() -> LoomPlatformResponder?)?
        public var any: (() -> KeyResult)?
        public var escape: (() -> KeyResult)?
        public var enter: (() -> KeyResult)?
        public var pointer: (() -> KeyResult)?
        public var closingPress: (() -> Void)?
    }

    public struct Region {
        public let view: LoomPlatformView
        public let rect: CGRect
        public let cornerRadius: CGFloat
        public let onHold: ((Bool) -> Void)?
        public let landingLayer: (() -> LoomPlatformLayer?)?

        public init(view: LoomPlatformView, rect: CGRect, cornerRadius: CGFloat = 0, onHold: ((Bool) -> Void)? = nil, landingLayer: (() -> LoomPlatformLayer?)? = nil) {
            self.view = view
            self.rect = rect
            self.cornerRadius = cornerRadius
            self.onHold = onHold
            self.landingLayer = landingLayer
        }

        public init(host: LoomHost, rect: CGRect, cornerRadius: CGFloat = 0, onHold: ((Bool) -> Void)? = nil, landing: (() -> LoomHostLayer?)? = nil) {
            self.init(view: host.appKitView ?? LoomPlatformView(), rect: rect, cornerRadius: cornerRadius, onHold: onHold, landingLayer: landing.map { layer in { layer()?.appKitLayer } })
        }
    }

    public enum Dismissal: Equatable {
        case common
        case noMorph
        case noneDelayed(duration: CGFloat)
        case scaleLayerToRect(CGRect, LoomPlatformLayer, LoomPlatformView, CGRect)
    }

    public struct MorphRequest {
        public var opening: Bool
        public var host: LoomPlatformView
        public var liveContent: LoomPlatformView
        public var restore: (LoomPlatformView) -> Void
        public var image: LoomPixelImage?
        public var background: LoomColor?
        public var borderWidth: CGFloat
        public var borderColor: LoomColor?
        public var cornerRadius: CGFloat
        public var controlCornerRadius: CGFloat
        public var controlCorners: LoomPlatformCorners
        public var control: CGRect
        public var modal: CGRect
        public var liveControl: (layer: LoomPlatformLayer, host: LoomPlatformView)?
        public var startingFrame: CGRect?
        public var completion: () -> Void
    }

    public struct Host {
        public var bind = LoomDocumentModal.monitorInput
        public var unbind: (LoomPlatformWindow, NSObject) -> Void = { _, owner in
            (owner as? LoomDocumentModal)?.monitor?.cancel()
        }
        public var inset: (LoomPlatformWindow) -> CGFloat = { _ in 0 }
        public var morph = LoomDocumentModal.engineMorph
        public var controlShape = LoomDocumentModal.controlShape
        public var floatsAbove: (LoomPlatformView) -> Bool = { _ in false }
        public var arrowCursor = LoomDocumentModal.arrowCursor
        var prepare = LoomDocumentModal.prepare

        public init() {}

        func reduceMotion() -> Bool { LoomModalMorph.reduceMotion() }
    }

    public var containerView: LoomPlatformView { rootView.containerHost }

    public func isPresented(in window: LoomPlatformWindow) -> Bool {
        presentingWindow === window || presents?(window) == true
    }

    public static func isOverlayRoot(_ view: LoomPlatformView) -> Bool {
        LoomDocumentModalView.of(view)?.isOverlay == true
    }

    public static func accessibilityChildren(of view: LoomPlatformView) -> [LoomPlatformView]? {
        view.window?.modals.accessible(in: view)
    }
}

public protocol LoomDocumentModalMorphing: AnyObject {
    var isOpening: Bool { get }
    var presentedOpeningFrame: CGRect? { get }
    func retarget(to modal: CGRect, contentSize: CGSize)
    func cancel()
}

public final class LoomDocumentModal: NSObject {
    public static var host = Host()
    public static let stackDidChange = Notification.Name("ModalStackDidChange")

    public static var presented: [LoomDocumentModal] {
        LoomView.liveViews.live.compactMap { view in
            view.superview.flatMap(LoomDocumentModalView.of)?.modal
        }.filter { $0.hostWindow.answer["active"]?.asList?.contains($0.identity) == true }
            .sorted { $0.owner < $1.owner }
    }

    private static var nextOwner = 0
    let owner: Int
    let identity: Value
    private var hostWindow: ModalWindow { presentingWindow.modals }
    private var monitor: LoomEventMonitor?
    private var previousFocus: LoomFocusReturn?
    private weak var previousOwner: AnyObject?
    public private(set) var content: LoomDocumentModalContent?
    public let rootView: LoomDocumentModalView
    public let presentingWindow: LoomPlatformWindow
    public let parentView: LoomPlatformView?
    public var presents: ((LoomPlatformWindow) -> Bool)?
    private var parent: LoomPlatformView? { parentView ?? presentingWindow.contentView }
    private let morphSource: (() -> LoomPlatformView?)?
    private let morphRegion: (() -> Region?)?
    private weak var heldSource: LoomPlatformView?
    public let animated: Bool
    public let isOverlay: Bool
    public let blocksContentInteraction: Bool
    public private(set) var isClosing = false
    private var sourceHold: (id: Int, restore: () -> Void)?
    public var attachment: AnyObject?
    public var hostState: AnyObject?

    private let appear: LoomModalAppear
    private let morphSnapshot: (image: LoomPixelImage, screenRect: CGRect)?
    private var morph: LoomDocumentModalMorphing?
    private var regionHold: ((Bool) -> Void)?
    private var heldRegionLands = false
    private typealias Shape = (rect: CGRect, radius: CGFloat, corners: LoomPlatformCorners)
    private var openingShape: Shape?
    private var openingImage: LoomPixelImage?
    private var contentSize: CGSize
    private var layerMotion: Double?
    private var pendingUpdate: (values: [String: Value], animate: Bool, resizing: Bool)?
    private var wasShown = false, isWaiting = false
    private var stopWaiting: (() -> Void)?

    public var size: CGSize { contentSize }

    public init(content: LoomDocumentModalContent, window: LoomPlatformWindow, animated: Bool = true, isOverlay: Bool = false, appear: LoomModalAppear = .bottomToCenter, parentView: LoomPlatformView? = nil, morphSource: (() -> LoomPlatformView?)? = nil, morphSnapshot: (image: LoomPixelImage, screenRect: CGRect)? = nil, morphRegion: (() -> Region?)? = nil, hostState: AnyObject? = nil) {
        (presentingWindow, self.parentView) = (window, parentView)
        (self.morphSource, self.morphRegion) = (morphSource, morphRegion)
        (self.hostState, self.content) = (hostState, content)
        (self.appear, self.morphSnapshot) = (appear, morphSnapshot)
        (self.animated, self.isOverlay) = (animated, isOverlay)
        let traits = content.modalTraits, host = window.modals
        Self.nextOwner += 1
        owner = Self.nextOwner
        identity = .list([host.id, .int(owner), .int(1)])
        let bounds = (parentView ?? window.contentView)?.bounds ?? content.modalFrame
        let bind: [Value] = [.bool(traits.handlesEvents), .bool(traits.handlesAllEvents), .bool(traits.redirectsMouse),
                             .bool(isOverlay), traits.focus.map(Value.bool) ?? .null, .bool(traits.contentBelow)]
        let layout: [Value] = [Self.rectValue(bounds), .double(Self.host.inset(window)), .bool(traits.fullScreen), Self.rectValue(content.modalFrame)]
        let animation: [Value] = [.bool(animated), .bool(morphSource != nil), .bool(morphRegion != nil),
                                  .bool(traits.dynamicSize), .bool(traits.placed)]
        let root = host.ask("open", [identity, .int(host.number(parentView)), .list([]), .int(0), .list(bind),
                                    .list(layout), .bool(false), .int(0), .list(animation)])
        blocksContentInteraction = root["blocks"] == .bool(true)
        content.modalFrame = root.frame("initial")
        let rootFrame = root.frame("rect")
        rootView = LoomDocumentModalView(frame: rootFrame, chrome: content.modalChrome(bounds: rootFrame.size))
        rootView.isPassivePreview = root["preview"] == .bool(true)
        contentSize = content.modalSize
        super.init()
        rootView.modal = self
        host.sheets.insert(self)
        content.modalAttach(self, window: presentingWindow)
        rootView.isOverlay = isOverlay
        rootView.redirectsMouse = root["pointer"] == .bool(true)
        rootView.outline = root.dimension("corner")
        rootView.onEvent = { [weak self] event, args in
            _ = self?.route(event, args)
        }
        if !traits.contentBelow {
            rootView.contentView.addHost(content.view)
            rootView.refreshContent()
        } else {
            content.modalLoad()
        }
        func handler(_ event: String, orElse missing: KeyResult) -> (() -> KeyResult)? {
            guard root[event] == .bool(true) else { return nil }
            return { [weak self] in self?.route(event) ?? missing }
        }
        var keys = Bindings(escape: handler("escape", orElse: .invokeNext),
                            enter: handler("enter", orElse: .invokeNext), pointer: handler("pointer", orElse: .rejected))
        if root["responder"] == .bool(true) {
            keys.responder = { [weak content] in content?.modalFirstResponder() as? LoomPlatformResponder }
        }
        if case let .record(input) = root["anyKey"] {
            keys.any = { [weak self] in self?.perform(input, []) ?? .rejected }
        }
        Self.host.bind(presentingWindow, self, keys, content)
        NotificationCenter.default.post(name: Self.stackDidChange, object: presentingWindow)
    }

    deinit {
        stopWaiting?()
        if content != nil {
            gone()
            if !isClosing { NotificationCenter.default.post(name: Self.stackDidChange, object: presentingWindow) }
        }
    }

    public func route(_ event: String, _ args: [Value] = []) -> KeyResult {
        guard let content else { return .invokeNext }
        let traits = content.modalTraits
        var loading = false
        if case let .record(footer) = rootView.value("footer") { loading = footer["loading"]?.isTruthy == true }
        let policy = Value.list([.bool(traits.closable), .bool(traits.accepts), .bool(traits.cancels), .bool(loading)])
        return perform(hostWindow.ask("route", [identity, .string(event), policy]), args)
    }

    private func perform(_ input: LoomRecord, _ args: [Value]) -> KeyResult {
        guard let content else { return .invokeNext }
        let action = input.layoutName("action")
        let result = action == "ignore" ? nil : content.modalPerform(action, args, in: self)
        if input["handBack"] == .bool(true), isClosing { handBackKeyboard() }
        return result ?? (input["consume"] == .bool(true) ? .invoked : .rejected)
    }

    private static func focusOwner(_ host: LoomFocusHost?) -> AnyObject? {
        (host as? LoomView)?.documentTextInput ?? host
    }

    func contains(_ host: LoomFocusHost) -> Bool {
        host.isInside(rootView.view) || content.map { host.isInside($0.view) } == true
    }

    private func reportFocus(saving: Bool = false) {
        let focus = presentingWindow.currentFocus
        let owner = Self.focusOwner(focus.host)
        if saving {
            previousFocus = focus
            previousOwner = owner
        }
        let inside = focus.host.flatMap { host in hostWindow.sheets.live.first { $0.contains(host) } }
        let target = focus.host.map { host in
            Value.list([hostWindow.id, .int(hostWindow.number(host)), .int(hostWindow.number(owner))])
        } ?? hostWindow.id
        hostWindow.ask("focus", [target, inside?.identity ?? .null])
    }

    public func handBackKeyboard() {
        guard isClosing, content != nil else { return }
        reportFocus()
        let answer = hostWindow.ask("handBack", [identity, .bool(presentingWindow.isKeyWindow)])
        bindClosing { .invoked }
        apply(answer)
    }

    private func bindClosing(enter: (() -> KeyResult)? = nil) {
        Self.host.unbind(presentingWindow, self)
        guard let content, enter != nil || !rootView.isPassivePreview else { return }
        Self.host.bind(presentingWindow, self, Bindings(enter: enter, closingPress: { [weak self] in self?.finishClosing() }), content)
    }

    private func detach() {
        guard content != nil else { return }
        Self.host.unbind(presentingWindow, self)
        content?.view.removeFromSuperview()
        content?.modalDidDisappear()
        content?.modalAttach(nil, window: presentingWindow)
        gone()
        content = nil
        presents = nil
        attachment = nil
    }

    public func resize(to size: CGSize, animated: Bool = true, values extra: [String: Value] = [:]) {
        guard let content else { return }
        let smallest = Self.metrics.dimension("smallest"), animates = animated && morph?.isOpening != true
        contentSize = CGSize(width: max(smallest, size.width), height: max(smallest, size.height))
        apply(extra.merging(["requested": Self.requested(contentSize)]) { $1 }, animate: animates, resizing: true)
        content.modalDidResize(contentSize, animated: animates)
    }

    public func apply(_ values: [String: Value], animate: Bool = false, resizing: Bool = false) {
        guard content != nil else { return }
        if rootView.loomView.isUpdating {
            let merged = pendingUpdate?.values.merging(values) { _, new in new } ?? values
            pendingUpdate = (merged, animate, resizing)
            return
        }
        let style = Self.metrics
        let duration = Double(style.dimension("resize"))
        let curveName = style.layoutName("resizeCurve")
        let curve = LoomCurve(kind: .timing(curveName), duration: duration, delay: 0)
        let before = rootView.pageFrame.size
        rootView.set(values, animation: animate ? (duration, curve) : nil)
        layOut(from: before, resizing: resizing, duration: animate ? duration : nil, curveName)
    }

    func chromeUpdated(appeared: Bool = false) {
        guard !isClosing else { return }
        let inset = Self.host.inset(presentingWindow)
        let covers = parent.map { rootView.hides($0.bounds.insetBy(dx: inset, dy: inset)) } == true
        hostWindow.ask("chrome", [identity, .bool(rootView.value("full")?.isTruthy == true),
                                  .bool(rootView.value("blur")?.isTruthy == true), rootView.value("dimAlpha") ?? .int(0),
                                  .bool(covers), .bool(rootView.view.isHidden), .bool(appeared)])
        guard let pendingUpdate, !rootView.loomView.isUpdating else { return }
        self.pendingUpdate = nil
        apply(pendingUpdate.values, animate: pendingUpdate.animate, resizing: pendingUpdate.resizing)
    }

    private func layOut(from before: CGSize, resizing: Bool, duration: Double?, _ curveName: String) {
        let page = rootView.pageFrame.size
        guard let content, page != .zero, before != page || (resizing && content.view.frame.size != page) else { return }
        if let morph, morph.isOpening { morph.retarget(to: rootView.containerFrame, contentSize: rootView.clipFrame.size) }
        content.modalLayout(CGRect(origin: .zero, size: page), duration: duration, curve: curveName)
        rootView.refreshContent()
    }

    public func show() {
        guard let content, !wasShown, !isClosing else { return }
        (wasShown, isWaiting) = (true, true)
        let stop = content.modalWhenReady { [weak self] in
            guard let self, self.isWaiting, !self.isClosing, let content = self.content else { return }
            self.isWaiting = false
            if !self.rootView.isPassivePreview { Self.host.arrowCursor() }
            self.present(content)
        }
        if isClosing { stop() } else { stopWaiting = stop }
    }

    public func dismiss(_ dismissal: Dismissal = .common, before: (() -> Void)? = nil) {
        guard !isClosing else { return }
        isClosing = true
        reportFocus()
        stopWaiting?()
        stopWaiting = nil
        bindClosing()
        content?.modalWillDisappear()
        var delay: CGFloat?
        if case let .noneDelayed(duration) = dismissal { delay = duration }
        let background = rootView
        let landing = close(common: dismissal == .common, animated: delay == nil)
        before?()
        if let landing {
            let liveControl = landing.live
            if liveControl == nil {
                rootView.play("dismiss", [.string("morph"), .null])
            }
            let border = morphBorder
            let startingFrame = liveControl != nil ? morph?.presentedOpeningFrame : nil
            morph?.cancel()
            rootView.isMorphing = true
            rootView.set(["morphing": .bool(true)])
            let request = MorphRequest(opening: false, host: rootView.loomView, liveContent: rootView.containerHost, restore: { [weak self] view in self?.restoreContainer(view) },
                image: landing.image, background: content?.modalBackgroundColor, borderWidth: border.width, borderColor: border.color,
                cornerRadius: content?.modalCornerRadius ?? Self.metrics.dimension("morphCorner"), controlCornerRadius: landing.shape.radius, controlCorners: landing.shape.corners,
                control: landing.shape.rect, modal: rootView.containerFrame, liveControl: liveControl, startingFrame: startingFrame, completion: { [weak self, weak background] in
                    guard let self else {
                        background?.view.removeFromSuperview()
                        return
                    }
                    self.morph = nil
                    if liveControl != nil {
                        self.finishClosing()
                        return
                    }
                    if let background {
                        background.play("dismiss", [.string("morphEnd"), .null], moving: [("chrome", background.view)], holdsLastFrame: true) { [weak background] in
                            background?.view.removeFromSuperview()
                        }
                    }
                    self.detach()
                })
            morph = Self.host.morph(request)
            if morph == nil {
                rootView.isMorphing = false
            }
            return
        }
        if heldRegionLands {
            morph?.cancel()
            morph = nil
        }
        let leave = { [weak self, weak background] in
            background?.view.removeFromSuperview()
            self?.detach()
        }
        if let delay {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(delay), execute: leave)
            return
        }
        background.play("dismiss", [.string("common"), layerMotion.map(Value.double) ?? .null], moving: background.windowMotion, holdsLastFrame: true, completion: leave)
        if case let .scaleLayerToRect(destination, flying, source, rect) = dismissal { background.fly(flying, from: rect, of: source, to: destination) }
    }

    private var morphBorder: (width: CGFloat, color: LoomColor?) {
        guard let style = rootView.loomView.visualStyle(ofElement: "modal.container"), style.borderWidth > 0, let ref = style.borderColor else { return (0, nil) }
        let color = rootView.loomView.theme.color(ref, default: "clear")
        return color.alpha > 0 ? (style.borderWidth, color) : (0, nil)
    }

    private func restoreContainer(_ view: LoomHost) {
        rootView.isMorphing = false
        rootView.reattachContainer(view)
        rootView.set(["morphing": .bool(false)])
    }

    private func finishClosing() {
        morph?.cancel()
        morph = nil
        rootView.view.removeFromSuperview()
        detach()
    }

    private func gone() {
        if isClosing { reportFocus() }
        let answer = hostWindow.ask("gone", [identity, .bool(presentingWindow.isKeyWindow)])
        apply(answer)
        hostWindow.sheets.remove(self)
        if !isClosing { handOverDim(answer, closing: true, animated: false) }
    }

    private func apply(_ answer: LoomRecord) {
        if answer["release"]?.asInt != nil {
            sourceHold?.restore()
            sourceHold = nil
        }
        if answer["restore"]?.asList != nil, let previousOwner,
           let target = previousFocus?.target(in: presentingWindow, allowing: { Self.focusOwner($0) === previousOwner }) {
            _ = presentingWindow.focus(target)
        }
        if case let .bool(hold) = answer["regionHold"] {
            regionHold?(hold)
            if !hold { regionHold = nil }
        }
    }

    private func handOverDim(_ answer: LoomRecord, closing: Bool, animated: Bool) {
        hostWindow.sheet(answer["dimmed"])?.rootView.play("handOver", [
            .bool(closing), rootView.value("dimAlpha") ?? .null, Self.dimDuration(closing: closing, animated: animated)
        ])
    }

    static func offersMorph(_ view: LoomPlatformView, _ rect: @autoclosure () -> CGRect, in window: LoomPlatformWindow, held: Bool = false) -> Bool {
        view.window === window && (held || !view.isHiddenOrHasHiddenAncestor) && usable(rect())
    }

    private func source(_ plan: LoomRecord) -> LoomPlatformView? {
        guard plan["source"] == .bool(true), let view = morphSource?(),
              Self.offersMorph(view, view.bounds, in: presentingWindow, held: view === heldSource) else { return nil }
        return view
    }

    private func region(_ plan: LoomRecord) -> Region? {
        guard plan["region"] == .bool(true), let region = morphRegion?(),
              Self.offersMorph(region.view, region.rect, in: presentingWindow) else { return nil }
        return region
    }

    private func close(common: Bool, animated: Bool) -> (shape: Shape, image: LoomPixelImage?, live: (layer: LoomPlatformLayer, host: LoomPlatformView)?)? {
        let plan = hostWindow.ask("landing", [identity, .bool(common), .bool(LoomModalMorph.reduceMotion())])
        let view = source(plan)
        let region = view == nil ? region(plan) : nil
        let live = region?.landingLayer
        let frame = rootView.containerHost.frame
        var layer: LoomPlatformLayer?
        if let live, Self.evaluate("modalLive", [.bool(heldRegionLands), .double(frame.width), .double(frame.height)])["ask"] == .bool(true) {
            layer = live()
        }
        let destination: [Value] = [.bool(view != nil || region != nil), .bool(live != nil),
                                    .bool(layer != nil), .bool(openingShape != nil), .bool(openingImage != nil)]
        let answer = hostWindow.ask("close", [identity, .bool(presentingWindow.isKeyWindow), .list(destination)])
        handOverDim(answer, closing: true, animated: animated)
        apply(answer)
        NotificationCenter.default.post(name: Self.stackDidChange, object: presentingWindow)
        let target = answer["landing"]?.asString
        switch target {
        case "picture": return openingShape.map { ($0, openingImage, nil) }
        case "live", "shape":
            let host = rootView.loomView
            if let view {
                let rect = host.convert(view.bounds, from: view)
                let shape = Self.host.controlShape(view)
                return ((rect, shape.radius, shape.corners), openingImage, nil)
            }
            guard let region else { return nil }
            let shape = (host.convert(region.rect, from: region.view), region.cornerRadius, LoomModalMorph.allCorners)
            if target == "live" { return (shape, nil, layer.map { ($0, region.view) }) }
            return (shape, openingImage, nil)
        default: return nil
        }
    }

    private func startMorph(from rect: CGRect, image: LoomPixelImage?, cornerRadius: CGFloat, corners: LoomPlatformCorners) {
        guard let content else { return }
        let border = morphBorder
        rootView.isMorphing = true
        rootView.set(["morphing": .bool(true)])
        let request = MorphRequest(opening: true, host: rootView.loomView, liveContent: rootView.containerHost, restore: { [weak self] view in self?.restoreContainer(view) },
            image: image, background: content.modalBackgroundColor, borderWidth: border.width, borderColor: border.color,
            cornerRadius: content.modalCornerRadius, controlCornerRadius: cornerRadius, controlCorners: corners,
            control: rect, modal: rootView.containerFrame, liveControl: nil, startingFrame: nil, completion: { [weak self] in
                self?.morph = nil
            })
        morph = Self.host.morph(request)
        if morph == nil {
            restoreContainer(rootView.containerHost)
        }
    }

    private func applySize(_ mode: String, _ size: CGSize) {
        switch mode {
        case "measure": content?.modalMeasure(size)
        case "window": resize(to: size, animated: false)
        case "clip": resize(to: rootView.clipFrame.size, animated: false)
        default: break
        }
    }

    public static var layerDuration: Double?

    private func present(_ content: LoomDocumentModalContent) {
        guard let view = parent else { return }
        let traits = content.modalTraits, contentView = content.view
        let plan = hostWindow.ask("present", [identity, .string(appear.planKind), .bool(LoomModalMorph.reduceMotion()),
                                              Self.layerDuration.map(Value.double) ?? .null])
        let source = self.source(plan)
        let shared = source.flatMap { button in hostWindow.sheets.live.first { $0.heldSource === button }?.sourceHold }
        let floating = view.subviews.filter(Self.host.floatsAbove).map { Value.int(hostWindow.number($0)) }
        chromeUpdated()
        reportFocus(saving: true)
        let root = hostWindow.ask("ready", [identity, source.map { _ in .int(shared?.id ?? owner) } ?? .null,
                                            traits.focus.map(Value.bool) ?? .null, .list(floating),
                                            Self.rectValue(view.bounds), .double(Self.host.inset(presentingWindow))])
        func revealStandaloneContent() {
            let revealContent = Self.host.prepare([contentView]) {
                view.addHost(contentView)
                let placement = Self.evaluate("modalStandalone", [Self.rectValue(view.frame), Self.rectValue(contentView.frame)])
                contentView.place(at: placement.frame("rect").origin)
            }
            revealContent()
            if animated {
                rootView.play("reveal", [], moving: [("content", contentView)])
            }
        }
        if plan["standalone"] == .string("below") { revealStandaloneContent() }
        content.modalWillAppear()
        rootView.frame = root.frame("rect")
        rootView.outline = root.dimension("corner")
        if plan["measure"] == .bool(true) { content.modalMeasure(rootView.bounds.size) }
        if rootView.loomView.hasPendingUpdate {
            LoomDocumentModalView.joinRunLoopCommit()
            rootView.loomView.updateNow()
        }
        rootView.containerHost.frame = rootView.containerFrame
        applySize(plan.layoutName("initial"), rootView.bounds.size)
        layerMotion = plan["layer"]?.asDouble
        let morphSourceView = root["motion"] == .string("grow") ? source : nil
        var sourceRegion: Region?
        let morphStaticSource = root["motion"] == .string("snapshot") ? morphSnapshot ?? LoomModalMorphContext.consumeSnapshot().map { ($0.image, $0.screenRect) } : nil
        rootView.onParentResize = { [weak self] size in self?.applySize(plan.layoutName("resize"), size) }

        let belowView = hostWindow.sibling(root["insertBefore"], in: view)

        let revealBackground = Self.host.prepare([rootView.view]) {
            view.addHost(rootView.view, below: belowView)
            handOverDim(root, closing: false, animated: animated)
        }
        if let morphSourceView {
            let sourceRect = rootView.loomView.convert(morphSourceView.bounds, from: morphSourceView)
            let displayedRect = rootView.loomView.convert(LoomModalMorph.displayedBounds(morphSourceView), from: morphSourceView)
            openingImage = LoomModalMorph.controlImage(morphSourceView)
            let shape = Self.host.controlShape(morphSourceView)
            openingShape = (sourceRect, shape.radius, shape.corners)
            startMorph(from: displayedRect, image: openingImage, cornerRadius: shape.radius, corners: shape.corners)
        } else if root["motion"] == .string("region"), let region = region(plan) {
            sourceRegion = region
            let sourceRect = rootView.loomView.convert(region.rect, from: region.view)
            openingImage = LoomModalMorph.controlImage(region.view, rect: region.rect)
            openingShape = region.landingLayer == nil ? (sourceRect, region.cornerRadius, LoomModalMorph.allCorners) : nil
            startMorph(from: sourceRect, image: openingImage, cornerRadius: region.cornerRadius, corners: LoomModalMorph.allCorners)
        } else if let morphStaticSource {
            let sourceRect = rootView.loomView.convert(presentingWindow.rect(fromScreen: morphStaticSource.screenRect), from: nil)
            startMorph(from: sourceRect, image: morphStaticSource.image, cornerRadius: 0, corners: LoomModalMorph.allCorners)
        }
        if plan["standalone"] == .string("above") { revealStandaloneContent() }
        regionHold = sourceRegion?.onHold
        let started = hostWindow.ask("started", [identity, .bool(morph != nil), .bool(regionHold != nil)])
        heldRegionLands = sourceRegion?.landingLayer != nil && started["regionHold"] == .bool(true)
        if morph != nil, let morphSourceView {
            heldSource = morphSourceView
            sourceHold = shared
            if let id = started["hide"]?.asInt { sourceHold = (id, Self.hideSource(morphSourceView)) }
        }
        apply(started)
        if case let .bool(takesFocus) = root["takeFocus"] {
            let responder = takesFocus ? content.modalFirstResponder() : nil
            presentingWindow.makeFirstResponder(responder as? LoomPlatformResponder)
        }
        if !animated { content.modalDidAppear(false) }
        revealBackground()
        if animated {
            let motion = Self.styled("enterSheet", [.string(appear.planKind), .bool(traits.fullScreen), .bool(morph == nil && plan["ordinary"] == .bool(true)),
                .bool(traits.visualEffect), appear.planSource, Self.rectValue(containerView.frame)])
            rootView.play("present", [motion["body"] ?? .null, layerMotion.map(Value.double) ?? .null], moving: rootView.windowMotion) { [weak self] in
                guard let self, !self.isClosing else { return }
                self.content?.modalDidAppear(true)
                self.chromeUpdated(appeared: true)
            }
        }
        if !animated { chromeUpdated(appeared: true) }
    }

    private static func monitorInput(_ window: LoomPlatformWindow, _ owner: NSObject, _ keys: Bindings, _: LoomDocumentModalContent) {
        guard let modal = owner as? LoomDocumentModal else { return }
        modal.monitor = LoomView.input.monitor([.keyDown, .primaryDown, .secondaryDown]) { [weak modal] event in
            guard let modal, event.eventWindow === modal.presentingWindow else { return false }
            let answer = modal.hostWindow.answer, id = modal.identity
            if event.eventKind != .keyDown {
                if answer["finish"]?.asList?.contains(id) == true { keys.closingPress?() }
                return answer["keys"] == id && keys.pointer?() == .invoked
            }
            guard !modal.presentingWindow.isComposing else { return false }
            switch LoomKeyNames.navigation(event.keyCode) {
            case "escape": return answer["escape"] == id && keys.escape?() == .invoked
            case "return": return (answer["enter"] == id || answer["guard"] == id) && keys.enter?() == .invoked
            default: return answer["keys"] == id && keys.any?() == .invoked
            }
        }
    }
}
