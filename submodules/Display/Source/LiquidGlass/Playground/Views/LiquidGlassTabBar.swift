//
//  LiquidGlassTabBar.swift
//  MetalPlaygroud
//
//  Кастомный iOS 26-style таб-бар с liquid glass эффектом.
//  Рендерится через Metal SDF шейдеры с smooth union.
//  Порт из Flutter LiquidGlassBottomBar
//

import UIKit

/// Делегат для получения событий от таб-бара
protocol LiquidGlassTabBarDelegate: AnyObject {
    /// Вызывается при выборе таба
    func tabBar(_ tabBar: LiquidGlassTabBar, didSelectTab index: Int)
    
    /// Вызывается при нажатии на extra button
    func tabBarDidTapExtraButton(_ tabBar: LiquidGlassTabBar)
    
    /// Вызывается при обновлении SDF форм (для перерисовки Metal)
    /// DEPRECATED: Используйте didUpdateLayeredShapes для многопроходного рендеринга
    func tabBar(_ tabBar: LiquidGlassTabBar, didUpdateShapes shapes: [LiquidGlassShape])
    
    /// Вызывается при обновлении SDF форм с разделением на слои
    /// - Parameters:
    ///   - baseShapes: Shapes для base layer (контейнер таб-бара, extra button)
    ///   - overlayShapes: Shapes для overlay layer (линза-индикатор)
    ///   - indicatorVisibility: Visibility линзы (0..1) для glass settings
    func tabBar(_ tabBar: LiquidGlassTabBar, didUpdateBaseShapes baseShapes: [LiquidGlassShape], overlayShapes: [LiquidGlassShape], indicatorVisibility: CGFloat)
}

// MARK: - Default Delegate Implementation

extension LiquidGlassTabBarDelegate {
    /// Default implementation для обратной совместимости
    func tabBar(_ tabBar: LiquidGlassTabBar, didUpdateBaseShapes baseShapes: [LiquidGlassShape], overlayShapes: [LiquidGlassShape], indicatorVisibility: CGFloat) {
        // По умолчанию объединяем все shapes и вызываем старый метод
        self.tabBar(tabBar, didUpdateShapes: baseShapes + overlayShapes)
    }
}

/// Кастомный liquid glass таб-бар
/// Не рендерит сам себя визуально - только генерирует SDF формы для Metal рендеринга
final class LiquidGlassTabBar: UIView {
    
    // MARK: - Configuration
    
    /// Табы в таб-баре
    private(set) var tabs: [LiquidGlassTab] = []
    
    /// Настройки таб-бара (layout + glass + stretch)
    var settings: TabBarSettings = .default {
        didSet {
            indicator.stretchSettings = settings.indicatorStretch
            updateLayout()
            refreshInteractionScale(animated: false)
        }
    }
    
    /// Опциональная extra кнопка справа
    var extraButton: LiquidGlassTabBarExtraButton? {
        didSet {
            updateExtraButton()
            updateLayout()
        }
    }
    
    /// Текущий выбранный таб
    var selectedIndex: Int {
        get { indicator.selectedIndex }
        set { indicator.selectTab(at: newValue, animated: true) }
    }
    
    // MARK: - Delegate
    
    weak var delegate: LiquidGlassTabBarDelegate?
    
    // MARK: - UI Elements
    
    /// Контейнер для табов (для hit testing и layout)
    private let tabsContainer = UIView()
    
