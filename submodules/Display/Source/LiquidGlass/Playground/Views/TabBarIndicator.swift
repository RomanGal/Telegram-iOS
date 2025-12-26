//
//  TabBarIndicator.swift
//  MetalPlaygroud
//
//  Draggable линза-индикатор для liquid glass таб-бара.
//  Поддерживает rubber band эффект, velocity snapping и jelly transform.
//  Порт из Flutter LiquidGlassBottomBar._TabIndicator
//

#if canImport(UIKit)
import UIKit
#else
import Foundation
import CoreGraphics
// NOTE: This file is designed for iOS (UIKit). In environments where UIKit is unavailable
// (e.g. some linters running on macOS), we provide minimal stubs so the file typechecks.
#endif

#if canImport(UIKit)

/// Делегат для получения обновлений индикатора таб-бара
protocol TabBarIndicatorDelegate: AnyObject {
    /// Вызывается при изменении выбранного таба
    func indicatorDidSelectTab(at index: Int)
    
    /// Вызывается при обновлении позиции/stretch индикатора
    /// - Parameters:
    ///   - position: Нормализованная позиция (0..1)
    ///   - velocity: Текущая velocity для jelly эффекта
    ///   - stretchScale: Масштаб для SDF
    ///   - stretchOffset: Смещение для SDF
    ///   - visibility: Видимость линзы (0..1) для анимации появления
    func indicatorDidUpdate(
        position: CGFloat,
        velocity: CGFloat,
        stretchScale: CGSize,
        stretchOffset: CGSize,
        visibility: CGFloat
    )
}

/// Контроллер draggable линзы-индикатора для таб-бара
/// Управляет жестами, анимациями и вычисляет параметры для SDF рендеринга
final class TabBarIndicator {
    
    // MARK: - Configuration
    
    /// Количество табов
    var tabCount: Int = 3 {
        didSet {
            if tabCount != oldValue {
                clampAndUpdatePosition()
            }
        }
    }
    
    /// Текущий выбранный таб
    private(set) var selectedIndex: Int = 0
    
    /// Настройки stretch для jelly эффекта
    var stretchSettings: TabBarIndicatorStretchSettings = .default {
        didSet {
            stretchController.applySettings(stretchSettings)
        }
    }
    
    /// Видимость индикатора (для анимации появления/скрытия)
    var isVisible: Bool = true
    
    // MARK: - Delegate
    
    weak var delegate: TabBarIndicatorDelegate?
    
    // MARK: - State
    
    /// Нормализованная позиция индикатора по X (-1..1)
    /// -1 = первый таб, 1 = последний таб
    private(set) var xAlign: CGFloat = -1.0
    
    /// Флаг активного касания
    private(set) var isDown: Bool = false
    
    /// Флаг активного перетаскивания
    private(set) var isDragging: Bool = false
    
    /// Ширина контейнера таб-бара (для вычислений)
    var containerWidth: CGFloat = 300
    
    // MARK: - Animation
    
    /// Spring animator для позиции
    private lazy var positionAnimator: AppleSingleSpringAnimator = {
        let animator = AppleSingleSpringAnimator(springParameters: .bouncy)
        animator.onUpdate = { [weak self] value in
            self?.handlePositionUpdate(value)
        }
        return animator
    }()
    
    /// Stretch controller для jelly эффекта
    private lazy var stretchController: StretchableShapeController = {
        let controller = StretchableShapeController()
        controller.applySettings(stretchSettings)
        controller.interactionScale = 1.0 // Без увеличения при tap
        controller.onStretchUpdate = { [weak self] scale, offset in
            self?.handleStretchUpdate(scale: scale, offset: offset)
        }
        return controller
    }()
    
    /// Velocity animator для jelly эффекта (следит за velocity позиции)
    private lazy var velocityAnimator: AppleSingleSpringAnimator = {
        let animator = AppleSingleSpringAnimator(springParameters: .init(dampingRatio: 0.5, response: 0.5))
        animator.onUpdate = { [weak self] _ in
            self?.notifyDelegate()
        }
        return animator
    }()
    
