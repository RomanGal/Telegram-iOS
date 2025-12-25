//
//  iOS26StyleSwitch.swift
//  MetalPlaygroud
//
//  Custom switch with iOS 26 visual style (without glass effects)
//

import UIKit

// MARK: - Delegate Protocol

/// Делегат для получения событий линзы от свитчера
protocol LiquidGlassSwitchDelegate: AnyObject {
    /// Вызывается при обновлении линзы (появление, перемещение, скрытие)
    /// - Parameters:
    ///   - switch: Свитчер, который отправил событие
    ///   - shape: Shape линзы для рендеринга (nil если линза скрыта)
    ///   - visibility: Видимость линзы (0..1)
    func `switch`(_ switch: iOS26StyleSwitch, didUpdateLensShape shape: LiquidGlassShape?, visibility: CGFloat)
}

// MARK: - iOS26StyleSwitch

final class iOS26StyleSwitch: UIControl {
    
    // MARK: - Public Properties
    
    var isOn: Bool = false {
        didSet {
            if isOn != oldValue {
                animateToggle()
                sendActions(for: .valueChanged)
            }
        }
    }
    
    /// On state track color (auto-adapts to dark/light mode)
    var onTintColor: UIColor? = .defaultOnTint {
        didSet { updateTrackColor(animated: false) }
    }
    
    /// Off state track color
    var offTintColor: UIColor = UIColor(red: 197/255, green: 197/255, blue: 198/255, alpha: 1) {
        didSet { updateTrackColor(animated: false) }
    }
    
    /// Thumb color
    var thumbTintColor: UIColor = .white {
        didSet { thumbView.backgroundColor = thumbTintColor }
    }
    
    // MARK: - Lens Properties
    
    /// Делегат для получения событий линзы
    weak var lensDelegate: LiquidGlassSwitchDelegate?
    
    /// Размер линзы (по умолчанию больше thumb для эффекта увеличения)
    var lensSize: CGSize = CGSize(width: 56, height: 40)
    
    /// Corner radius линзы
    var lensCornerRadius: CGFloat = 64
    
    /// Флаг видимости линзы (только для чтения)
    private(set) var isLensVisible: Bool = false
    
    /// Флаг активности long press gesture
    private var isLongPressActive: Bool = false
    
    // MARK: - Size Configuration (iOS 26 style)
    
    private let trackWidth: CGFloat = 64
    private let trackHeight: CGFloat = 28
    private let thumbPadding: CGFloat = 2
    private let thumbWidth: CGFloat = 39
    private let thumbHeight: CGFloat = 24
    
    // MARK: - Private UI Components
    
    private let trackView: UIView = {
        let view = UIView()
        view.clipsToBounds = false//true
        return view
    }()
    
    private let thumbView: UIView = {
        let view = UIView()
        view.backgroundColor = .white
        view.clipsToBounds = false
        return view
    }()
    
    private var longPressGesture: UILongPressGestureRecognizer?
    private var panGesture: UIPanGestureRecognizer?
    
    // MARK: - Animation & Feedback
    
    private var thumbAnimator: AppleSingleSpringAnimator!
    private let feedbackGenerator = UIImpactFeedbackGenerator(style: .medium)
    
    // MARK: - Jelly Animation State
    
    /// Настройки stretch для jelly эффекта
    var stretchSettings: SliderStretchSettings = .default {
        didSet { applyStretchSettings() }
    }
    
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
    
    /// Последний прогресс drag для вычисления velocity
    private var lastDragProgress: CGFloat = 0
    
    /// Время последнего drag события
    private var lastDragTime: CFTimeInterval = 0
    
    /// Вычисленная velocity для jelly эффекта
    private var computedVelocity: CGFloat = 0
    
    /// Применяет stretch settings к контроллеру
    private func applyStretchSettings() {
        stretchController.applySettings(stretchSettings)
    }
    
