//
//  LiquidGlassSliderView.swift
//  MetalPlaygroud
//
//  Self-contained UIView с Metal liquid glass линзой для слайдера.
//  Линза появляется при drag gesture на слайдере.
//

import UIKit
import Metal
import MetalKit

// MARK: - Delegate Protocol

/// Делегат для получения событий от LiquidGlassSliderView
protocol LiquidGlassSliderViewDelegate: AnyObject {
    /// Вызывается при изменении значения слайдера
    func sliderView(_ view: LiquidGlassSliderView, didChangeValue value: Float)
    
    /// Вызывается при начале взаимодействия
    func sliderViewDidBeginInteraction(_ view: LiquidGlassSliderView)
    
    /// Вызывается при завершении взаимодействия
    func sliderViewDidEndInteraction(_ view: LiquidGlassSliderView)
}

extension LiquidGlassSliderViewDelegate {
    func sliderViewDidBeginInteraction(_ view: LiquidGlassSliderView) {}
    func sliderViewDidEndInteraction(_ view: LiquidGlassSliderView) {}
}

// MARK: - LiquidGlassSliderView

/// Self-contained UIView с Metal liquid glass эффектом линзы для слайдера.
/// Линза появляется при начале drag и исчезает при отпускании.
final class LiquidGlassSliderView: UIView {
    
    // MARK: - Metal Properties
    
    private var metalView: MTKView!
    private var device: MTLDevice!
    private var commandQueue: MTLCommandQueue!
    
    // MARK: - Pipeline States
    
    private var geometryPipelineState: MTLRenderPipelineState!
    private var finalRenderPipelineState: MTLRenderPipelineState!
    private var backgroundPipelineState: MTLRenderPipelineState!
    
    // MARK: - Blur Compute Pipeline States
    
    private var blurHorizontalPipelineState: MTLComputePipelineState!
    private var blurVerticalPipelineState: MTLComputePipelineState!
    
    // MARK: - Textures
    
    private var geometryTexture: MTLTexture!
    private var backgroundTexture: MTLTexture!
    private var blurIntermediateTexture: MTLTexture!
    private var blurredBackgroundTexture: MTLTexture!
    
    // MARK: - Buffers
    
    private var shapeDataBuffer: MTLBuffer!
    private var geometryUniformsBuffer: MTLBuffer!
    private var renderUniformsBuffer: MTLBuffer!
    private var blurParamsBuffer: MTLBuffer!
    
    // MARK: - Sampler
    
    private var textureSampler: MTLSamplerState!
    
    // MARK: - UI Components
    
    private var slider: LiquidGlassSlider!
    
    // MARK: - Shape Data
    
    private var lensShape: LiquidGlassShape?
    private var lensVisibility: CGFloat = 0
    
    // MARK: - Public Configuration
    
    /// Настройки линзы слайдера (layout + glass + stretch)
    public var lensSettings: SliderLensSettings = .default {
        didSet {
            // Sync lens size and corner radius to slider
            slider?.lensSize = lensSettings.lensSize
            slider?.lensCornerRadius = lensSettings.lensCornerRadius
            slider?.stretchSettings = lensSettings.stretchSettings
            if metalView != nil {
                updateUniforms()
            }
        }
    }
    
    /// Значение слайдера
    public var value: Float {
        get { slider?.value ?? 0.5 }
        set { slider?.value = newValue }
    }

    /// Минимальное значение
    public var minimumValue: Float {
        get { slider?.minimumValue ?? 0 }
        set { slider?.minimumValue = newValue }
    }
    
    /// Максимальное значение
    public var maximumValue: Float {
        get { slider?.maximumValue ?? 1 }
        set { slider?.maximumValue = newValue }
    }
    
    /// Цвет дорожки
    public var trackColor: UIColor {
        get { slider?.trackColor ?? .clear }
        set { slider?.trackColor = newValue }
    }
    
    /// Высота дорожки
    public var trackHeight: CGFloat {
        get { slider?.trackHeight ?? 0 }
        set { slider?.trackHeight = newValue }
    }
    
    /// Размер ползунка
    public var thumbSize: CGSize {
        get { CGSize(width: slider?.thumbWidth ?? 0, height: slider?.thumbHeight ?? 0) }
        set {
            slider?.thumbWidth = newValue.width
            slider?.thumbHeight = newValue.height
        }
    }
    
