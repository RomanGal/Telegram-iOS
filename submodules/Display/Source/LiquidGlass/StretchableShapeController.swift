//
//  StretchableShapeController.swift
//  MetalPlaygroud
//
//  Контроллер желейной анимации для одной SDF-формы.
//  Управляет stretch-параметрами (scale, offset) при touch/drag взаимодействии.
//  Использует Apple-style spring анимацию с dampingRatio и response параметрами.
//

import UIKit

/// Контроллер желейной деформации для SDF-формы.
///
/// Использование:
/// ```swift
/// let controller = StretchableShapeController()
/// controller.onStretchUpdate = { scale, offset in
///     // Обновить форму с новыми stretch-параметрами
/// }
///
/// // При touch began:
/// controller.handleTouchBegan()
///
/// // При drag:
/// controller.handleDrag(translation: CGSize(width: dx, height: dy))
///
/// // При touch ended:
/// controller.handleTouchEnded()
/// ```
public final class StretchableShapeController {
    
    // MARK: - Configuration
    
    /// Масштаб при касании (default: 1.03 для iOS-like эффекта)
    public var interactionScale: CGFloat = 1.03
    
    /// Множитель растяжения (default: 0.28)
    /// Влияет на силу деформации при drag
    public var stretchFactor: CGFloat = 0.28
    
    /// Сопротивление drag (default: 0.1)
    /// Чем выше значение, тем "тягучее" ощущается drag
    public var resistance: CGFloat = 0.1
    
    /// Множитель сохранения объёма (default: 0.5)
    /// Влияет на squash/stretch эффект
    public var volumeFactor: CGFloat = 0.5
    
    /// Размер view для вычисления относительного stretch
    /// Должен быть установлен перед использованием
    public var viewSize: CGSize = CGSize(width: 100, height: 100)
    
    /// Spring параметры для interactive режима (во время drag)
    public var interactiveSpring: AppleSpringParameters = .interactive
    
    /// Spring параметры для bouncy режима (при отпускании)
    public var bouncySpring: AppleSpringParameters = .iosLike
    
    // MARK: - Current State
    
    /// Текущий масштаб stretch (X, Y)
    public private(set) var currentStretchScale: CGSize = CGSize(width: 1, height: 1)
    
    /// Текущее смещение stretch
    public private(set) var currentStretchOffset: CGSize = .zero
    
    /// Флаг активного взаимодействия
    public private(set) var isInteracting: Bool = false
    
    // MARK: - Callbacks
    
    /// Вызывается при каждом обновлении stretch-параметров
    /// Parameters: (scale, offset)
    public var onStretchUpdate: ((CGSize, CGSize) -> Void)?
    
    /// Вызывается при начале взаимодействия
    public var onInteractionBegan: (() -> Void)?
    
    /// Вызывается при окончании взаимодействия
    public var onInteractionEnded: (() -> Void)?
    
    // MARK: - Private Properties
    
    /// Аниматор для offset (Apple-style)
    private lazy var offsetAnimator: AppleSpringAnimator = {
        let animator = AppleSpringAnimator(springParameters: interactiveSpring)
        animator.onUpdate = { [weak self] value in
            self?.updateStretchFromAnimators()
        }
        animator.onComplete = { [weak self] in
            guard let self = self, !self.isInteracting else { return }
            self.onInteractionEnded?()
        }
        return animator
    }()
    
    /// Аниматор для scale (Apple-style)
    private lazy var scaleAnimator: AppleSingleSpringAnimator = {
        let animator = AppleSingleSpringAnimator(springParameters: interactiveSpring)
        animator.onUpdate = { [weak self] _ in
            self?.updateStretchFromAnimators()
        }
        return animator
    }()
    
    /// Накопленное смещение при drag
    private var accumulatedOffset: CGSize = .zero
    
    // MARK: - Initialization
    
    public init() {
        scaleAnimator.setValue(1.0)
        offsetAnimator.setValue(.zero)
    }
    
    // MARK: - Public Methods
    
    /// Обрабатывает начало касания
    public func handleTouchBegan() {
        isInteracting = true
        onInteractionBegan?()
        
        // Animate scale up с interactive spring
        scaleAnimator.springParameters = interactiveSpring
        scaleAnimator.animateTo(interactionScale)
        
        // Set interactive spring for offset
        offsetAnimator.springParameters = interactiveSpring
    }
    
    /// Обрабатывает перетаскивание
    /// - Parameter translation: Смещение от начальной точки касания
    public func handleDrag(translation: CGSize) {
        guard isInteracting else { return }
        
        accumulatedOffset = translation
        
        // Применяем сопротивление к offset
        let resistedOffset = StretchMath.applyResistance(
            to: accumulatedOffset,
            resistance: resistance
        )
        
        // При активном drag обновляем значение напрямую для мгновенного отклика
        // Spring будет использоваться только при отпускании
        offsetAnimator.setValue(resistedOffset)
        updateStretchFromAnimators()
    }
    
    /// Обрабатывает окончание касания
    public func handleTouchEnded() {
        isInteracting = false
        accumulatedOffset = .zero
        
        // Animate back to rest с bouncy spring (iOS-like)
        scaleAnimator.springParameters = bouncySpring
        scaleAnimator.animateTo(1.0)
        
        offsetAnimator.springParameters = bouncySpring
        offsetAnimator.animateTo(.zero)
    }
    