    /// Visibility animator для анимации появления/скрытия линзы (non-spring easing)
    private lazy var visibilityAnimator: AppleEasingAnimator = {
        let animator = AppleEasingAnimator(initialValue: 0)
        animator.onUpdate = { [weak self] _ in
            self?.notifyDelegate()
        }
        return animator
    }()
    
    /// Текущая visibility линзы (0..1)
    /// Линза видна при drag или когда далеко от target таба
    private(set) var currentVisibility: CGFloat = 0
    
    /// Текущая velocity для jelly transform
    private var currentVelocity: CGFloat = 0
    
    // MARK: - Private State
    
    private var lastDragPosition: CGFloat = 0
    private var lastDragTime: CFTimeInterval = 0
    private var computedVelocity: CGFloat = 0
    
    // MARK: - Initialization
    
    init(tabCount: Int = 3, selectedIndex: Int = 0) {
        self.tabCount = tabCount
        self.selectedIndex = selectedIndex
        self.xAlign = computeXAlignmentForTab(selectedIndex)
        positionAnimator.setValue(xAlign)
    }
    
    // MARK: - Public Methods
    
    /// Устанавливает выбранный таб с анимацией
    func selectTab(at index: Int, animated: Bool = true) {
        guard index >= 0 && index < tabCount else { return }
        selectedIndex = index
        
        let targetAlign = computeXAlignmentForTab(index)
        
        if animated {
            positionAnimator.springParameters = .bouncy
            positionAnimator.animateTo(targetAlign)
        } else {
            positionAnimator.setValue(targetAlign)
            xAlign = targetAlign
            notifyDelegate()
        }
    }
    
    /// Обновляет размер view для stretch controller
    func updateViewSize(_ size: CGSize) {
        stretchController.viewSize = size
    }
    
    // MARK: - Gesture Handling
    private var lastLongPressIndex: Int?

    /// Long press began: show lens and animate it toward the tab under finger.
    /// Важно: не меняем selectedIndex — это только визуальный режим.
    func handleLongPressBegan(pressedIndex: Int) {
        isDown = true
        isDragging = false
        lastLongPressIndex = pressedIndex

        // Reset jelly to a stable state for long press
        velocityAnimator.setValue(0)
        stretchController.reset(animated: false)

        // Animate lens position toward pressed tab
        let targetAlign = computeXAlignmentForTab(pressedIndex)
        positionAnimator.springParameters = .interactive
        positionAnimator.animateTo(targetAlign)

        updateVisibility()
        notifyDelegate()
    }

    /// Long press moved: update target tab under finger (hover-like).
    func handleLongPressChanged(pressedIndex: Int) {
        guard isDown else { return }
        guard pressedIndex != lastLongPressIndex else { return }
        lastLongPressIndex = pressedIndex

        let targetAlign = computeXAlignmentForTab(pressedIndex)
        positionAnimator.springParameters = .interactive
        positionAnimator.animateTo(targetAlign)

        updateVisibility()
        notifyDelegate()
    }

    /// Long press ended: hide lens only if drag isn't active.
    func handleLongPressEnded() {
        guard !isDragging else { return }
        isDown = false
        lastLongPressIndex = nil
        updateVisibility()
        notifyDelegate()
    }
    
    /// Обрабатывает начало касания
    func handleDragDown(at localPosition: CGPoint, in viewBounds: CGRect) {
        isDown = true
        
        let alignment = getAlignmentFromPosition(localPosition, in: viewBounds)
        xAlign = alignment
        positionAnimator.springParameters = .interactive
        positionAnimator.animateTo(alignment)
        
        // Reset velocity tracking
        lastDragPosition = alignment
        lastDragTime = CACurrentMediaTime()
        computedVelocity = 0
        
        // Show lens on drag start
        updateVisibility()
        notifyDelegate()
    }
    