    /// Цвет заливки прогресса
    public var fillColor: UIColor {
        get { slider?.fillColor ?? .systemBlue }
        set { slider?.fillColor = newValue }
    }
    
    /// Размер линзы
    public var lensSize: CGSize {
        get { lensSettings.lensSize }
        set { lensSettings = lensSettings.copyWith(lensSize: newValue) }
    }
    
    /// Радиус скругления линзы
    public var lensCornerRadius: CGFloat {
        get { lensSettings.lensCornerRadius }
        set { lensSettings = lensSettings.copyWith(lensCornerRadius: newValue) }
    }
    
    /// Коллбеки взаимодействия
    public weak var delegate: LiquidGlassSliderViewDelegate?
    
    public var onInteractionBegan: (() -> Void)?
    public var onInteractionEnded: (() -> Void)?
    
    // MARK: - Delegate
    
    private weak var panGesture: UIPanGestureRecognizer?
    private weak var tapGesture: UITapGestureRecognizer?
    
    private var isInteracting = false
    
    // MARK: - State
    
    private var isMetalSetup = false
    private var needsBackgroundUpdate = true
    private var lastTextureSize: CGSize = .zero
    
    // MARK: - Initialization
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }
    
    private func commonInit() {
        backgroundColor = .clear
        clipsToBounds = false
    }
    
    // MARK: - Setup
    
    private func setupMetalIfNeeded() {
        guard !isMetalSetup else { return }
        guard superview != nil else { return }
        
        setupMetal()
        setupMetalView()
        setupPipeline()
        setupSampler()
        setupBuffers()
        setupSlider()
        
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
    
    private func setupMetalView() {
        metalView = MTKView(frame: bounds, device: device)
        metalView.colorPixelFormat = .bgra8Unorm
        metalView.clearColor = MTLClearColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
        metalView.isOpaque = false
        metalView.delegate = self
        metalView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        metalView.isUserInteractionEnabled = false
        
        // Metal view поверх слайдера
        addSubview(metalView)
    }
    
    private func setupPipeline() {
        let mainBundle = Bundle(for: LiquidGlassSwitchView.self)
        guard
            let bundlePath = mainBundle.path(forResource: "DisplayMetalBundle", ofType: "bundle"),
            let bundle = Bundle(path: bundlePath),
            let library = try? device.makeDefaultLibrary(bundle: bundle)
        else {
            fatalError("Could not load Display metal library")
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
        finalDescriptor.colorAttachments[0].pixelFormat = metalView.colorPixelFormat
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
        backgroundDescriptor.colorAttachments[0].pixelFormat = metalView.colorPixelFormat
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
    }
    
    private func setupSampler() {
        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge
        
        textureSampler = device.makeSamplerState(descriptor: samplerDescriptor)
    }
    
    private func setupSlider() {
        slider = LiquidGlassSlider()
//        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.lensDelegate = self
        slider.lensSize = lensSettings.lensSize
        slider.lensCornerRadius = lensSettings.lensCornerRadius
        slider.stretchSettings = lensSettings.stretchSettings
        slider.addTarget(self, action: #selector(sliderValueChanged), for: .valueChanged)
        
        // Вставляем слайдер под Metal view
        insertSubview(slider, at: 0)
        
//        NSLayoutConstraint.activate([
//            slider.leadingAnchor.constraint(equalTo: leadingAnchor),
//            slider.trailingAnchor.constraint(equalTo: trailingAnchor),
//            slider.topAnchor.constraint(equalTo: topAnchor),
//            slider.bottomAnchor.constraint(equalTo: bottomAnchor),
//        ])
        
        setupGestureForwarding()
    }
    
    private func setupGestureForwarding() {
        guard let gestures = slider.gestureRecognizers else { return }
        
        for gesture in gestures {
            if let panGesture = gesture as? UIPanGestureRecognizer {
                self.panGesture = panGesture
                panGesture.addTarget(self, action: #selector(handleSliderPan(_:)))
            } else if let tapGesture = gesture as? UITapGestureRecognizer, tapGesture.numberOfTapsRequired == 1 {
                self.tapGesture = tapGesture
                tapGesture.addTarget(self, action: #selector(handleSliderTap(_:)))
            }
        }
    }
    
    // MARK: - Actions
    
    @objc private func sliderValueChanged() {
        delegate?.sliderView(self, didChangeValue: slider.value)
    }
    
    @objc private func handleSliderPan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            notifyInteractionBegan()
        case .ended, .cancelled, .failed:
            notifyInteractionEnded()
        default:
            break
        }
    }
    
    @objc private func handleSliderTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        notifyInteractionBegan()
        notifyInteractionEnded()
    }
    
    public func thumbFrame(in view: UIView? = nil) -> CGRect? {
        guard let slider else { return nil }
        return slider.getThumbFrame(in: view ?? self)
    }
    
    public func setThumbHidden(_ hidden: Bool) {
        slider?.setThumbHidden(hidden)
    }
    
    public func setTapEnabled(_ enabled: Bool) {
        tapGesture?.isEnabled = enabled
    }
    
    public func setPanEnabled(_ enabled: Bool) {
        panGesture?.isEnabled = enabled
    }
    
    public var tapGestureRecognizer: UITapGestureRecognizer? {
        tapGesture
    }
    
    private func notifyInteractionBegan() {
        guard !isInteracting else { return }
        isInteracting = true
        onInteractionBegan?()
        delegate?.sliderViewDidBeginInteraction(self)
    }
    
    private func notifyInteractionEnded() {
        guard isInteracting else { return }
        isInteracting = false
        onInteractionEnded?()
        delegate?.sliderViewDidEndInteraction(self)
    }
    
    // MARK: - Texture Creation
    
    private func createTextures() {
        guard metalView != nil else { return }
        
        let width = Int(metalView.drawableSize.width)
        let height = Int(metalView.drawableSize.height)
        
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
        
        // Background texture (snapshot superview)
        let backgroundDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        backgroundDescriptor.usage = [.shaderRead]
        backgroundDescriptor.storageMode = .shared
        backgroundTexture = device.makeTexture(descriptor: backgroundDescriptor)
        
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
        
        needsBackgroundUpdate = true
    }
    
    // MARK: - Background Capture
    
    public func setNeedsBackgroundUpdate() {
        needsBackgroundUpdate = true
    }
    
    private func captureBackgroundIfNeeded() {
        guard needsBackgroundUpdate else { return }
        needsBackgroundUpdate = false
        captureBackground()
    }
    
    private func captureBackground() {
        guard let backgroundTexture = backgroundTexture,
              let superview = superview else { return }
        
        let scale = UIScreen.main.scale
        let width = Int(metalView.drawableSize.width)
        let height = Int(metalView.drawableSize.height)
        
        guard width > 0, height > 0 else { return }
        
        let frameInSuperview = convert(frame, to: window!)
        
        // Скрываем только metalView, а не весь view (чтобы слайдер остался на snapshot)
        let previousMetalViewAlpha = metalView.alpha
        metalView.alpha = 0
        
        // Скрываем thumb перед snapshot (чтобы линза показывала фон под thumb)
        slider.setThumbHidden(true)
        
        UIGraphicsBeginImageContextWithOptions(
            CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale),
            false,
            scale
        )
        
        guard let context = UIGraphicsGetCurrentContext() else {
            UIGraphicsEndImageContext()
            metalView.alpha = previousMetalViewAlpha
            slider.setThumbHidden(false)
            return
        }
        
        context.translateBy(x: -frameInSuperview.origin.x, y: -frameInSuperview.origin.y)
        superview.window!.layer.render(in: context)
        
        metalView.alpha = previousMetalViewAlpha
        slider.setThumbHidden(false)
        
        guard let image = UIGraphicsGetImageFromCurrentImageContext(),
              let cgImage = image.cgImage else {
            UIGraphicsEndImageContext()
            return
        }
        
        UIGraphicsEndImageContext()
        
        let bytesPerRow = cgImage.bytesPerRow
        let region = MTLRegion(origin: MTLOrigin(x: 0, y: 0, z: 0),
                               size: MTLSize(width: width, height: height, depth: 1))
        
        guard let dataProvider = cgImage.dataProvider,
              let data = dataProvider.data,
              let bytes = CFDataGetBytePtr(data) else {
            return
        }
        
        backgroundTexture.replace(region: region, mipmapLevel: 0, withBytes: bytes, bytesPerRow: bytesPerRow)
    }
    
    // MARK: - Uniforms Update
    
    private func updateUniforms() {
        guard metalView != nil else { return }
        
        let width = Float(metalView.drawableSize.width)
        let height = Float(metalView.drawableSize.height)
        let size = SIMD2<Float>(width, height)
        
        let settings = lensSettings.copyWith(visibility: Float(lensVisibility))
        
        let numShapes = lensShape != nil ? 1 : 0
        
        var geometryUniforms = GeometryUniforms(
            size: size,
            refractiveIndex: settings.refractiveIndex,
            thickness: settings.effectiveThickness,
            blend: settings.blend,
            numShapes: numShapes
        )
        memcpy(
            geometryUniformsBuffer.contents(),
            &geometryUniforms,
            MemoryLayout<GeometryUniforms>.stride
        )
        
        // Calculate lens center from lensShape (in UV coordinates 0-1)
        var lensCenter = SIMD2<Float>(0.5, 0.5) // Default to center
        if let shape = lensShape {
            // Convert pixel coordinates to UV coordinates
            lensCenter = SIMD2<Float>(
                shape.centerX / size.x,
                shape.centerY / size.y
            )
        }
        
        // Calculate neutral center (center of slider horizontally, same Y as lens)
        let neutralCenter = SIMD2<Float>(0.5, lensCenter.y) // Center X, same Y as lens
        
        var renderUniforms = RenderUniforms(
            size: size,
            geometryOffset: .zero,
            geometrySize: size,
            glassColor: settings.effectiveGlassColor,
            refractiveIndex: settings.refractiveIndex,
            chromaticAberration: settings.effectiveChromaticAberration,
            thickness: settings.effectiveThickness,
            lightIntensity: settings.effectiveLightIntensity,
            ambientStrength: settings.effectiveAmbientStrength,
            saturation: settings.effectiveSaturation,
            blur: settings.effectiveBlur,
            lightDirection: settings.lightDirection,
            shadowRadius: settings.effectiveShadowRadius,
            shadowOpacity: settings.effectiveShadowOpacity,
            shadowOffset: settings.effectiveShadowOffset,
            shadowSpread: settings.effectiveShadowSpread,
            shadowSoftness: settings.effectiveShadowSoftness,
            shadowSampleQuality: Float(settings.shadowSampleQuality),
            numShapes: Float(numShapes),
            blend: settings.blend,
            magnification: settings.magnification,
            parallaxCompensation: settings.parallaxCompensation,
            lensCenter: lensCenter,
            neutralCenter: neutralCenter,
            lensGradientEnabled: settings.lensGradientEnabled,
            lensGradientGrayValue: settings.lensGradientGrayValue,
            lensGradientIntensity: settings.lensGradientIntensity,
            lensGradientStart: settings.lensGradientStart,
            lensGradientEnd: settings.lensGradientEnd,
            highlightColor: settings.highlightColor
        )
        memcpy(
            renderUniformsBuffer.contents(),
            &renderUniforms,
            MemoryLayout<RenderUniforms>.stride
        )
    }
    
    private func updateShapeBuffer() {
        guard let shape = lensShape else {
            // Clear buffer
            var emptyData = [Float](repeating: 0, count: kMaxShapes * kFloatsPerShape)
            memcpy(shapeDataBuffer.contents(), &emptyData, emptyData.count * MemoryLayout<Float>.stride)
            return
        }
        
        var shapeData = shape.asFloatArray
        while shapeData.count < kMaxShapes * kFloatsPerShape {
            shapeData.append(0)
        }
        
        _ = shapeData.withUnsafeBytes { ptr in
            memcpy(shapeDataBuffer.contents(), ptr.baseAddress!, ptr.count)
        }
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
        
        slider.frame = bounds
        
        if isMetalSetup {
            createTextures()
            setNeedsBackgroundUpdate()
            
            // Metal view поверх слайдера
            bringSubviewToFront(metalView)
        }
    }
}

