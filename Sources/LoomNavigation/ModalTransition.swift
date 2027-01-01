import CLoomBridge
import LoomBridge
import LoomCore
import LoomCoreAnimation
import LoomCoreAnimationCA
import LoomGeometry

public final class LoomModalTransition {
    public static let allCorners: CACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]

    static var shadowRadius: CGFloat { NavigationLayout.shadowRadius }
}

public final class LoomGlassLensLayerStack {
    private typealias Policy = LoomGlassLensStackPolicy

    public static let renderOutset = LoomGlassLensFilterConfiguration.renderOutset

    public let backdrop: CALayer
    public let surface = CALayer()
    public let unlensedContent = CALayer()
    private let background: CALayer
    public let content = CALayer()
    private let foreground: CALayer
    private let highlight: CALayer
    private let contentMask = CAShapeLayer()
    private let backdropField: CALayer
    private let backgroundField: CALayer
    private let contentField: CALayer
    private let foregroundField: CALayer

    public init?(
        makeLayer: (String) -> CALayer,
        makeEffect: (String) -> NSObject,
        makeFilter: (String, Set<String>) -> NSObject?,
        hasSetter: (NSObject, String) -> Bool,
        highlightMatrix: () -> NSValue,
        white: CGColor,
        clear: CGColor,
        black: CGColor
    ) {
        guard let backgroundFilter = makeFilter(Policy.backgroundFilter, LoomGlassLensFilterConfiguration.requiredBackgroundInputs),
              let foregroundFilter = makeFilter(Policy.foregroundFilter, LoomGlassLensFilterConfiguration.foregroundInputs),
              let highlightFilter = makeFilter(Policy.highlightFilter, Policy.highlightInputs),
              let backdropDisplacement = makeFilter(Policy.displacementFilter, Policy.displacementInputs),
              let contentDisplacement = makeFilter(Policy.displacementFilter, Policy.displacementInputs) else {
            return nil
        }
        backdrop = makeLayer(Policy.backdropLayer)
        background = makeLayer(Policy.backdropLayer)
        foreground = makeLayer(Policy.backdropLayer)
        let backdropEffect = makeEffect(Policy.displacementEffect)
        let contentEffect = makeEffect(Policy.displacementEffect)
        for effect in [backdropEffect, contentEffect] {
            for (key, value) in Policy.displacementDefaults { effect.setValue(value, forKey: key) }
        }
        func shape(effect: NSObject, name: String) -> CALayer {
            let field = makeLayer(Policy.fieldLayer)
            field.name = name
            field.frame = .zero
            field.setValue(effect, forKey: "effect")
            field.setValue(0.0, forKey: "smoothness")
            let element = makeLayer(Policy.elementLayer)
            element.frame = field.bounds
            element.cornerRadius = 0
            element.setValue(Policy.elementMode, forKey: "mode")
            element.setValue(Policy.elementOperation, forKey: "operation")
            field.addSublayer(element)
            return field
        }
        backdropField = shape(effect: backdropEffect, name: Policy.backdrop.field)
        contentField = shape(effect: contentEffect, name: Policy.content.field)
        func output() -> NSObject {
            let effect = makeEffect(Policy.outputEffect)
            for (key, value) in Policy.outputDefaults(renderOutset: Self.renderOutset) {
                effect.setValue(value, forKey: key)
            }
            return effect
        }
        backgroundField = shape(effect: output(), name: Policy.background.field)
        foregroundField = shape(effect: output(), name: Policy.foreground.field)
        let highlightEffect = makeEffect(Policy.highlightEffect)
        highlightEffect.setValue(white, forKey: "keyColor")
        highlightEffect.setValue(white, forKey: "fillColor")
        for (key, value) in LoomGlassLensFilterConfiguration.highlightDefaults {
            if hasSetter(highlightEffect, key) { highlightEffect.setValue(value, forKey: key) }
        }
        highlight = shape(effect: highlightEffect, name: Policy.highlightName)
        highlightFilter.setValue(highlightMatrix(), forKey: "inputColorMatrix")
        highlightFilter.setValue(Policy.inputClamp, forKey: "inputClamp")
        highlight.filters = [highlightFilter]
        for (filter, binding, field) in [
            (backgroundFilter, Policy.background, backgroundField),
            (foregroundFilter, Policy.foreground, foregroundField),
            (backdropDisplacement, Policy.backdrop, backdropField),
            (contentDisplacement, Policy.content, contentField),
        ] {
            filter.setValue(binding.name, forKey: "name")
            filter.setValue(field.name!, forKey: Policy.sourceInput)
        }
        let backgroundKeys = Set(backgroundFilter.value(forKey: "inputKeys") as? [String] ?? [])
        func setBackground(_ value: Any, forKey key: String) {
            if backgroundKeys.contains(key) { backgroundFilter.setValue(value, forKey: key) }
        }
        for key in LoomGlassLensFilterConfiguration.backgroundZeroInputs {
            setBackground(0.0, forKey: key)
        }
        for key in LoomGlassLensFilterConfiguration.backgroundUnitInputs {
            setBackground(1.0, forKey: key)
        }
        setBackground(clear, forKey: "inputFaceColorMatrixFillColor")
        setBackground(black, forKey: "inputShadowColorMatrixFillColor")
        setBackground(NSValue(size: Policy.shadowOffset), forKey: "inputShadowOffset")
        for (key, value) in LoomGlassLensFilterConfiguration.backgroundDefaults {
            setBackground(value, forKey: key)
        }
        for (key, value) in LoomGlassLensFilterConfiguration.foregroundDefaults {
            foregroundFilter.setValue(value, forKey: key)
        }
        backdropDisplacement.setValue(Policy.initialAmount, forKey: Policy.amountInput)
        contentDisplacement.setValue(Policy.initialAmount, forKey: Policy.amountInput)
        backdrop.filters = [backdropDisplacement]
        background.filters = [backgroundFilter]
        content.filters = [contentDisplacement]
        foreground.filters = [foregroundFilter]
        backdrop.addSublayer(backdropField)
        background.addSublayer(backgroundField)
        content.addSublayer(contentField)
        foreground.addSublayer(foregroundField)
        contentField.zPosition = Policy.contentFieldZPosition
        unlensedContent.name = Policy.unlensedContentName
        for layer in [surface, content, contentMask, unlensedContent] {
            layer.anchorPoint = .zero
            layer.masksToBounds = false
        }
        content.mask = contentMask
        contentMask.fillColor = black
        for layer in [background, content, foreground, highlight] { surface.addSublayer(layer) }
    }