    /// Обрабатывает обновление drag
    func handleDragUpdate(at localPosition: CGPoint, velocity: CGPoint, in viewBounds: CGRect) {
        isDragging = true
        
        let alignment = getAlignmentFromPosition(localPosition, in: viewBounds)
        xAlign = alignment
        positionAnimator.springParameters = .interactive
        positionAnimator.animateTo(alignment)
        
        // Compute velocity for jelly effect
        let currentTime = CACurrentMediaTime()
        let dt = currentTime - lastDragTime
        if dt > 0.001 {
            computedVelocity = (alignment - lastDragPosition) / CGFloat(dt)
        }
        lastDragPosition = alignment
        lastDragTime = currentTime
        
        // Update jelly effect based on velocity (увеличенный множитель для более желейного эффекта)
        let jellyOffset = CGSize(width: computedVelocity * 15, height: 0)
        stretchController.handleDrag(translation: jellyOffset)
        
        // Animate velocity for smooth jelly
        velocityAnimator.animateTo(computedVelocity)
        
        notifyDelegate()
    }
    
    /// Обрабатывает окончание drag
    func handleDragEnd(velocity: CGPoint) {
        isDragging = false
        isDown = false
        
        // Compute target tab based on position and velocity
        let currentRelativeX = (xAlign + 1) / 2 // Convert from -1:1 to 0:1
        let tabWidth = 1.0 / CGFloat(tabCount)
        
        // Velocity in relative units
        let indicatorWidth = 1.0 / CGFloat(tabCount)
        let draggableRange = 1.0 - indicatorWidth
        let velocityX = (velocity.x / containerWidth) / draggableRange
        
        var targetTabIndex: Int
        
        // Handle overdrag scenarios
        if currentRelativeX < 0 {
            targetTabIndex = 0
        } else if currentRelativeX > 1 {
            targetTabIndex = tabCount - 1
        } else {
            // Consider velocity
            let velocityThreshold: CGFloat = 0.5
            if abs(velocityX) > velocityThreshold {
                // Project where we would end up
                let projectedX = (currentRelativeX + velocityX * 0.3).clamped(to: 0...1)
                targetTabIndex = Int((projectedX / tabWidth).rounded()).clamped(to: 0...(tabCount - 1))
                
                // Ensure we move at least one tab if velocity is strong
                let currentTabIndex = Int((currentRelativeX / tabWidth).rounded()).clamped(to: 0...(tabCount - 1))
                if velocityX > velocityThreshold && targetTabIndex <= currentTabIndex && currentTabIndex < tabCount - 1 {
                    targetTabIndex = currentTabIndex + 1
                } else if velocityX < -velocityThreshold && targetTabIndex >= currentTabIndex && currentTabIndex > 0 {
                    targetTabIndex = currentTabIndex - 1
                }
            } else {
                // Snap to nearest tab
                targetTabIndex = Int((currentRelativeX / tabWidth).rounded()).clamped(to: 0...(tabCount - 1))
            }
        }
        
        // Animate to target
        let targetAlign = computeXAlignmentForTab(targetTabIndex)
        xAlign = targetAlign
        positionAnimator.springParameters = .bouncy
        positionAnimator.animateTo(targetAlign)
        
        // Release jelly
        stretchController.handleTouchEnded()
        velocityAnimator.animateTo(0)
        
        // Notify delegate if tab changed
        if targetTabIndex != selectedIndex {
            selectedIndex = targetTabIndex
            delegate?.indicatorDidSelectTab(at: targetTabIndex)
        }
        
        // Hide lens after snap
        updateVisibility()
        notifyDelegate()
    }
    
    /// Обрабатывает отмену drag
    func handleDragCancel() {
        isDragging = false
        isDown = false
        
        // Return to selected tab
        let targetAlign = computeXAlignmentForTab(selectedIndex)
        positionAnimator.springParameters = .bouncy
        positionAnimator.animateTo(targetAlign)
        
        stretchController.handleTouchEnded()
        velocityAnimator.animateTo(0)
        
        // Hide lens
        updateVisibility()
        notifyDelegate()
    }
    
    // MARK: - Position Calculations
    
    /// Вычисляет X alignment для таба
    func computeXAlignmentForTab(_ tabIndex: Int) -> CGFloat {
        guard tabCount > 1 else { return 0 }
        let relativeTabIndex = CGFloat(tabIndex) / CGFloat(tabCount - 1)
        return (relativeTabIndex * 2) - 1 // -1 to 1
    }
    
