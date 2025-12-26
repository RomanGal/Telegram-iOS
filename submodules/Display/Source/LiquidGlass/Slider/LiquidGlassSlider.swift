//
//  LiquidGlassSlider.swift
//  MetalPlaygroud
//
//  Custom slider with iOS 26 visual style
//  Supports lens overlay effect similar to LiquidGlassTabBar
//

import UIKit

// MARK: - Delegate Protocol

/// Делегат для получения событий линзы от слайдера
protocol LiquidGlassSliderDelegate: AnyObject {
    /// Вызывается при обновлении линзы (появление, перемещение, скрытие)
    /// - Parameters:
    ///   - slider: Слайдер, который отправил событие
    ///   - shape: Shape линзы для рендеринга (nil если линза скрыта)
    ///   - visibility: Видимость линзы (0..1)
    func slider(_ slider: LiquidGlassSlider, didUpdateLensShape shape: LiquidGlassShape?, visibility: CGFloat)
}

// MARK: - LiquidGlassSlider

final class LiquidGlassSlider: UIControl {
    
    // MARK: - Public Properties
    
    var value: Float = 0.5 {
        didSet {
            value = min(max(value, minimumValue), maximumValue)
            updateThumbPosition()
            sendActions(for: .valueChanged)
        }
    }
    
    var minimumValue: Float = 0
    var maximumValue: Float = 1
    
    var trackHeight: CGFloat = 6 {
        didSet { setNeedsLayout() }
    }
    
    var thumbWidth: CGFloat = 38 {
        didSet { setNeedsLayout() }
    }
    
    var thumbHeight: CGFloat = 24 {
        didSet { setNeedsLayout() }
    }
    
    var fillColor: UIColor = UIColor(red: 0, green: 0x88/255, blue: 1, alpha: 1) { // #08f
        didSet { fillView.backgroundColor = fillColor }
    }
    
    var trackColor: UIColor = UIColor(red: 120/255, green: 120/255, blue: 120/255, alpha: 0.2) {
        didSet { trackView.backgroundColor = trackColor }
    }
    
    // MARK: - Lens Properties
    
    /// Делегат для получения событий линзы
    weak var lensDelegate: LiquidGlassSliderDelegate?
    
    /// Размер линзы (по умолчанию больше thumb для эффекта увеличения)
    var lensSize: CGSize = CGSize(width: 56, height: 40)
    
    /// Corner radius линзы
    var lensCornerRadius: CGFloat = 64
    
    /// Флаг видимости линзы (только для чтения)
    private(set) var isLensVisible: Bool = false
    
    /// Настройки stretch для jelly эффекта
    var stretchSettings: SliderStretchSettings = .default {
        didSet {
            applyStretchSettings()
        }
    }
    
    /// Применяет stretch settings к контроллеру
    private func applyStretchSettings() {
        stretchController.applySettings(stretchSettings)
    }
    
    // MARK: - Stretch Animation State
    
    /// Stretch controller для jelly эффекта
    private lazy var stretchController: StretchableShapeController = {
        let controller = StretchableShapeController()
        controller.applySettings(stretchSettings)
        controller.interactionScale = 1.0 // Без увеличения при tap
        controller.onStretchUpdate = { [weak self] _, _ in
            self?.notifyLensUpdate()
        }
        return controller
    }()
    
    /// Velocity animator для jelly эффекта (сглаживает velocity)
    private lazy var velocityAnimator: AppleSingleSpringAnimator = {
        let animator = AppleSingleSpringAnimator(springParameters: .init(dampingRatio: 0.5, response: 0.5))
        animator.onUpdate = { [weak self] _ in
            self?.notifyLensUpdate()
        }
        return animator
    }()
    
    /// Animator для плавного появления/исчезновения линзы
    private lazy var appearanceAnimator: AppleEasingAnimator = {
        let animator = AppleEasingAnimator(initialValue: 0)
        animator.onUpdate = { [weak self] _ in
            self?.notifyLensUpdate()
        }
        return animator
    }()
    