    /// Stack view для табов
    private let tabsStackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.distribution = .fillEqually
        stack.alignment = .center
        return stack
    }()
    
    /// Extra button view
    private var extraButtonView: UIButton?
    
    /// Views для отдельных табов
    private var tabViews: [TabItemView] = []
    
    // MARK: - Indicator
    
    /// Контроллер индикатора (линзы)
    private lazy var indicator: TabBarIndicator = {
        let ind = TabBarIndicator(tabCount: tabs.count, selectedIndex: 0)
        ind.delegate = self
        return ind
    }()
    
    /// Текущая visibility линзы-индикатора (0..1)
    /// Используется для анимации появления/скрытия и настройки glass settings
    private(set) var indicatorVisibility: CGFloat = 0
    
    // MARK: - Gesture Recognizers
    
    private var panGesture: UIPanGestureRecognizer!
    private var longPressGesture: UILongPressGestureRecognizer!
    private var isLongPressActive: Bool = false
    private var isPanActive: Bool = false

    // MARK: - Interaction Scale (buttons + base glass only)

    private var interactionScale: CGFloat = 1.0
    private lazy var interactionScaleAnimator: AppleEasingAnimator = {
        let animator = AppleEasingAnimator(initialValue: 1.0)
        animator.onUpdate = { [weak self] _ in
            guard let self else { return }
            self.interactionScale = self.interactionScaleAnimator.currentValue
            self.generateAndNotifyShapes()
        }
        return animator
    }()
    
    // MARK: - Layout Cache
    
    private var cachedContainerFrame: CGRect = .zero
    private var cachedExtraButtonFrame: CGRect = .zero
    
    // MARK: - Initialization
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        setupView()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupView()
    }
    
    convenience init(tabs: [LiquidGlassTab], settings: TabBarSettings = .default) {
        self.init(frame: .zero)
        self.tabs = tabs
        self.settings = settings
        indicator.tabCount = tabs.count
        setupTabs()
    }
    
    // MARK: - Setup
    
    private func setupView() {
        // Container for tabs
        tabsContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tabsContainer)
        
        // Stack view inside container
        tabsStackView.translatesAutoresizingMaskIntoConstraints = false
        tabsContainer.addSubview(tabsStackView)
        
        // Gesture for dragging indicator
        panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan))
        panGesture.delegate = self
        tabsContainer.addGestureRecognizer(panGesture)

        // Long press gesture for showing indicator lens without dragging (like slider/switch)
        longPressGesture = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPressGesture.minimumPressDuration = 0.15
        longPressGesture.allowableMovement = 10
        longPressGesture.delegate = self
        tabsContainer.addGestureRecognizer(longPressGesture)
        
        // Tap gesture for selecting tabs
        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        tabsContainer.addGestureRecognizer(tapGesture)
        
        setupConstraints()
    }

    private func setInteractionScale(_ scale: CGFloat, animated: Bool) {
        let clamped = max(0.5, min(scale, 2.0))

        // Buttons (UIKit) animation
        let applyTransforms = {
            let t = CGAffineTransform(scaleX: clamped, y: clamped)
            self.tabsStackView.transform = t
            self.extraButtonView?.transform = t
        }

        if animated {
            UIView.animate(
                withDuration: 0.18,
                delay: 0,
                options: [.allowUserInteraction, .beginFromCurrentState, .curveEaseInOut],
                animations: applyTransforms
            )
            interactionScaleAnimator.animateTo(clamped, duration: 0.18, timing: .easeInOut)
        } else {
            applyTransforms()
            interactionScaleAnimator.setValue(clamped)
            interactionScale = clamped
            generateAndNotifyShapes()
        }
    }

    private func refreshInteractionScale(animated: Bool) {
        let rawPressScale = settings.pressScale
        let clampedPressScale = max(1.0, min(rawPressScale, 1.5))
        let target: CGFloat = (isPanActive || isLongPressActive) ? clampedPressScale : 1.0
        setInteractionScale(target, animated: animated)
    }
    
    private func setupConstraints() {
        NSLayoutConstraint.activate([
            // Tabs container fills most of the width
            tabsContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            tabsContainer.topAnchor.constraint(equalTo: topAnchor),
            tabsContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            
            // Stack view fills container with padding
            tabsStackView.leadingAnchor.constraint(equalTo: tabsContainer.leadingAnchor, constant: 4),
            tabsStackView.trailingAnchor.constraint(equalTo: tabsContainer.trailingAnchor, constant: -4),
            tabsStackView.topAnchor.constraint(equalTo: tabsContainer.topAnchor),
            tabsStackView.bottomAnchor.constraint(equalTo: tabsContainer.bottomAnchor),
        ])
    }
    
    private func setupTabs() {
        // Remove old tab views
        tabViews.forEach { $0.removeFromSuperview() }
        tabViews.removeAll()
        
        // Create new tab views
        for (index, tab) in tabs.enumerated() {
            let tabView = TabItemView(tab: tab, index: index)
            tabView.isSelected = (index == selectedIndex)
            tabViews.append(tabView)
            tabsStackView.addArrangedSubview(tabView)
        }
        
        indicator.tabCount = tabs.count
        updateTabSelection()
    }
    
    private func updateExtraButton() {
        extraButtonView?.removeFromSuperview()
        extraButtonView = nil
        
//        guard let extra = extraButton else { return }
        
//        var buttonConfig = UIButton.Configuration.plain()
//        buttonConfig.image = UIImage(systemName: extra.icon)
//        buttonConfig.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
//            pointSize: 24,
//            weight: .medium
//        )
//        buttonConfig.baseForegroundColor = .label
        
//        let button = UIButton(configuration: buttonConfig)
//        button.translatesAutoresizingMaskIntoConstraints = false
//        button.accessibilityLabel = extra.label
//        button.addTarget(self, action: #selector(extraButtonTapped), for: .touchUpInside)
//        
//        addSubview(button)
//        extraButtonView = button
//        
//        NSLayoutConstraint.activate([
//            button.leadingAnchor.constraint(equalTo: tabsContainer.trailingAnchor, constant: settings.spacing),
//            button.trailingAnchor.constraint(equalTo: trailingAnchor),
//            button.centerYAnchor.constraint(equalTo: centerYAnchor),
//            button.widthAnchor.constraint(equalToConstant: extra.size),
//            button.heightAnchor.constraint(equalToConstant: extra.size),
//        ])
    }
    
    private func updateLayout() {
        // Update container trailing constraint based on extra button
        for constraint in constraints {
            if constraint.firstAttribute == .trailing && constraint.firstItem as? UIView == tabsContainer {
                constraint.isActive = false
            }
        }
        
        if extraButton != nil {
            tabsContainer.trailingAnchor.constraint(
                equalTo: trailingAnchor,
                constant: -(extraButton!.size + settings.spacing)
            ).isActive = true
        } else {
            tabsContainer.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
        }
        
        setNeedsLayout()
    }
    
    // MARK: - Public Methods
    
    /// Устанавливает табы
    func setTabs(_ newTabs: [LiquidGlassTab]) {
        tabs = newTabs
        setupTabs()
        generateAndNotifyShapes()
    }
    
    /// Возвращает фрейм контейнера табов в координатах superview
    func getContainerFrame(in targetView: UIView) -> CGRect {
        return tabsContainer.convert(tabsContainer.bounds, to: targetView)
    }
    
    /// Возвращает фрейм extra button в координатах superview
    func getExtraButtonFrame(in targetView: UIView) -> CGRect? {
        guard let button = extraButtonView else { return nil }
        return button.convert(button.bounds, to: targetView)
    }
    
    // MARK: - Layout
    
    override func layoutSubviews() {
        super.layoutSubviews()
        
        // Update indicator container width
        indicator.containerWidth = tabsContainer.bounds.width
        indicator.updateViewSize(CGSize(
            width: tabsContainer.bounds.width / CGFloat(max(1, tabs.count)),
            height: tabsContainer.bounds.height - 8
        ))
        
        // Cache frames for SDF generation
        cachedContainerFrame = tabsContainer.frame
        if let button = extraButtonView {
            cachedExtraButtonFrame = button.frame
        }
        
        // Generate shapes when layout changes
        generateAndNotifyShapes()
    }
    
    // MARK: - Gesture Handlers
    
    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let location = gesture.location(in: tabsContainer)
        let velocity = gesture.velocity(in: tabsContainer)
        
        switch gesture.state {
        case .began:
            isPanActive = true
            refreshInteractionScale(animated: true)
            // If long press was active, reset the flag so long press end doesn't hide lens mid-drag
            if isLongPressActive {
                isLongPressActive = false
            }
            indicator.handleDragDown(at: location, in: tabsContainer.bounds)
            // Скрываем selection при начале drag
            setSelectionVisible(false, animated: true)
            // Показываем выбранный таб как невыделенный во время drag
            setAllTabsUnselectedAppearance(true, animated: true)
            
        case .changed:
            indicator.handleDragUpdate(at: location, velocity: velocity, in: tabsContainer.bounds)
            
        case .ended:
            isPanActive = false
            refreshInteractionScale(animated: true)
            indicator.handleDragEnd(velocity: velocity)
            // Показываем selection после окончания drag
            setSelectionVisible(true, animated: true)
            // Восстанавливаем выделенный вид выбранного таба
            setAllTabsUnselectedAppearance(false, animated: true)
            
        case .cancelled, .failed:
            isPanActive = false
            refreshInteractionScale(animated: true)
            indicator.handleDragCancel()
            // Показываем selection после отмены drag
            setSelectionVisible(true, animated: true)
            // Восстанавливаем выделенный вид выбранного таба
            setAllTabsUnselectedAppearance(false, animated: true)
            
        default:
            break
        }
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard tabs.count > 0 else { return }
        let location = gesture.location(in: tabsContainer)
        let tabWidth = tabsContainer.bounds.width / CGFloat(tabs.count)
        let pressedIndex = Int(location.x / max(tabWidth, 0.000_001)).clamped(to: 0...(tabs.count - 1))

        switch gesture.state {
        case .began:
            isLongPressActive = true
            refreshInteractionScale(animated: true)
            // Снимаем выделение текущего таба уже при long press (как при drag)
            setSelectionVisible(false, animated: true)
            setAllTabsUnselectedAppearance(true, animated: true)
            indicator.handleLongPressBegan(pressedIndex: pressedIndex)
        case .ended, .cancelled, .failed:
            // Hide lens only if pan drag isn't active (mirrors slider/switch behavior)
            if isLongPressActive {
                isLongPressActive = false
                refreshInteractionScale(animated: true)
                indicator.handleLongPressEnded()
                // Возвращаем выделение только если pan не активен
                if !isPanActive {
                    setSelectionVisible(true, animated: true)
                    setAllTabsUnselectedAppearance(false, animated: true)
                }
            }
        case .changed:
            if isLongPressActive {
                indicator.handleLongPressChanged(pressedIndex: pressedIndex)
            }
        default:
            break
        }
    }
    
    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        let location = gesture.location(in: tabsContainer)
        let tabWidth = tabsContainer.bounds.width / CGFloat(tabs.count)
        let tappedIndex = Int(location.x / tabWidth).clamped(to: 0...(tabs.count - 1))
        
        indicator.selectTab(at: tappedIndex, animated: true)
        
        if tappedIndex != selectedIndex {
            delegate?.tabBar(self, didSelectTab: tappedIndex)
        }
    }
    
    @objc private func extraButtonTapped() {
        delegate?.tabBarDidTapExtraButton(self)
    }
    
    // MARK: - Tab Selection
    
    private func updateTabSelection() {
        for (index, tabView) in tabViews.enumerated() {
            tabView.isSelected = (index == selectedIndex)
        }
    }
    
    /// Показывает или скрывает визуальный selection background у всех табов
    private func setSelectionVisible(_ visible: Bool, animated: Bool) {
        for tabView in tabViews {
            tabView.setSelectionBackgroundHidden(!visible, animated: animated)
        }
    }
    
    /// Устанавливает tint color для всех кнопок (для snapshot в линзу)
    func setAllButtonsTinted(_ tinted: Bool) {
        for tabView in tabViews {
            tabView.setForceTinted(tinted)
        }
    }
    
    /// Принудительно показывает все табы как невыделенные (для drag gesture)
    /// - Parameters:
    ///   - unselected: true - показать как невыделенные, false - вернуть нормальное состояние
    ///   - animated: анимировать переход
    func setAllTabsUnselectedAppearance(_ unselected: Bool, animated: Bool) {
        for tabView in tabViews {
            tabView.setForceUnselectedAppearance(unselected, animated: animated)
        }
    }
    
    // MARK: - SDF Shape Generation
    
    /// Генерирует массив SDF форм для Metal рендеринга (legacy - все в одном массиве)
    func generateShapes(in targetView: UIView, scale: Float) -> [LiquidGlassShape] {
        let (base, overlay) = generateLayeredShapes(in: targetView, scale: scale)
        return base + overlay
    }
    
    /// Генерирует SDF формы разделённые на слои для многопроходного рендеринга
    /// - Returns: Tuple (baseShapes, overlayShapes)
    ///   - baseShapes: Контейнер таб-бара + extra button (рендерится первым)
    ///   - overlayShapes: Линза-индикатор (рендерится поверх base с эффектом "стекло на стекле")
    func generateLayeredShapes(in targetView: UIView, scale: Float) -> (base: [LiquidGlassShape], overlay: [LiquidGlassShape]) {
        var baseShapes: [LiquidGlassShape] = []
        var overlayShapes: [LiquidGlassShape] = []
        
        let containerFrame = getContainerFrame(in: targetView)
        let interactionScaleF = Float(interactionScale)
        
        // 1. Container shape (squircle) → BASE layer
        var containerShape = LiquidGlassShape(
            type: .squircle,
            center: SIMD2<Float>(
                Float(containerFrame.midX) * scale,
                Float(containerFrame.midY) * scale
            ),
            size: SIMD2<Float>(
                Float(containerFrame.width) * scale * interactionScaleF,
                Float(containerFrame.height) * scale * interactionScaleF
            ),
            cornerRadius: Float(settings.containerCornerRadius) * scale * interactionScaleF,
            layer: .base
        )
        containerShape.layer = .base
        baseShapes.append(containerShape)
        
        // 2. Extra button shape (ellipse) → BASE layer
        if let buttonFrame = getExtraButtonFrame(in: targetView) {
            var buttonShape = LiquidGlassShape(
                type: .ellipse,
                center: SIMD2<Float>(
                    Float(buttonFrame.midX) * scale,
                    Float(buttonFrame.midY) * scale
                ),
                size: SIMD2<Float>(
                    Float(buttonFrame.width) * scale * interactionScaleF,
                    Float(buttonFrame.height) * scale * interactionScaleF
                ),
                cornerRadius: Float(buttonFrame.width / 2) * scale * interactionScaleF,
                layer: .base
            )
            buttonShape.layer = .base
            baseShapes.append(buttonShape)
        }
        
        // 3. Indicator shape (squircle with stretch) → OVERLAY layer
        // Рендерится поверх base layer с эффектом "стекло на стекле"
        if settings.showIndicator && tabs.count > 0 {
            var indicatorShape = indicator.generateShape(
                containerFrame: containerFrame,
                scale: scale
            )
            indicatorShape.layer = .overlay
            overlayShapes.append(indicatorShape)
        }
        
        return (baseShapes, overlayShapes)
    }
    
    /// Генерирует только base layer shapes (для оптимизации когда overlay не нужен)
    func generateBaseShapes(in targetView: UIView, scale: Float) -> [LiquidGlassShape] {
        let (base, _) = generateLayeredShapes(in: targetView, scale: scale)
        return base
    }
    
    /// Генерирует только overlay layer shapes
    func generateOverlayShapes(in targetView: UIView, scale: Float) -> [LiquidGlassShape] {
        let (_, overlay) = generateLayeredShapes(in: targetView, scale: scale)
        return overlay
    }
    
    private func generateAndNotifyShapes() {
        guard let superview = superview else { return }
        let scale = Float(UIScreen.main.scale)
        let (baseShapes, overlayShapes) = generateLayeredShapes(in: superview, scale: scale)
        
        // Вызываем новый delegate метод для многопроходного рендеринга
        delegate?.tabBar(self, didUpdateBaseShapes: baseShapes, overlayShapes: overlayShapes, indicatorVisibility: indicatorVisibility)
        
        // Для обратной совместимости также вызываем старый метод
        delegate?.tabBar(self, didUpdateShapes: baseShapes + overlayShapes)
    }
}

