//
//  LiquidGlassTabBarView.swift
//  MetalPlaygroud
//
//  Self-contained UIView с Metal liquid glass таб-баром.
//  Инкапсулирует весь Metal rendering pipeline и автоматически захватывает background.
//
//  Архитектура с двумя Metal views:
//  1. baseMetalView (внизу) - рендерит контейнер таб-бара и extra button
//  2. tabBar (посередине) - UIView с кнопками табов
//  3. overlayMetalView (сверху) - рендерит линзу-индикатор поверх кнопок
//

import UIKit
import Metal
import MetalKit

// MARK: - Delegate Protocol

/// Делегат для получения событий от LiquidGlassTabBarView
protocol LiquidGlassTabBarViewDelegate: AnyObject {
    /// Вызывается при выборе таба
    func tabBarView(_ view: LiquidGlassTabBarView, didSelectTab index: Int)
    
    /// Вызывается при нажатии на extra button
    func tabBarViewDidTapExtraButton(_ view: LiquidGlassTabBarView)
}

// MARK: - LiquidGlassTabBarView

/// Self-contained UIView с Metal liquid glass эффектом для таб-бара.
/// Автоматически захватывает background из superview для glass эффекта.
/// Линза-индикатор рендерится поверх кнопок табов с эффектом glass-on-glass.
final class LiquidGlassTabBarView: UIView {
    
    // MARK: - Metal Properties
    
    /// Base Metal view - рендерит контейнер таб-бара и extra button (под кнопками)
    private var baseMetalView: MTKView!
    
    /// Overlay Metal view - рендерит линзу-индикатор (над кнопками)
    private var overlayMetalView: MTKView!
    
    private var device: MTLDevice!
    private var commandQueue: MTLCommandQueue!
    
    // MARK: - Glass Effect Pipeline States
    
    private var geometryPipelineState: MTLRenderPipelineState!
    private var finalRenderPipelineState: MTLRenderPipelineState!
    private var backgroundPipelineState: MTLRenderPipelineState!
    
    // MARK: - Blur Compute Pipeline States
    
    private var blurHorizontalPipelineState: MTLComputePipelineState!
    private var blurVerticalPipelineState: MTLComputePipelineState!
    
    // MARK: - Base Layer Textures
    
    private var geometryTexture: MTLTexture!
    private var blurIntermediateTexture: MTLTexture!
    private var blurredBackgroundTexture: MTLTexture!
    
    /// Результат рендеринга base glass (для использования в overlay)
    private var baseResultTexture: MTLTexture!
    
    // MARK: - Overlay Layer Textures
    
    private var overlayGeometryTexture: MTLTexture!
    
    // MARK: - Composite Textures (для линзы)
    
    /// Композит: baseResultTexture + tintedButtonsTexture
    private var compositeTexture: MTLTexture!
    
    // MARK: - IOSurface Background Captures (zero-copy)
    
    /// Background capture (superview snapshot)
    private var backgroundCapture: IOSurfaceBackedTextureCapture?
    
    /// Buttons capture (normal colors)
    private var buttonsCapture: IOSurfaceBackedTextureCapture?
    
    /// Tinted buttons capture (tint color)
    private var tintedButtonsCapture: IOSurfaceBackedTextureCapture?
    
    // MARK: - Buffers
    
    private var shapeDataBuffer: MTLBuffer!
    private var geometryUniformsBuffer: MTLBuffer!
    private var renderUniformsBuffer: MTLBuffer!
    private var blurParamsBuffer: MTLBuffer!
    
    // MARK: - Overlay Buffers
    
    private var overlayShapeBuffer: MTLBuffer!
    private var overlayGeometryUniformsBuffer: MTLBuffer!
    private var overlayRenderUniformsBuffer: MTLBuffer!
    
    // MARK: - Sampler
    
    private var textureSampler: MTLSamplerState!
    
    // MARK: - UI Components
    
    private var tabBar: LiquidGlassTabBar!
    
    // MARK: - Shape Data
    
    private var shapes: [LiquidGlassShape] = []
    private var baseLayerShapes: [LiquidGlassShape] = []
    private var overlayShapes: [LiquidGlassShape] = []
    
    /// Visibility линзы-индикатора (0..1) для анимации появления
    private var indicatorVisibility: CGFloat = 0
    
    private var hasOverlayShapes: Bool {
        return !overlayShapes.isEmpty
    }
    
    // MARK: - Public Configuration
    
    /// Табы в таб-баре
    public private(set) var tabs: [LiquidGlassTab] = []
    
    /// Настройки таб-бара (layout + glass + stretch)
    public var settings: TabBarSettings = .default {
        didSet {
            tabBar?.settings = settings
            if baseMetalView != nil {
                updateUniforms()
            }
        }
    }
    
    /// Текущий выбранный таб
    public var selectedIndex: Int {
        get { tabBar?.selectedIndex ?? 0 }
        set { tabBar?.selectedIndex = newValue }
    }
    
    /// Опциональная extra кнопка справа
    public var extraButton: LiquidGlassTabBarExtraButton? {
        get { tabBar?.extraButton }
        set { tabBar?.extraButton = newValue }
    }