    public func update(frame: CGRect, progress: CGFloat, canvasSize: CGSize, scale: CGFloat, animation: LoomGlassLensAnimation) {
        let layout = LoomGlassLensLayout(frame: frame, progress: progress, canvasSize: canvasSize,
                                         scale: scale, renderOutset: Self.renderOutset)
        let bounds = layout.contentBounds
        let fieldBounds = layout.fieldBounds
        unlensedContent.frame = layout.unlensedContentFrame
        animation.frame(backdrop, layout.backdropFrame, boundsOrigin: fieldBounds.origin)
        animation.frame(surface, layout.surfaceFrame)
        for layer in [backdrop, background, foreground, highlight] {
            animation.update(layer, key: "opacity", value: layout.opacity)
        }
        for layer in [content, contentMask] {
            animation.frame(layer, bounds)
            layer.contentsScale = layout.scale
        }
        for layer in [background, foreground] {
            animation.frame(layer, fieldBounds, boundsOrigin: fieldBounds.origin)
            layer.contentsScale = layout.scale
        }
        for field in [backdropField, backgroundField, contentField, foregroundField, highlight] {
            animation.frame(field, fieldBounds, boundsOrigin: fieldBounds.origin)
            field.contentsScale = layout.scale
            if let shape = field.sublayers?.first {
                animation.frame(shape, bounds)
                animation.update(shape, key: "cornerRadius", value: layout.cornerRadius)
                shape.contentsScale = layout.scale
            }
        }
        for layer in [backdrop, background, foreground] { layer.setValue(layout.scale, forKey: "scale") }
        animation.update(contentMask, key: "path", value: CGPath(roundedRect: bounds, cornerWidth: layout.cornerRadius,
                                                               cornerHeight: layout.cornerRadius, transform: nil))
        for update in Policy.apply(layout: layout) {
            let layer: CALayer
            switch update.target {
            case .backdrop: layer = backdrop
            case .backdropField: layer = backdropField
            case .background: layer = background
            case .content: layer = content
            case .contentField: layer = contentField
            case .foreground: layer = foreground
            }
            animation.update(layer, key: update.keyPath, value: update.value)
        }
    }
}

public enum LoomGlassLensAnimation {
    case immediate
    case animated(duration: TimeInterval, timingFunction: CAMediaTimingFunctionName)
    case spring(duration: TimeInterval)

    private typealias Plan = LoomGlassLensAnimationUpdatePlan

    private var animationDuration: TimeInterval? {
        switch self {
        case .immediate: return nil
        case let .animated(duration, _), let .spring(duration): return Plan.duration(duration)
        }
    }

    public var duration: TimeInterval { animationDuration ?? 0 }

    public func update(_ layer: CALayer, key: String, value: Any) {
        let plan = Plan.update(current: layer.value(forKeyPath: key), next: value, duration: animationDuration) {
            let existing = layer.animation(forKey: key) as? CABasicAnimation
            return Plan.previous(hasExistingAnimation: existing != nil,
                                 presentation: layer.presentation()?.value(forKeyPath: key),
                                 existingFromValue: existing?.fromValue, current: layer.value(forKeyPath: key))
        }
        switch plan.action {
        case .noOp:
            return
        case .clearAnimationAndStop:
            layer.removeAnimation(forKey: key)
            return
        case .setImmediateWithoutAnimation, .animate:
            layer.setValue(value, forKeyPath: key)
            layer.removeAnimation(forKey: key)
        }
        guard case .animate = plan.action else { return }
        let animation: CABasicAnimation
        switch self {
        case .immediate:
            return
        case let .animated(duration, timingFunction):
            animation = CABasicAnimation(key, seconds: duration, curve: .init(name: timingFunction))
        case let .spring(duration):
            animation = CASpringAnimation.navigation(keyPath: key, duration: duration)
        }
        animation.fromValue = plan.previous
        animation.toValue = value
        layer.add(animation, forKey: key)
    }

    public func frame(_ layer: CALayer, _ frame: CGRect, boundsOrigin: CGPoint = .zero) {
        let bounds = CGRect(origin: boundsOrigin, size: frame.size)
        if case .immediate = self {
            if layer.position != frame.origin { layer.position = frame.origin }
            if layer.bounds != bounds { layer.bounds = bounds }
            layer.removeAnimation(forKey: "position")
            layer.removeAnimation(forKey: "bounds")
            return
        }
        update(layer, key: "position", value: NSValue(point: frame.origin))
        update(layer, key: "bounds", value: NSValue(rect: bounds))
    }
}