// MARK: - TabBarIndicatorDelegate

extension LiquidGlassTabBar: TabBarIndicatorDelegate {
    func indicatorDidSelectTab(at index: Int) {
        updateTabSelection()
        delegate?.tabBar(self, didSelectTab: index)
    }
    
    func indicatorDidUpdate(position: CGFloat, velocity: CGFloat, stretchScale: CGSize, stretchOffset: CGSize, visibility: CGFloat) {
        // Store visibility for use in rendering
        indicatorVisibility = visibility
        generateAndNotifyShapes()
    }
}

// MARK: - UIGestureRecognizerDelegate

extension LiquidGlassTabBar: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return true
    }
}

// MARK: - TabItemView

/// View для одного таба (иконка + label)
private class TabItemView: UIView {
    
    let tab: LiquidGlassTab
    let index: Int
    
    var isSelected: Bool = false {
        didSet {
            updateAppearance(animated: oldValue != isSelected)
        }
    }
    
    /// Серый овальный фон для выбранного таба (iOS 26 style)
    private let selectionBackgroundView: UIView = {
        let view = UIView()
        view.backgroundColor = UIColor.label.withAlphaComponent(0.1)
        view.layer.cornerRadius = 28
        view.layer.cornerCurve = .continuous
        view.alpha = 0
        return view
    }()
    
