//
//  LiquidStretchView.swift
//  LiquidStretch
//
//  UIView контейнер с эффектом squash & stretch при drag
//  Порт из Flutter liquid_glass_renderer
//

import UIKit

/// View контейнер, который применяет эффект squash & stretch к своему содержимому при drag.
///
/// Использование:
/// ```swift
/// let stretchView = LiquidStretchView()
/// stretchView.contentView = myButton
/// view.addSubview(stretchView)
/// ```
///
/// Поведение:
/// - При касании view увеличивается на `interactionScale`
/// - При drag применяется деформация squash/stretch с сопротивлением
/// - После отпускания view упруго возвращается в исходное состояние
public final class LiquidStretchView: UIView {
    
    // MARK: - Configuration
    
    /// Масштаб при касании (default: 1.05)
    public var interactionScale: CGFloat = 1.05
    
    /// Множитель растяжения (default: 0.5)
    /// Значение 0 = нет растяжения, 1 = растяжение равно drag offset
    public var stretchFactor: CGFloat = 0.5
    
    /// Сопротивление drag (default: 0.08)
    /// Чем выше значение, тем "тягучее" ощущается drag
    public var resistance: CGFloat = 0.08
    
    /// Включить/выключить эффект
    public var isStretchEnabled: Bool = true
    
    // MARK: - Content
    
    /// View, к которому применяется эффект
    /// Автоматически добавляется как subview и заполняет bounds
    public var contentView: UIView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let content = contentView {
                content.translatesAutoresizingMaskIntoConstraints = false
                addSubview(content)
                NSLayoutConstraint.activate([
                    content.topAnchor.constraint(equalTo: topAnchor),
                    content.leadingAnchor.constraint(equalTo: leadingAnchor),
                    content.trailingAnchor.constraint(equalTo: trailingAnchor),
                    content.bottomAnchor.constraint(equalTo: bottomAnchor)
                ])
            }
        }
    }
    
    // MARK: - Callbacks
    
    /// Вызывается при начале interaction
    public var onInteractionBegan: (() -> Void)?
    
    /// Вызывается при окончании interaction
    public var onInteractionEnded: (() -> Void)?
    
    /// Вызывается при каждом обновлении transform
    public var onTransformUpdate: ((CGAffineTransform) -> Void)?
    
    // MARK: - Private Properties
    
    private var isDragging = false
    private var accumulatedOffset: CGSize = .zero
    
    private lazy var offsetAnimator: SpringAnimator = {
        let animator = SpringAnimator()
        animator.onUpdate = { [weak self] value in
            self?.applyStretchTransform(offset: value)
        }
        animator.onComplete = { [weak self] in
            self?.onInteractionEnded?()
        }
        return animator
    }()
    
    private lazy var scaleAnimator: SingleSpringAnimator = {
        let animator = SingleSpringAnimator()
        animator.onUpdate = { [weak self] _ in
            guard let self = self else { return }
            self.applyStretchTransform(offset: self.offsetAnimator.currentValue)
        }
        return animator
    }()
    
    private lazy var panGesture: UIPanGestureRecognizer = {
        let gesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        gesture.maximumNumberOfTouches = 1
        gesture.delegate = self
        return gesture
    }()
    
    // MARK: - Initialization
    
    public override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }
    
    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }
    
    private func commonInit() {
        addGestureRecognizer(panGesture)
        clipsToBounds = false
    }
    
    // MARK: - Gesture Handling
    
    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard isStretchEnabled else { return }
        
        switch gesture.state {
        case .began:
            isDragging = true
            accumulatedOffset = .zero
            onInteractionBegan?()
            
            // Animate scale up
            scaleAnimator.springType = .interactive
            scaleAnimator.animateTo(interactionScale)
            
            // Set interactive spring for offset
            offsetAnimator.springType = .interactive
            
        case .changed:
            let translation = gesture.translation(in: self)
            accumulatedOffset = CGSize(width: translation.x, height: translation.y)
            
            // Apply resistance and animate to target
            let resistedOffset = StretchMath.applyResistance(
                to: accumulatedOffset,
                resistance: resistance
            )
            offsetAnimator.targetValue = resistedOffset
            
        case .ended, .cancelled, .failed:
            isDragging = false
            
            // Animate back to rest
            scaleAnimator.springType = .bouncy
            scaleAnimator.animateTo(1.0)
            
            offsetAnimator.springType = .bouncy
            offsetAnimator.animateTo(.zero)
            
        default:
            break
        }
    }
    
    // MARK: - Transform Application
    
    private func applyStretchTransform(offset: CGSize) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        
        let currentScale = scaleAnimator.currentValue
        
        // Вычисляем stretch transform
        let effectiveStretch = CGSize(
            width: offset.width * stretchFactor,
            height: offset.height * stretchFactor
        )
        
        let stretchScale = StretchMath.computeStretchScale(
            stretchPixels: effectiveStretch,
            viewSize: bounds.size
        )
        
        // Комбинируем interaction scale и stretch scale
        let totalScaleX = currentScale * stretchScale.width
        let totalScaleY = currentScale * stretchScale.height
        
        // Строим финальный transform
        let transform = CGAffineTransform(scaleX: totalScaleX, y: totalScaleY)
            .translatedBy(x: effectiveStretch.width, y: effectiveStretch.height)
        
        // Применяем к contentView
        contentView?.transform = transform
        
        onTransformUpdate?(transform)
    }
    
    // MARK: - Public Methods
    
    /// Сбрасывает transform в исходное состояние
    public func resetTransform(animated: Bool = true) {
        if animated {
            scaleAnimator.springType = .smooth
            scaleAnimator.animateTo(1.0)
            
            offsetAnimator.springType = .smooth
            offsetAnimator.animateTo(.zero)
        } else {
            scaleAnimator.setValue(1.0)
            offsetAnimator.setValue(.zero)
            contentView?.transform = .identity
        }
    }
    
    /// Программно применяет stretch эффект
    public func applyStretch(offset: CGSize, animated: Bool = true) {
        let resistedOffset = StretchMath.applyResistance(to: offset, resistance: resistance)
        
        if animated {
            offsetAnimator.springType = .smooth
            offsetAnimator.animateTo(resistedOffset)
        } else {
            offsetAnimator.setValue(resistedOffset)
        }
    }
}

// MARK: - UIGestureRecognizerDelegate

extension LiquidStretchView: UIGestureRecognizerDelegate {
    
    public func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // Позволяем работать вместе с другими жестами (scroll, tap и т.д.)
        return true
    }
}

// MARK: - Convenience Initializer

public extension LiquidStretchView {
    
    /// Создаёт LiquidStretchView с заданным contentView
    convenience init(content: UIView) {
        self.init(frame: .zero)
        self.contentView = content
    }
    
    /// Создаёт LiquidStretchView с полной конфигурацией
    convenience init(
        content: UIView,
        interactionScale: CGFloat = 1.05,
        stretchFactor: CGFloat = 0.5,
        resistance: CGFloat = 0.08
    ) {
        self.init(frame: .zero)
        self.contentView = content
        self.interactionScale = interactionScale
        self.stretchFactor = stretchFactor
        self.resistance = resistance
    }
}