// MARK: - MTKViewDelegate

extension LiquidGlassSliderView: MTKViewDelegate {
    
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        createTextures()
        setNeedsBackgroundUpdate()
    }
    
    func draw(in view: MTKView) {
        // Если линза не видна, просто очищаем
        guard lensShape != nil, lensVisibility > 0 else {
            guard let drawable = view.currentDrawable,
                  let commandBuffer = commandQueue.makeCommandBuffer(),
                  let passDescriptor = view.currentRenderPassDescriptor else { return }
            
            if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDescriptor) {
                encoder.endEncoding()
            }
            
            commandBuffer.present(drawable)
            commandBuffer.commit()
            return
        }
        
        captureBackgroundIfNeeded()
        updateShapeBuffer()
        updateUniforms()
        
        guard let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let geometryTexture = geometryTexture,
              let backgroundTexture = backgroundTexture,
              let blurIntermediateTexture = blurIntermediateTexture,
              let blurredBackgroundTexture = blurredBackgroundTexture else {
            return
        }
        
        let effectiveBlur = lensSettings.effectiveBlur
        let width = Int(metalView.drawableSize.width)
        let height = Int(metalView.drawableSize.height)
        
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
            
            // Horizontal blur pass
            if let computeEncoder = commandBuffer.makeComputeCommandEncoder() {
                computeEncoder.setComputePipelineState(blurHorizontalPipelineState)
                computeEncoder.setTexture(backgroundTexture, index: 0)
                computeEncoder.setTexture(blurIntermediateTexture, index: 1)
                computeEncoder.setBuffer(blurParamsBuffer, offset: 0, index: 0)
                computeEncoder.dispatchThreadgroups(threadGroups, threadsPerThreadgroup: threadGroupSize)
                computeEncoder.endEncoding()
            }
            
            // Vertical blur pass
            if let computeEncoder = commandBuffer.makeComputeCommandEncoder() {
                computeEncoder.setComputePipelineState(blurVerticalPipelineState)
                computeEncoder.setTexture(blurIntermediateTexture, index: 0)
                computeEncoder.setTexture(blurredBackgroundTexture, index: 1)
                computeEncoder.setBuffer(blurParamsBuffer, offset: 0, index: 0)
                computeEncoder.dispatchThreadgroups(threadGroups, threadsPerThreadgroup: threadGroupSize)
                computeEncoder.endEncoding()
            }
        }
        
        // PASS 1: Geometry Pass
        let geometryPassDescriptor = MTLRenderPassDescriptor()
        geometryPassDescriptor.colorAttachments[0].texture = geometryTexture
        geometryPassDescriptor.colorAttachments[0].loadAction = .clear
        geometryPassDescriptor.colorAttachments[0].storeAction = .store
        geometryPassDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: geometryPassDescriptor) {
            encoder.setRenderPipelineState(geometryPipelineState)
            encoder.setFragmentBuffer(geometryUniformsBuffer, offset: 0, index: 0)
            encoder.setFragmentBuffer(shapeDataBuffer, offset: 0, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        
        // PASS 2: Final Render Pass
        guard let finalPassDescriptor = view.currentRenderPassDescriptor else { return }
        
        // Выбираем текстуру для blur: размытую если blur > 0, иначе оригинальную
        let backgroundTextureForBlur = effectiveBlur > 0.01 ? blurredBackgroundTexture : backgroundTexture
        
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: finalPassDescriptor) {
            encoder.setRenderPipelineState(finalRenderPipelineState)
            encoder.setFragmentBuffer(renderUniformsBuffer, offset: 0, index: 0)
            encoder.setFragmentBuffer(shapeDataBuffer, offset: 0, index: 1)
            encoder.setFragmentTexture(backgroundTexture, index: 0)        // для non-blur пути
            encoder.setFragmentTexture(geometryTexture, index: 1)          // geometry
            encoder.setFragmentTexture(backgroundTextureForBlur, index: 2) // для blur пути
            encoder.setFragmentSamplerState(textureSampler, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}

// MARK: - LiquidGlassSliderDelegate

extension LiquidGlassSliderView: LiquidGlassSliderDelegate {
    
    func slider(_ slider: LiquidGlassSlider, didUpdateLensShape shape: LiquidGlassShape?, visibility: CGFloat) {
        self.lensShape = shape
        self.lensVisibility = visibility
        
        // Обновляем фон при каждом обновлении линзы (чтобы thumb двигался под линзой)
        if visibility > 0 {
            setNeedsBackgroundUpdate()
        }
    }
}