    /// Текущий прогресс анимации появления (0 = thumb, 1 = lens)
    private var appearanceProgress: CGFloat { appearanceAnimator.currentValue }
    
    /// Последняя нормализованная позиция для вычисления velocity
    private var lastDragNormalizedX: CGFloat = 0
    
    /// Время последнего drag события
    private var lastDragTime: CFTimeInterval = 0
    
    /// Вычисленная velocity для jelly эффекта
    private var computedVelocity: CGFloat = 0
    
    // MARK: - Private Gesture State
    
    /// Long press gesture для показа линзы при долгом нажатии
    private var longPressGesture: UILongPressGestureRecognizer!
    
    /// Флаг активности long press жеста
    private var isLongPressActive: Bool = false
    
    // MARK: - Private UI Components
    
    /// Track background
    private let trackView: UIView = {
        let view = UIView()
        view.backgroundColor = UIColor(red: 120/255, green: 120/255, blue: 120/255, alpha: 0.2)
        view.clipsToBounds = true
        return view
    }()
    
    /// Fill view showing progress
    private let fillView: UIView = {
        let view = UIView()
        view.backgroundColor = UIColor(red: 0, green: 0x88/255, blue: 1, alpha: 1) // #08f
        view.clipsToBounds = true
        return view
    }()
    
    /// Thumb (rounded rectangle)
    private let thumbView: UIView = {
        let view = UIView()
        view.backgroundColor = .white
        view.clipsToBounds = false
        return view
    }()
    
    // MARK: - Gesture & Feedback
    
    private var panGesture: UIPanGestureRecognizer!
    private var tapGesture: UITapGestureRecognizer!
    private let feedbackGenerator = UIImpactFeedbackGenerator(style: .light)
    
    /// Track if we've triggered boundary feedback
    private var didReachMinBoundary = false
    private var didReachMaxBoundary = false
    