    // MARK: - Initialization
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        setupUI()
        setupGestures()
        setupAnimator()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
        setupGestures()
        setupAnimator()
    }
    
    // MARK: - Intrinsic Content Size
    
    override var intrinsicContentSize: CGSize {
        CGSize(width: trackWidth, height: trackHeight)
    }
    
    // MARK: - Setup
    
    private func setupUI() {
        // Track
        addSubview(trackView)
        trackView.layer.cornerRadius = trackHeight / 2 // 14px for 28px height
        trackView.backgroundColor = offTintColor
        trackView.alpha = 0.6 // Начальная прозрачность для выключенного состояния
        
        // Thumb
        addSubview(thumbView)
        thumbView.layer.cornerRadius = thumbHeight / 2 // 12px for 24px height
        
        // Thumb shadow
        thumbView.layer.shadowColor = UIColor.black.cgColor
        thumbView.layer.shadowOffset = CGSize(width: 0, height: 3)
        thumbView.layer.shadowRadius = 4
        thumbView.layer.shadowOpacity = 0.15
        
        feedbackGenerator.prepare()
    }
    
    private func setupGestures() {
        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        addGestureRecognizer(tapGesture)
        
        let longPressGesture = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPressGesture.minimumPressDuration = 0.15
        longPressGesture.allowableMovement = 10
        longPressGesture.delegate = self
        self.longPressGesture = longPressGesture
        addGestureRecognizer(longPressGesture)
        
        let panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        panGesture.delegate = self
        self.panGesture = panGesture
        addGestureRecognizer(panGesture)
    }
    
    private func setupAnimator() {
        thumbAnimator = AppleSingleSpringAnimator(springParameters: .bouncy)
        thumbAnimator.completionThreshold = 0.5
        
        thumbAnimator.onUpdate = { [weak self] value in
            guard let self = self else { return }
            self.updateThumbPosition(progress: value)
        }
    }
    
    // MARK: - Layout
    
    override func layoutSubviews() {
        super.layoutSubviews()
        
        // Center track in bounds
        let trackX = (bounds.width - trackWidth) / 2
        let trackY = (bounds.height - trackHeight) / 2
        trackView.frame = CGRect(x: trackX, y: trackY, width: trackWidth, height: trackHeight)
        trackView.layer.cornerRadius = trackHeight / 2
        
        // Thumb size (rectangular: 39x24)
        thumbView.frame.size = CGSize(width: thumbWidth, height: thumbHeight)
        thumbView.layer.cornerRadius = thumbHeight / 2
        
        // Update thumb shadow path for performance (rounded rect for new shape)
        let shadowPath = UIBezierPath(roundedRect: thumbView.bounds, cornerRadius: thumbHeight / 2)
        thumbView.layer.shadowPath = shadowPath.cgPath
        
        // Set initial position without animation
        let progress: CGFloat = isOn ? 1 : 0
        updateThumbPosition(progress: progress)
        thumbAnimator.setValue(progress)
    }
    
    private func updateThumbPosition(progress: CGFloat) {
        let trackX = (bounds.width - trackWidth) / 2
        let trackY = (bounds.height - trackHeight) / 2
        
        let minX = trackX + thumbPadding
        let maxX = trackX + trackWidth - thumbPadding - thumbWidth
        
        let thumbX = minX + (maxX - minX) * progress
        let thumbY = trackY + thumbPadding
        
        thumbView.frame.origin = CGPoint(x: thumbX, y: thumbY)
    }
    
    private func updateTrackColor(animated: Bool) {
        let targetColor = isOn ? (onTintColor ?? .defaultOnTint) : offTintColor
        let targetAlpha: CGFloat = isOn ? 1.0 : 0.6 // Прозрачность когда выключен
        
        if animated {
            UIView.animate(withDuration: 0.25) {
                self.trackView.backgroundColor = targetColor
                self.trackView.alpha = targetAlpha
            }
        } else {
            trackView.backgroundColor = targetColor
            trackView.alpha = targetAlpha
        }
    }
    
    // MARK: - Animation
    
    private func animateToggle() {
        feedbackGenerator.impactOccurred(intensity: 0.7)
        feedbackGenerator.prepare()
        
        // Animate thumb position with spring
        let targetProgress: CGFloat = isOn ? 1 : 0
        thumbAnimator.animateTo(targetProgress, springParameters: .bouncy)
        
        // Animate track color
        updateTrackColor(animated: true)
        
        // Scale animation for thumb (press effect)
        animateThumbPress()
    }
    
    private func animateThumbPress() {
        UIView.animate(
            withDuration: 0.1,
            delay: 0,
            options: [.allowUserInteraction]
        ) {
            self.thumbView.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        } completion: { _ in
            UIView.animate(
                withDuration: 0.3,
                delay: 0,
                usingSpringWithDamping: 0.5,
                initialSpringVelocity: 0.8,
                options: [.allowUserInteraction]
            ) {
                self.thumbView.transform = .identity
            }
        }
    }
    
    // MARK: - Gesture Handlers
    
    @objc private func handleTap() {
        isOn.toggle()
    }
    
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
        let trackX = (bounds.width - trackWidth) / 2
        
        switch gesture.state {
        case .began:
            // Если линза была показана через long press, сбросить флаг
            if isLongPressActive {
                isLongPressActive = false
            }
            
            // Scale thumb slightly when dragging starts
            UIView.animate(withDuration: 0.15) {
                self.thumbView.transform = CGAffineTransform(scaleX: 1.1, y: 1.1)
            }
            
            // Reset velocity tracking
            let currentProgress: CGFloat = isOn ? 1 : 0
            lastDragProgress = currentProgress
            lastDragTime = CACurrentMediaTime()
            computedVelocity = 0
            velocityAnimator.setValue(0)
            
            // Начало взаимодействия для jelly эффекта
            stretchController.handleTouchBegan()
            
            // Show lens
            showLens()
            
        case .changed:
            // Calculate progress based on location
            let minX = trackX + thumbPadding + thumbWidth / 2
            let maxX = trackX + trackWidth - thumbPadding - thumbWidth / 2
            let clampedX = min(max(location.x, minX), maxX)
            let progress = (clampedX - minX) / (maxX - minX)
            
            // Update position with spring lag (thumb follows finger with delay)
            let laggySpring = AppleSpringParameters(dampingRatio: 1.0, response: 0.12)
            thumbAnimator.animateTo(progress, springParameters: laggySpring)
            
            // Compute velocity for jelly effect
            let currentTime = CACurrentMediaTime()
            let dt = currentTime - lastDragTime
            if dt > 0.001 {
                computedVelocity = (progress - lastDragProgress) / CGFloat(dt)
            }
            lastDragProgress = progress
            lastDragTime = currentTime
            
            // Update jelly effect based on velocity
            let jellyOffset = CGSize(width: computedVelocity * 15, height: 0)
            stretchController.handleDrag(translation: jellyOffset)
            
            // Animate velocity for smooth jelly
            velocityAnimator.animateTo(computedVelocity)
            
            // Update track color based on progress
            let onTint = onTintColor ?? .defaultOnTint
            let blendedColor = blendColors(offTintColor, onTint, progress: progress)
            trackView.backgroundColor = blendedColor
            
            // Update track alpha based on progress (0.6 when off, 1.0 when on)
            trackView.alpha = 0.6 + (progress * 0.4)
            
            // Update lens position
            notifyLensUpdate()
            
        case .ended, .cancelled:
            // Determine final state based on position
            let midX = trackX + trackWidth / 2
            let newState = location.x > midX
            
            // Reset thumb scale
            UIView.animate(withDuration: 0.15) {
                self.thumbView.transform = .identity
            }
            
            // Release jelly
            stretchController.handleTouchEnded()
            velocityAnimator.animateTo(0)
            
            // Hide lens
            hideLens()
            
            // If state changed, trigger toggle
            if newState != isOn {
                isOn = newState
            } else {
                // Snap back to current state
                let targetProgress: CGFloat = isOn ? 1 : 0
                thumbAnimator.animateTo(targetProgress, springParameters: .snappy)
                updateTrackColor(animated: true)
            }
            
        default:
            break
        }
    }
    
    // MARK: - Helpers
    
    private func blendColors(_ color1: UIColor, _ color2: UIColor, progress: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        
        color1.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        color2.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        
        let r = r1 + (r2 - r1) * progress
        let g = g1 + (g2 - g1) * progress
        let b = b1 + (b2 - b1) * progress
        let a = a1 + (a2 - a1) * progress
        
        return UIColor(red: r, green: g, blue: b, alpha: a)
    }
    
    // MARK: - Trait Collection
    
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        
        // Update colors when appearance changes
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            updateTrackColor(animated: false)
        }
    }
    
    // MARK: - Public Methods
    
    /// Sets the switch state without animation
    func setOn(_ on: Bool, animated: Bool) {
        guard on != isOn else { return }
        
        if animated {
            isOn = on
        } else {
            // Bypass the didSet animation
            let oldValue = isOn
            isOn = on
            
            // If didSet triggered animation, reset immediately
            if oldValue != on {
                thumbAnimator.stopAnimation()
                let progress: CGFloat = on ? 1 : 0
                thumbAnimator.setValue(progress)
                updateThumbPosition(progress: progress)
                updateTrackColor(animated: false)
            }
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
            delegate.switch(self, didUpdateLensShape: shape, visibility: appearanceProgress)
        } else {
            delegate.switch(self, didUpdateLensShape: nil, visibility: 0.0)
        }
    }
    
    // MARK: - Jelly Effect
    
    /// Строит jelly scale на основе velocity (squash & stretch)
    /// Деформация зависит от направления движения:
    /// - Вправо (velocity > 0, ON): горизонтальный эллипс (stretchX, squashY)
    /// - Влево (velocity < 0, OFF): вертикальный эллипс (squashX, stretchY)
    private func buildJellyScale(velocity: CGFloat, maxDistortion: CGFloat = 1.0, velocityScale: CGFloat = 16) -> CGSize {
        let speed = abs(velocity)
        guard speed > 0 else { return CGSize(width: 1, height: 1) }
        
        let distortionFactor = min(speed / velocityScale, 1.0) * maxDistortion
        
        guard distortionFactor > 0 else { return CGSize(width: 1, height: 1) }
        
        if velocity > 0 {
            // Движение вправо (ON): горизонтальный эллипс
            // Растягиваем по горизонтали, сжимаем по вертикали
            let stretchX = 1.0 + (distortionFactor * 0.18)
            let squashY = 1.0 - (distortionFactor * 0.55)
            return CGSize(width: stretchX, height: squashY)
        } else {
            // Движение влево (OFF): вертикальный эллипс
            // Сжимаем по горизонтали, растягиваем по вертикали
            let squashX = 1.0 - (distortionFactor * 0.18)
            let stretchY = 1.0 + (distortionFactor * 0.55)
            return CGSize(width: squashX, height: stretchY)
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
    
    /// Скрывает или показывает thumb (для snapshot при создании линзы)
    func setThumbHidden(_ hidden: Bool) {
        thumbView.isHidden = hidden
    }
}

// MARK: - UIGestureRecognizerDelegate

extension iOS26StyleSwitch: UIGestureRecognizerDelegate {
    
    /// Позволяем жестам работать одновременно (long press + pan)
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // Разрешаем одновременную работу LongPress и Pan
        let isLongPress = gestureRecognizer == longPressGesture
        let isPan = gestureRecognizer == panGesture
        let otherIsLongPress = otherGestureRecognizer == longPressGesture
        let otherIsPan = otherGestureRecognizer == panGesture
        
        return (isLongPress && otherIsPan) || (isPan && otherIsLongPress)
    }
}

// MARK: - UIColor
fileprivate extension UIColor {
    
    static let defaultOnTint = UIColor { traitCollection in
        return traitCollection.userInterfaceStyle == .dark
            ? UIColor(red: 0x30/255, green: 0xD1/255, blue: 0x58/255, alpha: 1) // #30D158
            : UIColor(red: 0x34/255, green: 0xC7/255, blue: 0x59/255, alpha: 1) // #34C759
    }
    
}