    /// Конвертирует позицию касания в alignment (-1..1)
    private func getAlignmentFromPosition(_ localPosition: CGPoint, in viewBounds: CGRect) -> CGFloat {
        // Calculate effective draggable range
        let indicatorWidth = 1.0 / CGFloat(tabCount)
        let draggableRange = 1.0 - indicatorWidth
        let padding = indicatorWidth / 2
        
        // Map drag position to draggable range
        let width = max(viewBounds.width, 0.000_001)
        let rawRelativeX = (localPosition.x / width).clamped(to: 0...1)
        let normalizedX = (rawRelativeX - padding) / draggableRange
        
        // Apply rubber band resistance for overdrag
        let adjustedRelativeX = applyRubberBandResistance(normalizedX)
        return (adjustedRelativeX * 2) - 1 // Convert to -1:1 range
    }
    
    /// Применяет rubber band сопротивление при overdrag
    private func applyRubberBandResistance(_ value: CGFloat) -> CGFloat {
        let resistance: CGFloat = 0.4 // Lower = more resistance
        let maxOverdrag: CGFloat = 0.3 // Max overdrag as fraction
        
        if value < 0 {
            // Overdrag to left
            let overdrag = -value
            let resistedOverdrag = overdrag * resistance
            return -resistedOverdrag.clamped(to: 0...maxOverdrag)
        } else if value > 1 {
            // Overdrag to right
            let overdrag = value - 1
            let resistedOverdrag = overdrag * resistance
            return 1 + resistedOverdrag.clamped(to: 0...maxOverdrag)
        } else {
            return value
        }
    }
    
    private func clampAndUpdatePosition() {
        selectedIndex = selectedIndex.clamped(to: 0...(max(0, tabCount - 1)))
        xAlign = computeXAlignmentForTab(selectedIndex)
        positionAnimator.setValue(xAlign)
    }
    
    // MARK: - Animation Handlers
    
    private func handlePositionUpdate(_ value: CGFloat) {
        xAlign = value
        updateVisibility()
        notifyDelegate()
    }
    
    private func handleStretchUpdate(scale: CGSize, offset: CGSize) {
        notifyDelegate()
    }
    
    // MARK: - Visibility Logic
    
    /// Обновляет visibility линзы на основе состояния (как во Flutter)
    /// Линза видна при: isDown ИЛИ расстояние до target > 0.30
    private func updateVisibility() {
        let targetAlign = computeXAlignmentForTab(selectedIndex)
        let distanceFromTarget = abs(xAlign - targetAlign)
        
        // Линза видна при касании или когда далеко от target
        let shouldBeVisible = isDown || distanceFromTarget > 0.30
        let targetVisibility: CGFloat = shouldBeVisible ? 1.0 : 0.0
        
        visibilityAnimator.animateTo(targetVisibility, duration: 0.30, timing: .easeInOut)
        currentVisibility = visibilityAnimator.currentValue
    }
    
    // MARK: - Delegate Notification
    
    private func notifyDelegate() {
        // Convert xAlign to normalized 0..1 position
        let normalizedPosition = (xAlign + 1) / 2
        
        // Update current visibility from animator
        currentVisibility = visibilityAnimator.currentValue
        
        delegate?.indicatorDidUpdate(
            position: normalizedPosition,
            velocity: velocityAnimator.currentValue,
            stretchScale: stretchController.currentStretchScale,
            stretchOffset: stretchController.currentStretchOffset,
            visibility: currentVisibility
        )
    }
    
    // MARK: - SDF Shape Generation
    