    private let iconImageView: UIImageView = {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFit
        imageView.tintColor = .label
        return imageView
    }()
    
    private let labelView: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textAlignment = .center
        label.textColor = .label
        return label
    }()
    
    private let stackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 4
        return stack
    }()
    
    init(tab: LiquidGlassTab, index: Int) {
        self.tab = tab
        self.index = index
        super.init(frame: .zero)
        setupView()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setupView() {
        // Selection background (behind everything)
        selectionBackgroundView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(selectionBackgroundView)
        
        // Content stack
        stackView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stackView)
        
        stackView.addArrangedSubview(iconImageView)
        stackView.addArrangedSubview(labelView)
        
        labelView.text = tab.label
        updateAppearance(animated: false)
        
        NSLayoutConstraint.activate([
            // Selection background - pill shape around content
            selectionBackgroundView.centerXAnchor.constraint(equalTo: centerXAnchor),
            selectionBackgroundView.centerYAnchor.constraint(equalTo: centerYAnchor),
            selectionBackgroundView.widthAnchor
                .constraint(equalTo: self.widthAnchor),
            selectionBackgroundView.heightAnchor.constraint(equalToConstant: 56),
            
            // Stack view centered
            stackView.centerXAnchor.constraint(equalTo: centerXAnchor),
            stackView.centerYAnchor.constraint(equalTo: centerYAnchor),
            
            iconImageView.widthAnchor.constraint(equalToConstant: 24),
            iconImageView.heightAnchor.constraint(equalToConstant: 24),
        ])
    }
    
    private func updateAppearance(animated: Bool) {
        // Если принудительно показываем как невыделенный, используем невыделенный вид
        let effectivelySelected = isSelected && !isForceUnselectedAppearance
        
        let iconName: String
        if effectivelySelected {
            iconName = tab.selectedIcon ?? (tab.icon + ".fill")
        } else {
            iconName = tab.icon
        }
        
        // Try selected icon, fallback to base icon if .fill doesn't exist
        if let image = UIImage(systemName: iconName) {
            iconImageView.image = image
        } else {
            iconImageView.image = UIImage(systemName: tab.icon)
        }
        
        let updateBlock = {
//            self.iconImageView.tintColor = effectivelySelected ? .tintColor : .label
//            self.labelView.textColor = effectivelySelected ? .tintColor : .label
            self.labelView.font = effectivelySelected ? .systemFont(ofSize: 11, weight: .semibold) : .systemFont(ofSize: 11, weight: .medium)
            
            // Animate selection background (только если не скрыт принудительно)
            if !self.isSelectionBackgroundHidden {
                self.selectionBackgroundView.alpha = effectivelySelected ? 1 : 0
                self.selectionBackgroundView.transform = effectivelySelected ? .identity : CGAffineTransform(scaleX: 0.8, y: 0.8)
            }
        }
        
        if animated {
            UIView.animate(
                withDuration: 0.25,
                delay: 0,
                usingSpringWithDamping: 0.8,
                initialSpringVelocity: 0,
                options: [.allowUserInteraction],
                animations: updateBlock
            )
        } else {
            updateBlock()
        }
    }
    
    // MARK: - Selection Background Visibility
    
    private var isSelectionBackgroundHidden = false
    
    /// Скрывает или показывает selection background независимо от isSelected состояния
    func setSelectionBackgroundHidden(_ hidden: Bool, animated: Bool) {
        isSelectionBackgroundHidden = hidden
        
        let updateBlock = {
            if hidden {
                self.selectionBackgroundView.alpha = 0
                self.selectionBackgroundView.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
            } else if self.isSelected {
                self.selectionBackgroundView.alpha = 1
                self.selectionBackgroundView.transform = .identity
            }
        }
        
        if animated {
            UIView.animate(
                withDuration: 0.2,
                delay: 0,
                usingSpringWithDamping: 0.8,
                initialSpringVelocity: 0,
                options: [.allowUserInteraction],
                animations: updateBlock
            )
        } else {
            updateBlock()
        }
    }
    
    // MARK: - Force Tinted (для snapshot в линзу)
    
    private var isForceTinted = false
    
    /// Временно перекрашивает кнопку в tint color (для snapshot)
    func setForceTinted(_ tinted: Bool) {
        isForceTinted = tinted
//        iconImageView.tintColor = tinted ? .tintColor : (isSelected && !isForceUnselectedAppearance ? .tintColor : .label)
//        labelView.textColor = tinted ? .tintColor : (isSelected && !isForceUnselectedAppearance ? .tintColor : .label)
    }
    
    // MARK: - Force Unselected Appearance (для drag gesture)
    
    private var isForceUnselectedAppearance = false
    
    /// Принудительно показывает таб как невыделенный (только внешний вид, не меняет isSelected)
    /// Используется во время drag gesture на таб-баре
    func setForceUnselectedAppearance(_ unselected: Bool, animated: Bool) {
        guard isForceUnselectedAppearance != unselected else { return }
        isForceUnselectedAppearance = unselected
        
//        let targetColor: UIColor = (isSelected && !unselected) ? .tintColor : .label
        let targetFont: UIFont = (isSelected && !unselected) ? .systemFont(ofSize: 11, weight: .semibold) : .systemFont(ofSize: 11, weight: .medium)
        
        // Обновляем иконку (fill vs regular) только если не в принудительном режиме
        let iconName: String
        if isSelected && !unselected {
            iconName = tab.selectedIcon ?? (tab.icon + ".fill")
        } else {
            iconName = tab.icon
        }
        
        let updateBlock = {
//            self.iconImageView.tintColor = targetColor
//            self.labelView.textColor = targetColor
            self.labelView.font = targetFont
            
            // Обновляем иконку
            if let image = UIImage(systemName: iconName) {
                self.iconImageView.image = image
            } else {
                self.iconImageView.image = UIImage(systemName: self.tab.icon)
            }
        }
        
        if animated {
            UIView.animate(
                withDuration: 0.2,
                delay: 0,
                usingSpringWithDamping: 0.8,
                initialSpringVelocity: 0,
                options: [.allowUserInteraction],
                animations: updateBlock
            )
        } else {
            updateBlock()
        }
    }
}

// MARK: - Clamped Extension

private extension Int {
    func clamped(to limits: ClosedRange<Int>) -> Int {
        return Swift.min(Swift.max(self, limits.lowerBound), limits.upperBound)
    }
}