    // MARK: - Initialization
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        setupUI()
        setupGestures()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
        setupGestures()
    }
    
    // MARK: - Setup
    
    private func setupUI() {
        // Track
        addSubview(trackView)
        
        // Fill
        trackView.addSubview(fillView)
        
        // Thumb
        addSubview(thumbView)
        
        // Thumb shadow (combined effect from two shadows)
        thumbView.layer.shadowColor = UIColor.black.cgColor
        thumbView.layer.shadowOffset = CGSize(width: 0, height: 3)
        thumbView.layer.shadowRadius = 8
        thumbView.layer.shadowOpacity = 0.15
        
        feedbackGenerator.prepare()
    }
    
    private func setupGestures() {
        longPressGesture = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPressGesture.minimumPressDuration = 0.15
        longPressGesture.allowableMovement = 10
        longPressGesture.delegate = self
        addGestureRecognizer(longPressGesture)
        
        panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        panGesture.delegate = self
        addGestureRecognizer(panGesture)
        
        tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        addGestureRecognizer(tapGesture)
    }
    
    // MARK: - Layout
    
    override func layoutSubviews() {
        super.layoutSubviews()
        
        let trackY = (bounds.height - trackHeight) / 2
        let trackFrame = CGRect(x: thumbWidth / 2, y: trackY, width: bounds.width - thumbWidth, height: trackHeight)
        
        // Track layout
        trackView.frame = trackFrame
        trackView.layer.cornerRadius = trackHeight / 2 // 3px for 6px height
        
        // Fill layout
        updateFillFrame()
        fillView.layer.cornerRadius = trackHeight / 2
        
        // Thumb layout (rounded rectangle 38x24)
        let thumbCornerRadius = thumbHeight / 2 // 12px for 24px height
        thumbView.layer.cornerRadius = thumbCornerRadius
        thumbView.frame.size = CGSize(width: thumbWidth, height: thumbHeight)
        
        // Update thumb shadow path for performance
        let thumbShadowPath = UIBezierPath(roundedRect: thumbView.bounds, cornerRadius: thumbCornerRadius)
        thumbView.layer.shadowPath = thumbShadowPath.cgPath
        
        // Update stretch controller view size
        stretchController.viewSize = lensSize
        
        updateThumbPosition()
    }
    
    private func updateFillFrame() {
        let progress = CGFloat((value - minimumValue) / (maximumValue - minimumValue))
        let fillWidth = (bounds.width - thumbWidth) * progress
        fillView.frame = CGRect(x: 0, y: 0, width: fillWidth, height: trackHeight)
    }
    
    private func updateThumbPosition() {
        let trackWidth = bounds.width - thumbWidth
        let progress = CGFloat((value - minimumValue) / (maximumValue - minimumValue))
        let thumbX = thumbWidth / 2 + trackWidth * progress - thumbWidth / 2
        let thumbY = (bounds.height - thumbHeight) / 2
        
        thumbView.frame.origin = CGPoint(x: thumbX, y: thumbY)
        updateFillFrame()
    }
    
    // MARK: - Gesture Handlers
    
    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            isLongPressActive = true
            showLens()
        case .ended, .cancelled, .failed:
            // Скрываем линзу только если pan gesture не активен
            if isLongPressActive {
                isLongPressActive = false
                // Если линза все еще видна (не была перехвачена pan gesture), скрываем её
                if isLensVisible {
                    hideLens()
                }
            }
        default:
            break
        }
    }
    
    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let location = gesture.location(in: self)
        
        switch gesture.state {
        case .began:
            // Если long press был активен, сбрасываем его флаг
            if isLongPressActive {
                isLongPressActive = false
            }
            
            animateThumbScale(pressed: true)
            feedbackGenerator.prepare()
            didReachMinBoundary = false
            didReachMaxBoundary = false
            
            // Reset velocity tracking
            lastDragNormalizedX = getNormalizedValue()
            lastDragTime = CACurrentMediaTime()
            computedVelocity = 0
            velocityAnimator.setValue(0)
            
            // Начало взаимодействия для jelly эффекта
            stretchController.handleTouchBegan()
            
            // Show lens
            showLens()
            
        case .changed:
            updateValueFromLocation(location)
            
            // Compute velocity for jelly effect (normalized coordinates)
            let currentNormalizedX = getNormalizedValue()
            let currentTime = CACurrentMediaTime()
            let dt = currentTime - lastDragTime
            
            if dt > 0.001 {
                computedVelocity = (currentNormalizedX - lastDragNormalizedX) / CGFloat(dt)
            }
            lastDragNormalizedX = currentNormalizedX
            lastDragTime = currentTime
            
            // Update jelly effect based on velocity
            // Multiplier 15 for more pronounced jelly effect (same as TabBarIndicator)
            let jellyOffset = CGSize(width: computedVelocity * 15, height: 0)
            stretchController.handleDrag(translation: jellyOffset)
            
            // Animate velocity for smooth jelly
            velocityAnimator.animateTo(computedVelocity)
            
            // Update lens position
            notifyLensUpdate()
            
        case .ended, .cancelled:
            animateThumbScale(pressed: false)
            
            // Release jelly
            stretchController.handleTouchEnded()
            velocityAnimator.animateTo(0)
            
            // Hide lens
            hideLens()
            
        default:
            break
        }
    }
    
    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        let location = gesture.location(in: self)
        
        animateThumbScale(pressed: true)
        
        UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.7, initialSpringVelocity: 0.5) {
            self.updateValueFromLocation(location)
            self.layoutIfNeeded()
        } completion: { _ in
            self.animateThumbScale(pressed: false)
        }
        
        feedbackGenerator.impactOccurred(intensity: 0.5)
    }
    
    private func updateValueFromLocation(_ location: CGPoint) {
        let trackWidth = bounds.width - thumbWidth
        let clampedX = min(max(location.x - thumbWidth / 2, 0), trackWidth)
        let progress = Float(clampedX / trackWidth)
        let newValue = minimumValue + progress * (maximumValue - minimumValue)
        
        // Check boundaries for haptic feedback
        if newValue <= minimumValue && !didReachMinBoundary {
            didReachMinBoundary = true
            feedbackGenerator.impactOccurred(intensity: 0.7)
        } else if newValue > minimumValue {
            didReachMinBoundary = false
        }
        
        if newValue >= maximumValue && !didReachMaxBoundary {
            didReachMaxBoundary = true
            feedbackGenerator.impactOccurred(intensity: 0.7)
        } else if newValue < maximumValue {
            didReachMaxBoundary = false
        }
        
        value = newValue
    }
    
    // MARK: - Animations
    
    private func animateThumbScale(pressed: Bool) {
        let scale: CGFloat = pressed ? 1.1 : 1.0
        
        UIView.animate(
            withDuration: 0.3,
            delay: 0,
            usingSpringWithDamping: 0.7,
            initialSpringVelocity: 0.8,
            options: [.allowUserInteraction]
        ) {
            self.thumbView.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
    }
    
    // MARK: - Value Normalization
    
    private func getNormalizedValue() -> CGFloat {
        let progress = CGFloat((value - minimumValue) / (maximumValue - minimumValue))
        return (progress * 2) - 1  // Нормализация к -1...1
    }
    
    // MARK: - Jelly Effect
    
    /// Строит jelly scale на основе velocity (squash & stretch)
    /// Деформация зависит от направления движения:
    /// - Вправо (velocity > 0): горизонтальный эллипс (stretchX, squashY)
    /// - Влево (velocity < 0): вертикальный эллипс (squashX, stretchY)
    private func buildJellyScale(velocity: CGFloat, maxDistortion: CGFloat = 1.0, velocityScale: CGFloat = 16) -> CGSize {
        let speed = abs(velocity)
        guard speed > 0 else { return CGSize(width: 1, height: 1) }
        
        let distortionFactor = min(speed / velocityScale, 1.0) * maxDistortion
        
        guard distortionFactor > 0 else { return CGSize(width: 1, height: 1) }
        
        if velocity > 0 {
            // Движение вправо: горизонтальный эллипс
            // Растягиваем по горизонтали, сжимаем по вертикали
            let stretchX = 1.0 + (distortionFactor * 0.18)
            let squashY = 1.0 - (distortionFactor * 0.55)
            return CGSize(width: stretchX, height: squashY)
        } else {
            // Движение влево: вертикальный эллипс
            // Сжимаем по горизонтали, растягиваем по вертикали
            let squashX = 1.0 - (distortionFactor * 0.18)
            let stretchY = 1.0 + (distortionFactor * 0.55)
            return CGSize(width: squashX, height: stretchY)
        }
    }
    
    // MARK: - Hit Testing
    
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // Expand hit area for easier interaction
        let expandedBounds = bounds.insetBy(dx: -10, dy: -10)
        return expandedBounds.contains(point)
    }
    
    // MARK: - Lens Management
    
    /// Показывает линзу с анимацией
    private func showLens() {
        isLensVisible = true
        thumbView.alpha = 0 // Скрываем thumb под линзой
        // Анимация появления: размер thumb → lens, цвет белый → glass
        appearanceAnimator.animateTo(1.0, duration: 0.1, timing: .easeOut)
    }
    
    /// Скрывает линзу с анимацией
    private func hideLens() {
        isLensVisible = false
        // Анимация исчезновения: размер lens → thumb, цвет glass → белый
        appearanceAnimator.onComplete = { [weak self] in
            // Показать thumb после завершения анимации
            UIView.animate(withDuration: 0.1) {
                self?.thumbView.alpha = 1
            }
        }
        appearanceAnimator.animateTo(0.0, duration: 0.1, timing: .easeIn)
    }
    
    /// Уведомляет делегата об изменении линзы
    private func notifyLensUpdate() {
        guard let delegate = lensDelegate else { return }
        
        // Всегда передаём shape во время анимации (appearanceProgress > 0)
        if appearanceProgress > 0, let superview = superview {
            let shape = generateLensShape(in: superview, scale: Float(UIScreen.main.scale))
            delegate.slider(self, didUpdateLensShape: shape, visibility: appearanceProgress)
        } else {
            delegate.slider(self, didUpdateLensShape: nil, visibility: 0.0)
        }
    }
    
    // MARK: - Shape Generation
    
    /// Генерирует LiquidGlassShape для линзы в позиции thumb
    /// - Parameters:
    ///   - targetView: View для преобразования координат
    ///   - scale: Масштаб экрана (contentScaleFactor)
    /// - Returns: Shape для рендеринга линзы
    func generateLensShape(in targetView: UIView, scale: Float) -> LiquidGlassShape {
        // Позиция thumb в координатах targetView
        let thumbCenter = thumbView.center
        let centerInTarget = convert(thumbCenter, to: targetView)
        
        // Apply jelly transform to stretch
        let jellyScale = buildJellyScale(velocity: velocityAnimator.currentValue)
        let combinedScale = CGSize(
            width: stretchController.currentStretchScale.width * jellyScale.width,
            height: stretchController.currentStretchScale.height * jellyScale.height
        )
        
        // Интерполяция размера: thumb → lens на основе appearanceProgress
        let progress = appearanceProgress
        let interpolatedSize = CGSize(
            width: thumbWidth + (lensSize.width - thumbWidth) * progress,
            height: thumbHeight + (lensSize.height - thumbHeight) * progress
        )
        
        // Интерполяция cornerRadius: thumb → lens
        let thumbCornerRadius = thumbHeight / 2
        let interpolatedCornerRadius = thumbCornerRadius + (lensCornerRadius - thumbCornerRadius) * progress
        
        return LiquidGlassShape(
            type: .squircle,
            center: SIMD2<Float>(
                Float(centerInTarget.x) * scale,
                Float(centerInTarget.y) * scale
            ),
            size: SIMD2<Float>(
                Float(interpolatedSize.width) * scale,
                Float(interpolatedSize.height) * scale
            ),
            cornerRadius: Float(interpolatedCornerRadius) * scale,
            stretchScale: SIMD2<Float>(Float(combinedScale.width), Float(combinedScale.height)),
            stretchOffset: SIMD2<Float>(
                Float(stretchController.currentStretchOffset.width) * scale,
                Float(stretchController.currentStretchOffset.height) * scale
            ),
            layer: .overlay
        )
    }
    
    /// Возвращает фрейм thumb в координатах указанного view
    func getThumbFrame(in targetView: UIView) -> CGRect {
        return thumbView.convert(thumbView.bounds, to: targetView)
    }
    
    /// Скрывает или показывает thumb (для snapshot при создании линзы)
    func setThumbHidden(_ hidden: Bool) {
        thumbView.isHidden = hidden
    }
}

// MARK: - UIGestureRecognizerDelegate

extension LiquidGlassSlider: UIGestureRecognizerDelegate {
    
    /// Позволяем жестам работать одновременно (long press + pan)
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // Разрешаем одновременную работу LongPress и Pan
        let isLongPress = gestureRecognizer is UILongPressGestureRecognizer
        let isPan = gestureRecognizer is UIPanGestureRecognizer
        let otherIsLongPress = otherGestureRecognizer is UILongPressGestureRecognizer
        let otherIsPan = otherGestureRecognizer is UIPanGestureRecognizer
        
        return (isLongPress && otherIsPan) || (isPan && otherIsLongPress)
    }
}