    /// Генерирует LiquidGlassShape для индикатора
    /// - Parameters:
    ///   - containerFrame: Фрейм контейнера таб-бара в координатах Metal view
    ///   - scale: Масштаб экрана (contentScaleFactor)
    /// - Returns: Shape для рендеринга в SDF
    func generateShape(containerFrame: CGRect, scale: Float) -> LiquidGlassShape {
        // Compute indicator position within container
        let indicatorWidth = containerFrame.width / CGFloat(tabCount)
        
        // Линза выходит за границы таб-бара по высоте (iOS 26 style)
        // Высота на 8px больше контейнера
        let indicatorHeight = containerFrame.height
        
        // Position based on xAlign
        let normalizedX = (xAlign + 1) / 2 // 0..1
        let indicatorCenterX = containerFrame.minX + indicatorWidth / 2 + normalizedX * (containerFrame.width - indicatorWidth)
        let indicatorCenterY = containerFrame.midY
        
        // Apply jelly transform to stretch
        let jellyScale = buildJellyScale(velocity: velocityAnimator.currentValue)
        let combinedScale = CGSize(
            width: stretchController.currentStretchScale.width * jellyScale.width,
            height: stretchController.currentStretchScale.height * jellyScale.height
        )
        
        // Dynamic size increase based on visibility (like Flutter: +14px on each side = +28 total)
        // Interpolate from base size to expanded size based on visibility
        let sizeExpansion = CGFloat(12) * currentVisibility
        let dynamicWidth = indicatorWidth + 8 + sizeExpansion
        let dynamicHeight = indicatorHeight + sizeExpansion
        
        return LiquidGlassShape(
            type: .squircle,
            center: SIMD2<Float>(
                Float(indicatorCenterX) * scale,
                Float(indicatorCenterY) * scale
            ),
            size: SIMD2<Float>(
                Float(dynamicWidth) * scale,
                Float(dynamicHeight) * scale
            ),
            cornerRadius: 64 * scale, // Большой радиус для squircle
            stretchScale: SIMD2<Float>(Float(combinedScale.width), Float(combinedScale.height)),
            stretchOffset: SIMD2<Float>(
                Float(stretchController.currentStretchOffset.width) * scale,
                Float(stretchController.currentStretchOffset.height) * scale
            )
        )
    }
    
    /// Строит jelly scale на основе velocity (squash & stretch)
    /// При быстром горизонтальном движении сжимаем по вертикали (squash Y), слегка растягиваем по горизонтали (stretch X)
    private func buildJellyScale(velocity: CGFloat, maxDistortion: CGFloat = 1.0, velocityScale: CGFloat = 16) -> CGSize {
        let speed = abs(velocity)
        guard speed > 0 else { return CGSize(width: 1, height: 1) }
        
        let distortionFactor = (speed / velocityScale).clamped(to: 0...1) * maxDistortion
        
        guard distortionFactor > 0 else { return CGSize(width: 1, height: 1) }
        
        // При быстром горизонтальном движении:
        // - Сжимаем по вертикали (squash Y) - линза становится плоской
        // - Слегка растягиваем по горизонтали (stretch X) для компенсации
        let squashY = 1.0 - (distortionFactor * 0.55)
        let stretchX = 1.0 + (distortionFactor * 0.18)
        
        return CGSize(width: stretchX, height: squashY)
    }
    
//    private func buildJellyScale(velocity: CGFloat, maxDistortion: CGFloat = 1.0, velocityScale: CGFloat = 8) -> CGSize {
//            let speed = abs(velocity)
//            guard speed > 0 else { return CGSize(width: 1, height: 1) }
//            
//            let direction = velocity > 0 ? 1.0 : -1.0
//            let distortionFactor = (speed / velocityScale).clamped(to: 0...1) * maxDistortion
//            
//            guard distortionFactor > 0 else { return CGSize(width: 1, height: 1) }
//            
//            // Squash in direction of movement, stretch perpendicular (более выраженный эффект)
//            let squashX = 1.0 - (abs(direction) * distortionFactor * 0.6)
//            let stretchY = 1.0 + (abs(direction) * distortionFactor * 0.4)
//            
//            return CGSize(width: squashX, height: stretchY)
//        }
}

// MARK: - Comparable Extensions

private extension Comparable {
    func clamped(to limits: ClosedRange<Self>) -> Self {
        return Swift.min(Swift.max(self, limits.lowerBound), limits.upperBound)
    }
}

private extension Int {
    func clamped(to limits: ClosedRange<Int>) -> Int {
        return Swift.min(Swift.max(self, limits.lowerBound), limits.upperBound)
    }
}

#else

// MARK: - Non-UIKit stubs (for environments without UIKit)

protocol TabBarIndicatorDelegate: AnyObject {}

final class TabBarIndicator {
    init(tabCount: Int = 3, selectedIndex: Int = 0) {}
}

#endif