    /// Convenience access to `settings.pressScale` (scale applied to buttons + base glass during long press / pan).
    /// 1.0 = no scaling.
    public var pressScale: CGFloat {
        get { settings.pressScale }
        set {
            settings = TabBarSettings(
                spacing: settings.spacing,
                horizontalPadding: settings.horizontalPadding,
                bottomPadding: settings.bottomPadding,
                barHeight: settings.barHeight,
                containerCornerRadius: settings.containerCornerRadius,
                pressScale: newValue,
                containerGlass: settings.containerGlass,
                showIndicator: settings.showIndicator,
                indicatorCornerRadius: settings.indicatorCornerRadius,
                indicatorColor: settings.indicatorColor,
                indicatorGlass: settings.indicatorGlass,
                indicatorStretch: settings.indicatorStretch
            )
        }
    }
    
    /// Внутренние отступы для позиционирования кнопок таб-бара.
    /// Metal view занимает всю область, кнопки располагаются с отступами.
    /// - top: запас сверху для линзы-индикатора
    /// - left/right: отступы от краёв экрана
    /// - bottom: отступ снизу
    public var contentInsets: UIEdgeInsets = UIEdgeInsets(top: 0, left: 20, bottom: 0, right: 20) {
        didSet {
            updateTabBarConstraints()
            invalidateIntrinsicContentSize()
        }
    }
    
    // MARK: - Delegate
    
    public weak var delegate: LiquidGlassTabBarViewDelegate?
    
    // MARK: - State
    
    private var isMetalSetup = false
    
    // MARK: - Tab Bar Constraints (для динамического обновления)
    
    private var tabBarLeadingConstraint: NSLayoutConstraint?
    private var tabBarTrailingConstraint: NSLayoutConstraint?
    private var tabBarTopConstraint: NSLayoutConstraint?
    private var tabBarBottomConstraint: NSLayoutConstraint?
    private var needsBackgroundUpdate = true
    private var needsButtonsUpdate = true
    private var lastTextureSize: CGSize = .zero
    
    // MARK: - Render Synchronization
    
    /// Флаг для синхронизации рендеринга двух Metal views
    private var isBaseRenderComplete = false
    