    /// Сбрасывает состояние stretch
    /// - Parameter animated: Использовать ли анимацию
    public func reset(animated: Bool = true) {
        isInteracting = false
        accumulatedOffset = .zero
        
        if animated {
            scaleAnimator.springParameters = .smooth
            scaleAnimator.animateTo(1.0)
            
            offsetAnimator.springParameters = .smooth
            offsetAnimator.animateTo(.zero)
        } else {
            scaleAnimator.setValue(1.0)
            offsetAnimator.setValue(.zero)
            currentStretchScale = CGSize(width: 1, height: 1)
            currentStretchOffset = .zero
            onStretchUpdate?(currentStretchScale, currentStretchOffset)
        }
    }
    
    /// Программно применяет stretch
    /// - Parameters:
    ///   - offset: Смещение для stretch
    ///   - animated: Использовать ли анимацию
    public func applyStretch(offset: CGSize, animated: Bool = true) {
        let resistedOffset = StretchMath.applyResistance(to: offset, resistance: resistance)
        
        if animated {
            offsetAnimator.springParameters = .smooth
            offsetAnimator.animateTo(resistedOffset)
        } else {
            offsetAnimator.setValue(resistedOffset)
        }
    }
    
    /// Применяет настройки из TabBarIndicatorStretchSettings
    /// - Parameter settings: Настройки растяжения для индикатора таб-бара
    func applySettings(_ settings: TabBarIndicatorStretchSettings) {
        applyStretchParameters(
            interactionScale: settings.interactionScale,
            stretchFactor: settings.stretchFactor,
            resistance: settings.resistance,
            volumeFactor: settings.volumeFactor,
            springStiffness: settings.springStiffness,
            springDamping: settings.springDamping
        )
    }
    
    /// Применяет настройки из InputBarStretchSettings
    /// - Parameter settings: Настройки растяжения для input bar
    func applySettings(_ settings: InputBarStretchSettings) {
        applyStretchParameters(
            interactionScale: settings.interactionScale,
            stretchFactor: settings.stretchFactor,
            resistance: settings.resistance,
            volumeFactor: settings.volumeFactor,
            springStiffness: settings.springStiffness,
            springDamping: settings.springDamping
        )
    }
    
    /// Применяет настройки из SliderStretchSettings
    /// - Parameter settings: Настройки растяжения для слайдера
    func applySettings(_ settings: SliderStretchSettings) {
        applyStretchParameters(
            interactionScale: settings.interactionScale,
            stretchFactor: settings.stretchFactor,
            resistance: settings.resistance,
            volumeFactor: settings.volumeFactor,
            springStiffness: settings.springStiffness,
            springDamping: settings.springDamping
        )
    }
    
    /// Общий метод для применения stretch параметров
    private func applyStretchParameters(
        interactionScale: Float,
        stretchFactor: Float,
        resistance: Float,
        volumeFactor: Float,
        springStiffness: Float,
        springDamping: Float
    ) {
        self.interactionScale = CGFloat(interactionScale)
        self.stretchFactor = CGFloat(stretchFactor)
        self.resistance = CGFloat(resistance)
        self.volumeFactor = CGFloat(volumeFactor)
        
        // Устанавливаем Apple-style spring параметры
        // springStiffness в settings теперь маппится на response (инверсно)
        // springDamping маппится на dampingRatio
        let response = CGFloat(0.1 + (1.0 - springStiffness) * 0.5) // 0.1-0.6s
        let dampingRatio = CGFloat(springDamping)
        
        bouncySpring = AppleSpringParameters(dampingRatio: dampingRatio, response: response)
    }
    
    // MARK: - Private Methods
    
    /// Обновляет stretch-параметры на основе текущих значений аниматоров
    private func updateStretchFromAnimators() {
        let currentOffset = offsetAnimator.currentValue
        let baseScale = scaleAnimator.currentValue
        
        // Вычисляем effective stretch для squash/stretch эффекта
        let effectiveStretch = CGSize(
            width: currentOffset.width * stretchFactor,
            height: currentOffset.height * stretchFactor
        )
        
        // Вычисляем stretch scale с сохранением объёма
        let stretchScale = StretchMath.computeStretchScale(
            stretchPixels: effectiveStretch,
            viewSize: viewSize,
            stretchFactor: 1.0,  // Уже применили выше
            volumeFactor: volumeFactor
        )
        
        // Комбинируем base scale (от касания) и stretch scale (от drag)
        currentStretchScale = CGSize(
            width: baseScale * stretchScale.width,
            height: baseScale * stretchScale.height
        )
        
        // Offset для смещения центра формы
        currentStretchOffset = effectiveStretch
        
        // Notify
        onStretchUpdate?(currentStretchScale, currentStretchOffset)
    }
}

// MARK: - SIMD Conversion Extension

extension StretchableShapeController {
    
    /// Возвращает текущий stretch scale как SIMD2<Float>
    public var stretchScaleSIMD: SIMD2<Float> {
        return SIMD2<Float>(Float(currentStretchScale.width), Float(currentStretchScale.height))
    }
    
    /// Возвращает текущий stretch offset как SIMD2<Float>
    public var stretchOffsetSIMD: SIMD2<Float> {
        return SIMD2<Float>(Float(currentStretchOffset.width), Float(currentStretchOffset.height))
    }
}