    // MARK: - Initialization
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }
    
    /// Convenience initializer с конфигурацией
    convenience init(
        tabs: [LiquidGlassTab],
        settings: TabBarSettings = .default
    ) {
        self.init(frame: .zero)
        self.tabs = tabs
        self.settings = settings
        setupTabBar()
    }
    
    private func commonInit() {
        backgroundColor = .clear
        clipsToBounds = false
    }
    
    // MARK: - Setup
    
    /// Настраивает Metal после добавления в иерархию view
    private func setupMetalIfNeeded() {
        guard !isMetalSetup else { return }
        guard superview != nil else { return }
        
        setupMetal()
        setupMetalViews()
        setupPipeline()
        setupSampler()
        setupBuffers()
        
        if tabBar == nil {
            setupTabBar()
        }
        
        // Убеждаемся что overlay view поверх tabBar
        bringSubviewToFront(overlayMetalView)
        
        isMetalSetup = true
    }
    
    private func setupMetal() {
        guard let metalDevice = MTLCreateSystemDefaultDevice() else {
            fatalError("Metal is not supported on this device")
        }
        device = metalDevice
        
        guard let queue = device.makeCommandQueue() else {
            fatalError("Could not create command queue")
        }
        commandQueue = queue
    }
    
    private func setupMetalViews() {
        // Base Metal view (под кнопками) - рендерит контейнер и extra button
        baseMetalView = MTKView(frame: bounds, device: device)
        baseMetalView.colorPixelFormat = .bgra8Unorm
        baseMetalView.clearColor = MTLClearColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
        baseMetalView.isOpaque = false
        baseMetalView.delegate = self
        baseMetalView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        baseMetalView.isUserInteractionEnabled = false
        baseMetalView.tag = 1 // Для идентификации в delegate
        
        // Вставляем base Metal view в самый низ
        insertSubview(baseMetalView, at: 0)
        
        // Overlay Metal view (над кнопками) - рендерит линзу-индикатор
        overlayMetalView = MTKView(frame: bounds, device: device)
        overlayMetalView.colorPixelFormat = .bgra8Unorm
        overlayMetalView.clearColor = MTLClearColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
        overlayMetalView.isOpaque = false
        overlayMetalView.delegate = self
        overlayMetalView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlayMetalView.isUserInteractionEnabled = false
        overlayMetalView.tag = 2 // Для идентификации в delegate
        
        // Overlay добавится поверх tabBar после setupTabBar
        addSubview(overlayMetalView)
    }
    
    private func setupPipeline() {
        guard let library = device.makeDefaultLibrary() else {
            fatalError("Could not create default library")
        }
        
        // Geometry Pipeline
        let geometryDescriptor = MTLRenderPipelineDescriptor()
        geometryDescriptor.vertexFunction = library.makeFunction(name: "solidUnionVertex")
        geometryDescriptor.fragmentFunction = library.makeFunction(name: "solidGeometryPassFragment")
        geometryDescriptor.colorAttachments[0].pixelFormat = .rgba8Unorm
        
        do {
            geometryPipelineState = try device.makeRenderPipelineState(descriptor: geometryDescriptor)
        } catch {
            fatalError("Could not create geometry pipeline state: \(error)")
        }
        
        // Final Render Pipeline
        let finalDescriptor = MTLRenderPipelineDescriptor()
        finalDescriptor.vertexFunction = library.makeFunction(name: "solidUnionVertex")
        finalDescriptor.fragmentFunction = library.makeFunction(name: "solidFinalRenderFragment")
        finalDescriptor.colorAttachments[0].pixelFormat = baseMetalView.colorPixelFormat
        finalDescriptor.colorAttachments[0].isBlendingEnabled = true
        finalDescriptor.colorAttachments[0].sourceRGBBlendFactor = .one
        finalDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        finalDescriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        finalDescriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        
        do {
            finalRenderPipelineState = try device.makeRenderPipelineState(descriptor: finalDescriptor)
        } catch {
            fatalError("Could not create final render pipeline state: \(error)")
        }
        
        // Background Pipeline
        let backgroundDescriptor = MTLRenderPipelineDescriptor()
        backgroundDescriptor.vertexFunction = library.makeFunction(name: "solidBackgroundVertex")
        backgroundDescriptor.fragmentFunction = library.makeFunction(name: "solidBackgroundFragment")
        backgroundDescriptor.colorAttachments[0].pixelFormat = baseMetalView.colorPixelFormat
        
        // Включаем alpha blending для композитинга текстур
        backgroundDescriptor.colorAttachments[0].isBlendingEnabled = true
        backgroundDescriptor.colorAttachments[0].sourceRGBBlendFactor = .one
        backgroundDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        backgroundDescriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        backgroundDescriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        
        do {
            backgroundPipelineState = try device.makeRenderPipelineState(descriptor: backgroundDescriptor)
        } catch {
            fatalError("Could not create background pipeline state: \(error)")
        }
        
        // Blur Compute Pipelines
        guard let blurHorizontalFunction = library.makeFunction(name: "gaussianBlurHorizontal"),
              let blurVerticalFunction = library.makeFunction(name: "gaussianBlurVertical") else {
            fatalError("Could not find blur compute functions")
        }
        
        do {
            blurHorizontalPipelineState = try device.makeComputePipelineState(function: blurHorizontalFunction)
            blurVerticalPipelineState = try device.makeComputePipelineState(function: blurVerticalFunction)
        } catch {
            fatalError("Could not create blur compute pipeline states: \(error)")
        }
    }
    
    private func setupBuffers() {
        let shapeDataSize = kMaxShapes * kFloatsPerShape * MemoryLayout<Float>.stride
        shapeDataBuffer = device.makeBuffer(length: shapeDataSize, options: .storageModeShared)
        
        geometryUniformsBuffer = device.makeBuffer(
            length: MemoryLayout<GeometryUniforms>.stride,
            options: .storageModeShared
        )
        
        renderUniformsBuffer = device.makeBuffer(
            length: MemoryLayout<RenderUniforms>.stride,
            options: .storageModeShared
        )
        
        blurParamsBuffer = device.makeBuffer(
            length: MemoryLayout<BlurParams>.stride,
            options: .storageModeShared
        )
        
        // Overlay Buffers
        overlayShapeBuffer = device.makeBuffer(length: shapeDataSize, options: .storageModeShared)
        
        overlayGeometryUniformsBuffer = device.makeBuffer(
            length: MemoryLayout<GeometryUniforms>.stride,
            options: .storageModeShared
        )
        
        overlayRenderUniformsBuffer = device.makeBuffer(
            length: MemoryLayout<RenderUniforms>.stride,
            options: .storageModeShared
        )
    }
    
    private func setupSampler() {
        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge
        
        textureSampler = device.makeSamplerState(descriptor: samplerDescriptor)
    }
    
    private func setupTabBar() {
        tabBar = LiquidGlassTabBar(tabs: tabs, settings: settings)
        tabBar.delegate = self
        tabBar.translatesAutoresizingMaskIntoConstraints = false
        
        addSubview(tabBar)
        
        // Создаём constraints с учётом contentInsets
        tabBarLeadingConstraint = tabBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: contentInsets.left)
        tabBarTrailingConstraint = tabBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -contentInsets.right)
        tabBarTopConstraint = tabBar.topAnchor.constraint(equalTo: topAnchor, constant: contentInsets.top)
        tabBarBottomConstraint = tabBar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -contentInsets.bottom)
        
        NSLayoutConstraint.activate([
            tabBarLeadingConstraint!,
            tabBarTrailingConstraint!,
            tabBarTopConstraint!,
            tabBarBottomConstraint!,
        ])
        
        // Убеждаемся что overlay view поверх tabBar
        if overlayMetalView != nil {
            bringSubviewToFront(overlayMetalView)
        }
    }
    
    /// Обновляет constraints таб-бара при изменении contentInsets
    private func updateTabBarConstraints() {
        tabBarLeadingConstraint?.constant = contentInsets.left
        tabBarTrailingConstraint?.constant = -contentInsets.right
        tabBarTopConstraint?.constant = contentInsets.top
        tabBarBottomConstraint?.constant = -contentInsets.bottom
        
        setNeedsLayout()
    }
    
    // MARK: - Intrinsic Content Size
    
    override var intrinsicContentSize: CGSize {
        let tabBarHeight: CGFloat = settings.barHeight
        return CGSize(
            width: UIView.noIntrinsicMetric,
            height: contentInsets.top + tabBarHeight + contentInsets.bottom
        )
    }
    
    // MARK: - Texture Creation
    
    private func createTextures() {
        guard baseMetalView != nil else { return }
        
        let width = Int(baseMetalView.drawableSize.width)
        let height = Int(baseMetalView.drawableSize.height)
        
        guard width > 0, height > 0 else { return }
        
        let newSize = CGSize(width: width, height: height)
        guard newSize != lastTextureSize else { return }
        lastTextureSize = newSize
        
        // Geometry texture
        let geometryDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        geometryDescriptor.usage = [.renderTarget, .shaderRead]
        geometryDescriptor.storageMode = .private
        geometryTexture = device.makeTexture(descriptor: geometryDescriptor)
        
        // Background texture using IOSurface (zero-copy)
        if backgroundCapture == nil {
            backgroundCapture = IOSurfaceBackedTextureCapture()
        }
        backgroundCapture?.resize(width: width, height: height, device: device)
        
        // Blur intermediate texture
        let blurIntermediateDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        blurIntermediateDescriptor.usage = [.shaderRead, .shaderWrite]
        blurIntermediateDescriptor.storageMode = .private
        blurIntermediateTexture = device.makeTexture(descriptor: blurIntermediateDescriptor)
        
        // Blurred background texture
        let blurredDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        blurredDescriptor.usage = [.shaderRead, .shaderWrite]
        blurredDescriptor.storageMode = .private
        blurredBackgroundTexture = device.makeTexture(descriptor: blurredDescriptor)
        
        // Base result texture (результат base glass рендеринга для overlay)
        let baseResultDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: baseMetalView.colorPixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        baseResultDescriptor.usage = [.renderTarget, .shaderRead]
        baseResultDescriptor.storageMode = .private
        baseResultTexture = device.makeTexture(descriptor: baseResultDescriptor)
        
        // Overlay geometry texture
        let overlayGeometryDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        overlayGeometryDescriptor.usage = [.renderTarget, .shaderRead]
        overlayGeometryDescriptor.storageMode = .private
        overlayGeometryTexture = device.makeTexture(descriptor: overlayGeometryDescriptor)
        
        // Buttons texture using IOSurface (zero-copy)
        if buttonsCapture == nil {
            buttonsCapture = IOSurfaceBackedTextureCapture()
        }
        buttonsCapture?.resize(width: width, height: height, device: device)
        
        // Tinted buttons texture using IOSurface (zero-copy)
        if tintedButtonsCapture == nil {
            tintedButtonsCapture = IOSurfaceBackedTextureCapture()
        }
        tintedButtonsCapture?.resize(width: width, height: height, device: device)
        
        // Composite texture (GPU only) - baseResultTexture + tintedButtonsTexture
        let compositeDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: baseMetalView.colorPixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        compositeDescriptor.usage = [.renderTarget, .shaderRead]
        compositeDescriptor.storageMode = .private
        compositeTexture = device.makeTexture(descriptor: compositeDescriptor)
        
        // Mark backgrounds as needing update
        needsBackgroundUpdate = true
        needsButtonsUpdate = true
    }
    
    // MARK: - Background Capture
    
    /// Запрашивает обновление background текстуры
    /// Вызывайте этот метод при изменении контента под таб-баром (например, при скролле)
    public func setNeedsBackgroundUpdate() {
        needsBackgroundUpdate = true
    }
    
    private func captureBackgroundIfNeeded() {
        guard needsBackgroundUpdate else { return }
        needsBackgroundUpdate = false
        captureBackground()
    }
    
    
    
    /// Captures the background using IOSurface-backed zero-copy rendering.
    /// The IOSurface memory is shared between Core Graphics and Metal.
    private func captureBackground() {
        guard let backgroundCapture = backgroundCapture,
              let superview = superview else { return }
        
        let scale = UIScreen.main.scale
        
        // Render directly into the IOSurface (zero-copy to Metal texture)
        backgroundCapture.render(
            superview.layer,
            in: frame,
            scale: scale,
            hidingViews: [self]
        )
    }
    
    // MARK: - Buttons Capture (для композита в линзе)
    
    private func captureButtonsIfNeeded() {
        guard needsButtonsUpdate else { return }
        needsButtonsUpdate = false
        captureButtons()
        captureTintedButtons()
    }
    
    /// Captures the tab bar buttons using IOSurface-backed zero-copy rendering.
    private func captureButtons() {
        guard let buttonsCapture = buttonsCapture,
              let tabBar = tabBar else { return }
        
        let scale = UIScreen.main.scale
        
        // Render tabBar layer into IOSurface with offset to match its position in parent view
        buttonsCapture.render(
            tabBar.layer,
            in: CGRect(
                origin: CGPoint(x: -tabBar.frame.origin.x, y: -tabBar.frame.origin.y),
                size: tabBar.bounds.size
            ),
            scale: scale
        )
    }
    
    /// Captures the tab bar buttons with tint color using IOSurface-backed zero-copy rendering.
    private func captureTintedButtons() {
        guard let tintedButtonsCapture = tintedButtonsCapture,
              let tabBar = tabBar else { return }
        
        // Temporarily tint all buttons
        tabBar.setAllButtonsTinted(true)
        
        let scale = UIScreen.main.scale
        
        // Render tinted tabBar layer into IOSurface with offset to match its position
        tintedButtonsCapture.render(
            tabBar.layer,
            in: CGRect(
                origin: CGPoint(x: -tabBar.frame.origin.x, y: -tabBar.frame.origin.y),
                size: tabBar.bounds.size
            ),
            scale: scale
        )
        
        // Restore button colors
        tabBar.setAllButtonsTinted(false)
    }
    
    // MARK: - Shape Data Update
    
    private func updateShapesFromTabBar() {
        guard baseMetalView != nil else { return }
        shapes = baseLayerShapes
        updateShapeBuffer()
        updateUniforms()
    }
    
    private func updateShapeBuffer() {
        var shapeData: [Float] = []
        for shape in shapes {
            shapeData.append(contentsOf: shape.asFloatArray)
        }
        
        while shapeData.count < kMaxShapes * kFloatsPerShape {
            shapeData.append(0)
        }
        
        _ = shapeData.withUnsafeBytes { ptr in
            memcpy(shapeDataBuffer.contents(), ptr.baseAddress!, ptr.count)
        }
    }
    
    private func updateUniforms() {
        guard baseMetalView != nil else { return }
        
        let width = Float(baseMetalView.drawableSize.width)
        let height = Float(baseMetalView.drawableSize.height)
        let size = SIMD2<Float>(width, height)
        
        let containerGlass = settings.containerGlass
        
        var geometryUniforms = GeometryUniforms(
            size: size,
            refractiveIndex: containerGlass.refractiveIndex,
            thickness: containerGlass.effectiveThickness,
            blend: containerGlass.blend,
            numShapes: shapes.count
        )
        memcpy(
            geometryUniformsBuffer.contents(),
            &geometryUniforms,
            MemoryLayout<GeometryUniforms>.stride
        )
        
        var renderUniforms = RenderUniforms(
            size: size,
            geometryOffset: .zero,
            geometrySize: size,
            glassColor: containerGlass.effectiveGlassColor,
            refractiveIndex: containerGlass.refractiveIndex,
            chromaticAberration: containerGlass.effectiveChromaticAberration,
            thickness: containerGlass.effectiveThickness,
            lightIntensity: containerGlass.effectiveLightIntensity,
            ambientStrength: containerGlass.effectiveAmbientStrength,
            saturation: containerGlass.effectiveSaturation,
            blur: containerGlass.effectiveBlur,
            lightDirection: containerGlass.lightDirection,
            shadowRadius: containerGlass.effectiveShadowRadius,
            shadowOpacity: containerGlass.effectiveShadowOpacity,
            shadowOffset: containerGlass.effectiveShadowOffset,
            shadowSpread: containerGlass.effectiveShadowSpread,
            shadowSoftness: containerGlass.effectiveShadowSoftness,
            shadowSampleQuality: Float(containerGlass.shadowSampleQuality),
            numShapes: Float(shapes.count),
            blend: containerGlass.blend
        )
        memcpy(
            renderUniformsBuffer.contents(),
            &renderUniforms,
            MemoryLayout<RenderUniforms>.stride
        )
        
        updateOverlayUniforms(size: size)
    }
    
    private func updateOverlayUniforms(size: SIMD2<Float>) {
        var indicatorGlass = settings.indicatorGlass
        
        // Apply indicator visibility to glass settings
        indicatorGlass = indicatorGlass.copyWith(visibility: Float(indicatorVisibility))
        
        var overlayGeometryUniforms = GeometryUniforms(
            size: size,
            refractiveIndex: indicatorGlass.refractiveIndex,
            thickness: indicatorGlass.effectiveThickness,
            blend: indicatorGlass.blend,
            numShapes: overlayShapes.count
        )
        memcpy(
            overlayGeometryUniformsBuffer.contents(),
            &overlayGeometryUniforms,
            MemoryLayout<GeometryUniforms>.stride
        )
        
        // Calculate lens center from first overlay shape (in UV coordinates 0-1)
        var lensCenter = SIMD2<Float>(0.5, 0.5) // Default to center
        if let firstShape = overlayShapes.first {
            // Convert pixel coordinates to UV coordinates
            lensCenter = SIMD2<Float>(
                firstShape.centerX / size.x,
                firstShape.centerY / size.y
            )
        }
        
        // Calculate neutral center (center of selected tab) for parallax compensation
        var neutralCenter = SIMD2<Float>(0.5, lensCenter.y) // Default to center X, same Y as lens
        if let tabBar = tabBar, tabs.count > 0, let overlayView = overlayMetalView {
            let selectedIndex = tabBar.selectedIndex
            let tabCount = tabs.count
            
            // Get container frame in overlayMetalView coordinates
            let containerFrame = tabBar.getContainerFrame(in: overlayView)
            let tabWidth = containerFrame.width / CGFloat(tabCount)
            let selectedTabCenterX = containerFrame.minX + (CGFloat(selectedIndex) + 0.5) * tabWidth
            
            // Convert to UV coordinates (0-1) based on overlayMetalView size
            neutralCenter = SIMD2<Float>(
                Float(selectedTabCenterX) / size.x,
                lensCenter.y // Same Y as lens
            )
        }
        
        var overlayRenderUniforms = RenderUniforms(
            size: size,
            geometryOffset: .zero,
            geometrySize: size,
            glassColor: indicatorGlass.effectiveGlassColor,
            refractiveIndex: indicatorGlass.refractiveIndex,
            chromaticAberration: indicatorGlass.effectiveChromaticAberration,
            thickness: indicatorGlass.effectiveThickness,
            lightIntensity: indicatorGlass.effectiveLightIntensity,
            ambientStrength: indicatorGlass.effectiveAmbientStrength,
            saturation: indicatorGlass.effectiveSaturation,
            blur: 0,
            lightDirection: indicatorGlass.lightDirection,
            shadowRadius: indicatorGlass.effectiveShadowRadius,
            shadowOpacity: indicatorGlass.effectiveShadowOpacity,
            shadowOffset: indicatorGlass.effectiveShadowOffset,
            shadowSpread: indicatorGlass.effectiveShadowSpread,
            shadowSoftness: indicatorGlass.effectiveShadowSoftness,
            shadowSampleQuality: Float(indicatorGlass.shadowSampleQuality),
            numShapes: Float(overlayShapes.count),
            blend: indicatorGlass.blend,
            magnification: indicatorGlass.magnification,
            parallaxCompensation: indicatorGlass.parallaxCompensation,
            lensCenter: lensCenter,
            neutralCenter: neutralCenter,
            lensGradientEnabled: indicatorGlass.lensGradientEnabled,
            lensGradientGrayValue: indicatorGlass.lensGradientGrayValue,
            lensGradientIntensity: indicatorGlass.lensGradientIntensity,
            lensGradientStart: indicatorGlass.lensGradientStart,
            lensGradientEnd: indicatorGlass.lensGradientEnd
        )
        memcpy(
            overlayRenderUniformsBuffer.contents(),
            &overlayRenderUniforms,
            MemoryLayout<RenderUniforms>.stride
        )
    }
    
    /// Настройки по умолчанию для линзы-индикатора
    public static func defaultIndicatorGlassSettings() -> TabBarIndicatorGlassSettings {
        return .default
    }
    
    /// Настройки по умолчанию для контейнера таб-бара
    public static func defaultContainerGlassSettings() -> TabBarContainerGlassSettings {
        return .default
    }
    
    private func updateOverlayShapeBuffer() {
        if !overlayShapes.isEmpty {
            var floatData: [Float] = []
            for shape in overlayShapes {
                floatData.append(contentsOf: shape.asFloatArray)
            }
            
            while floatData.count < kMaxShapes * kFloatsPerShape {
                floatData.append(0)
            }
            
            let dataSize = floatData.count * MemoryLayout<Float>.stride
            if dataSize <= overlayShapeBuffer.length {
                memcpy(overlayShapeBuffer.contents(), &floatData, dataSize)
            }
        }
    }
    
    // MARK: - Public Methods
    
    /// Устанавливает табы
    public func setTabs(_ newTabs: [LiquidGlassTab]) {
        tabs = newTabs
        tabBar?.setTabs(newTabs)
    }
    
    // MARK: - Lifecycle
    
    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        
        if superview != nil {
            setupMetalIfNeeded()
            createTextures()
            setNeedsBackgroundUpdate()
        }
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        
        if isMetalSetup {
            createTextures()
            setNeedsBackgroundUpdate()
            updateShapesFromTabBar()
            
            // Убеждаемся что overlay view поверх tabBar
            bringSubviewToFront(overlayMetalView)
        }
    }
}

// MARK: - MTKViewDelegate

extension LiquidGlassTabBarView: MTKViewDelegate {
    
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        createTextures()
        setNeedsBackgroundUpdate()
        updateShapesFromTabBar()
    }
    
    func draw(in view: MTKView) {
        // Определяем какой view рендерится по tag
        if view.tag == 1 {
            drawBase(in: view)
        } else if view.tag == 2 {
            drawOverlay(in: view)
        }
    }
    
    // MARK: - Base Layer Rendering
    
    /// Рендерит base glass (контейнер таб-бара, extra button)
    private func drawBase(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let geometryTexture = geometryTexture,
              let backgroundTexture = backgroundCapture?.texture,
              let blurIntermediateTexture = blurIntermediateTexture,
              let blurredBackgroundTexture = blurredBackgroundTexture,
              let baseResultTexture = baseResultTexture else {
            return
        }
        
        captureBackgroundIfNeeded()
        updateUniforms()
        
        let effectiveBlur = settings.containerGlass.effectiveBlur
        let width = Int(baseMetalView.drawableSize.width)
        let height = Int(baseMetalView.drawableSize.height)
        
        // PASS 0: Blur Pass
        if effectiveBlur > 0.01 {
            var blurParams = BlurParams(sigma: effectiveBlur, textureSize: (width, height))
            memcpy(blurParamsBuffer.contents(), &blurParams, MemoryLayout<BlurParams>.stride)
            
            let threadGroupSize = MTLSize(width: 16, height: 16, depth: 1)
            let threadGroups = MTLSize(
                width: (width + threadGroupSize.width - 1) / threadGroupSize.width,
                height: (height + threadGroupSize.height - 1) / threadGroupSize.height,
                depth: 1
            )
            
            if let computeEncoder = commandBuffer.makeComputeCommandEncoder() {
                computeEncoder.setComputePipelineState(blurHorizontalPipelineState)
                computeEncoder.setTexture(backgroundTexture, index: 0)
                computeEncoder.setTexture(blurIntermediateTexture, index: 1)
                computeEncoder.setBuffer(blurParamsBuffer, offset: 0, index: 0)
                computeEncoder.dispatchThreadgroups(threadGroups, threadsPerThreadgroup: threadGroupSize)
                computeEncoder.endEncoding()
            }
            
            if let computeEncoder = commandBuffer.makeComputeCommandEncoder() {
                computeEncoder.setComputePipelineState(blurVerticalPipelineState)
                computeEncoder.setTexture(blurIntermediateTexture, index: 0)
                computeEncoder.setTexture(blurredBackgroundTexture, index: 1)
                computeEncoder.setBuffer(blurParamsBuffer, offset: 0, index: 0)
                computeEncoder.dispatchThreadgroups(threadGroups, threadsPerThreadgroup: threadGroupSize)
                computeEncoder.endEncoding()
            }
        }
        
        // PASS 1: Base Geometry Pass
        let baseGeometryPassDescriptor = MTLRenderPassDescriptor()
        baseGeometryPassDescriptor.colorAttachments[0].texture = geometryTexture
        baseGeometryPassDescriptor.colorAttachments[0].loadAction = .clear
        baseGeometryPassDescriptor.colorAttachments[0].storeAction = .store
        baseGeometryPassDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: baseGeometryPassDescriptor) {
            encoder.setRenderPipelineState(geometryPipelineState)
            encoder.setFragmentBuffer(geometryUniformsBuffer, offset: 0, index: 0)
            encoder.setFragmentBuffer(shapeDataBuffer, offset: 0, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        
        // PASS 2: Base Glass Render → baseResultTexture (для overlay)
        let baseResultPassDescriptor = MTLRenderPassDescriptor()
        baseResultPassDescriptor.colorAttachments[0].texture = baseResultTexture
        baseResultPassDescriptor.colorAttachments[0].loadAction = .clear
        baseResultPassDescriptor.colorAttachments[0].storeAction = .store
        baseResultPassDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: baseResultPassDescriptor) {
            encoder.setRenderPipelineState(backgroundPipelineState)
            encoder.setFragmentTexture(backgroundTexture, index: 0)
            encoder.setFragmentSamplerState(textureSampler, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            
            encoder.setRenderPipelineState(finalRenderPipelineState)
            encoder.setFragmentBuffer(renderUniformsBuffer, offset: 0, index: 0)
            encoder.setFragmentBuffer(shapeDataBuffer, offset: 0, index: 1)
            encoder.setFragmentTexture(geometryTexture, index: 1)
            encoder.setFragmentTexture(effectiveBlur > 0.01 ? blurredBackgroundTexture : backgroundTexture, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        
        // PASS 3: Render glass + shadow directly to drawable (без background!)
        // Background НЕ рисуется — view прозрачный, виден реальный контент под ним
        // Glass эффект с тенью рисуется поверх прозрачного фона
        guard let finalPassDescriptor = view.currentRenderPassDescriptor else { return }
        
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: finalPassDescriptor) {
            // Рисуем ТОЛЬКО glass эффект с тенью (без background)
            encoder.setRenderPipelineState(finalRenderPipelineState)
            encoder.setFragmentSamplerState(textureSampler, index: 0)
            encoder.setFragmentBuffer(renderUniformsBuffer, offset: 0, index: 0)
            encoder.setFragmentBuffer(shapeDataBuffer, offset: 0, index: 1)
            encoder.setFragmentTexture(geometryTexture, index: 1)
            encoder.setFragmentTexture(effectiveBlur > 0.01 ? blurredBackgroundTexture : backgroundTexture, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        
        // PASS 4: Create composite (baseResultTexture + tintedButtonsTexture) для линзы
        captureButtonsIfNeeded()
        
        // Get tinted buttons texture from IOSurface capture
        let tintedButtonsTexture = tintedButtonsCapture?.texture
        
        if let compositeTexture = compositeTexture, let tintedButtonsTexture = tintedButtonsTexture {
            let compositePassDescriptor = MTLRenderPassDescriptor()
            compositePassDescriptor.colorAttachments[0].texture = compositeTexture
            compositePassDescriptor.colorAttachments[0].loadAction = .clear
            compositePassDescriptor.colorAttachments[0].storeAction = .store
            compositePassDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            
            if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: compositePassDescriptor) {
                // Рисуем baseResultTexture как фон
                encoder.setRenderPipelineState(backgroundPipelineState)
                encoder.setFragmentTexture(baseResultTexture, index: 0)
                encoder.setFragmentSamplerState(textureSampler, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                
                // Рисуем tintedButtonsTexture поверх с alpha blending (кнопки в tint color)
                encoder.setFragmentTexture(tintedButtonsTexture, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                encoder.endEncoding()
            }
        }
        
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
    
    // MARK: - Overlay Layer Rendering
    
    /// Рендерит линзу-индикатор поверх кнопок с glass-on-glass эффектом
    private func drawOverlay(in view: MTKView) {
        guard hasOverlayShapes else {
            // Если нет overlay shapes, просто очищаем
            guard let drawable = view.currentDrawable,
                  let commandBuffer = commandQueue.makeCommandBuffer(),
                  let finalPassDescriptor = view.currentRenderPassDescriptor else { return }
            
            if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: finalPassDescriptor) {
                encoder.endEncoding()
            }
            
            commandBuffer.present(drawable)
            commandBuffer.commit()
            return
        }
        
        guard let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let compositeTexture = compositeTexture,
              let overlayGeometryTexture = overlayGeometryTexture else {
            return
        }
        
        let width = Int(overlayMetalView.drawableSize.width)
        let height = Int(overlayMetalView.drawableSize.height)
        
        guard width > 0, height > 0 else { return }
        
        // PASS 1: Overlay Geometry Pass
        let overlayGeometryPassDescriptor = MTLRenderPassDescriptor()
        overlayGeometryPassDescriptor.colorAttachments[0].texture = overlayGeometryTexture
        overlayGeometryPassDescriptor.colorAttachments[0].loadAction = .clear
        overlayGeometryPassDescriptor.colorAttachments[0].storeAction = .store
        overlayGeometryPassDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: overlayGeometryPassDescriptor) {
            encoder.setRenderPipelineState(geometryPipelineState)
            encoder.setFragmentBuffer(overlayGeometryUniformsBuffer, offset: 0, index: 0)
            encoder.setFragmentBuffer(overlayShapeBuffer, offset: 0, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        
        // PASS 2: Overlay Glass Final Render (линза поверх base glass + кнопок)
        guard let finalPassDescriptor = view.currentRenderPassDescriptor else { return }
        
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: finalPassDescriptor) {
            // Рисуем ТОЛЬКО линзу - шейдер сам обработает прозрачность вне области линзы
            encoder.setRenderPipelineState(finalRenderPipelineState)
            encoder.setFragmentBuffer(overlayRenderUniformsBuffer, offset: 0, index: 0)
            encoder.setFragmentBuffer(overlayShapeBuffer, offset: 0, index: 1)
            // Устанавливаем compositeTexture (base glass + кнопки) на ОБА индекса для refraction
            encoder.setFragmentTexture(compositeTexture, index: 0)        // для non-blur пути
            encoder.setFragmentTexture(overlayGeometryTexture, index: 1)  // geometry
            encoder.setFragmentTexture(compositeTexture, index: 2)        // для blur пути
            encoder.setFragmentSamplerState(textureSampler, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}

// MARK: - LiquidGlassTabBarDelegate

extension LiquidGlassTabBarView: LiquidGlassTabBarDelegate {
    
    func tabBar(_ tabBar: LiquidGlassTabBar, didSelectTab index: Int) {
        needsButtonsUpdate = true
        delegate?.tabBarView(self, didSelectTab: index)
    }
    
    func tabBarDidTapExtraButton(_ tabBar: LiquidGlassTabBar) {
        delegate?.tabBarViewDidTapExtraButton(self)
    }
    
    func tabBar(_ tabBar: LiquidGlassTabBar, didUpdateShapes shapes: [LiquidGlassShape]) {
        // Legacy method - не используется
    }
    
    func tabBar(_ tabBar: LiquidGlassTabBar, didUpdateBaseShapes baseShapes: [LiquidGlassShape], overlayShapes: [LiquidGlassShape], indicatorVisibility: CGFloat) {
        self.baseLayerShapes = baseShapes
        self.overlayShapes = overlayShapes
        self.indicatorVisibility = indicatorVisibility
        self.shapes = baseShapes
        
        needsButtonsUpdate = true
        updateOverlayShapeBuffer()
        updateShapesFromTabBar()
    }
}
