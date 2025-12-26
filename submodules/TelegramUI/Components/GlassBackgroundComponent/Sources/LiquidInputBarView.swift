//
//  LiquidInputBarView.swift
//  GlassBackgroundComponent
//
//  Metal-based liquid glass input bar with SDF smooth union.
//  Used on iOS < 26 as a fallback for UIGlassEffect.
//

import Foundation
import UIKit
import Metal
import MetalKit
import Display

// MARK: - InputBarGlassSettings (if not already public in Display)

/// Settings for liquid glass effect on input bar
public struct InputBarMetalGlassSettings {
    
    public var visibility: Float
    public var glassColor: SIMD4<Float>
    public var thickness: Float
    public var blur: Float
    public var chromaticAberration: Float
    public var lightAngle: Float
    public var lightIntensity: Float
    public var ambientStrength: Float
    public var refractiveIndex: Float
    public var saturation: Float
    public var blend: Float
    public var shadowRadius: Float
    public var shadowOpacity: Float
    public var shadowOffset: SIMD2<Float>
    public var shadowSpread: Float
    public var shadowSoftness: Float
    public var shadowSampleQuality: Int
    
    public init(
        visibility: Float = 1.0,
        glassColor: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 0.67),
        thickness: Float = 18.0,
        blur: Float = 4.0,
        chromaticAberration: Float = 0.2,
        lightAngle: Float = .pi / 4,
        lightIntensity: Float = 0.96,
        ambientStrength: Float = 0.4,
        refractiveIndex: Float = 1.26,
        saturation: Float = 2.0,
        blend: Float = 25.0,
        shadowRadius: Float = 50.0,
        shadowOpacity: Float = 0.02,
        shadowOffset: SIMD2<Float> = SIMD2<Float>(0, 10.7),
        shadowSpread: Float = 0.05,
        shadowSoftness: Float = 0.28,
        shadowSampleQuality: Int = 5
    ) {
        self.visibility = visibility
        self.glassColor = glassColor
        self.thickness = thickness
        self.blur = blur
        self.chromaticAberration = chromaticAberration
        self.lightAngle = lightAngle
        self.lightIntensity = lightIntensity
        self.ambientStrength = ambientStrength
        self.refractiveIndex = refractiveIndex
        self.saturation = saturation
        self.blend = blend
        self.shadowRadius = shadowRadius
        self.shadowOpacity = shadowOpacity
        self.shadowOffset = shadowOffset
        self.shadowSpread = shadowSpread
        self.shadowSoftness = shadowSoftness
        self.shadowSampleQuality = shadowSampleQuality
    }
    
    // Effective values with visibility applied
    public var effectiveGlassColor: SIMD4<Float> {
        SIMD4<Float>(glassColor.x, glassColor.y, glassColor.z, glassColor.w * visibility)
    }
    
    public var effectiveThickness: Float { thickness * visibility }
    public var effectiveBlur: Float { blur * visibility }
    public var effectiveChromaticAberration: Float { chromaticAberration * visibility }
    public var effectiveLightIntensity: Float { lightIntensity * visibility }
    public var effectiveAmbientStrength: Float { ambientStrength * visibility }
    public var effectiveSaturation: Float { 1.0 + (saturation - 1.0) * visibility }
    public var lightDirection: SIMD2<Float> { normalize(SIMD2<Float>(cos(lightAngle), sin(lightAngle))) }
    public var effectiveShadowRadius: Float { shadowRadius * visibility }
    public var effectiveShadowOpacity: Float { shadowOpacity * visibility }
    public var effectiveShadowOffset: SIMD2<Float> { shadowOffset * visibility }
    public var effectiveShadowSpread: Float { shadowSpread * visibility }
    public var effectiveShadowSoftness: Float { shadowSoftness * visibility }
    
    public static let `default` = InputBarMetalGlassSettings()
    
    public static let dark = InputBarMetalGlassSettings(
        glassColor: SIMD4<Float>(0, 0, 0, 0.5)
    )
}

// MARK: - LiquidInputBarView

/// Metal-rendered liquid glass view for input bar with SDF smooth union between elements.
/// Provides glass effect with refraction, blur, and shadow for iOS < 26.
public final class LiquidInputBarView: UIView, MTKViewDelegate {
    
    // MARK: - Public Properties
    
    /// Current glass settings
    public var glassSettings: InputBarMetalGlassSettings = .default {
        didSet {
            updateUniforms()
        }
    }
    
    /// Whether to use dark mode appearance
    public var isDark: Bool = false {
        didSet {
            if isDark != oldValue {
                updateUniforms()
            }
        }
    }
    
    // MARK: - Private Properties - Metal State
    
    private var metalView: MTKView?
    private var device: MTLDevice?
    private var commandQueue: MTLCommandQueue?
    
    // Pipeline states
    private var geometryPipelineState: MTLRenderPipelineState?
    private var finalRenderPipelineState: MTLRenderPipelineState?
    private var blurHorizontalPipelineState: MTLComputePipelineState?
    private var blurVerticalPipelineState: MTLComputePipelineState?
    
    // Textures
    private var geometryTexture: MTLTexture?
    private var blurIntermediateTexture: MTLTexture?
    private var blurredBackgroundTexture: MTLTexture?
    
    // Background capture
    private var backgroundCapture: IOSurfaceBackedTextureCapture?
    
    // Buffers
    private var shapeDataBuffer: MTLBuffer?
    private var geometryUniformsBuffer: MTLBuffer?
    private var renderUniformsBuffer: MTLBuffer?
    private var blurParamsBuffer: MTLBuffer?
    
    // Sampler
    private var textureSampler: MTLSamplerState?
    
    // MARK: - Private Properties - Shape Data
    
    private var shapes: [LiquidGlassShape] = []
    
    // Frame storage for shapes
    private var menuButtonFrame: CGRect = .zero
    private var inputContainerFrame: CGRect = .zero
    private var actionButtonsFrame: CGRect = .zero
    
    // Corner radii
    private var menuButtonCornerRadius: CGFloat = 28
    private var inputContainerCornerRadius: CGFloat = 18
    private var actionButtonsCornerRadius: CGFloat = 28
    
    // Stretch parameters for jelly animations (optional)
    private var menuButtonStretchScale: SIMD2<Float> = SIMD2<Float>(1, 1)
    private var menuButtonStretchOffset: SIMD2<Float> = .zero
    private var inputContainerStretchScale: SIMD2<Float> = SIMD2<Float>(1, 1)
    private var inputContainerStretchOffset: SIMD2<Float> = .zero
    private var actionButtonsStretchScale: SIMD2<Float> = SIMD2<Float>(1, 1)
    private var actionButtonsStretchOffset: SIMD2<Float> = .zero
    
    // MARK: - Private Properties - State
    
    private var isMetalSetup = false
    private var needsBackgroundUpdate = true
    private var lastTextureSize: CGSize = .zero
    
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
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }
    
    // MARK: - Lifecycle
    
    public override func didMoveToWindow() {
        super.didMoveToWindow()
        
        if window != nil && !isMetalSetup {
            setupMetal()
            isMetalSetup = true
        }
    }
    
    public override func layoutSubviews() {
        super.layoutSubviews()
        
        metalView?.frame = bounds
        
        if isMetalSetup {
            createTextures()
            setNeedsBackgroundUpdate()
        }
    }
    
    // MARK: - Public API
    
    /// Updates the input bar layout with new element frames.
    /// - Parameters:
    ///   - menuButtonFrame: Frame of the menu button (left element)
    ///   - inputContainerFrame: Frame of the text input container (center element)
    ///   - actionButtonsFrame: Frame of the action buttons (right element)
    ///   - menuCornerRadius: Corner radius for menu button
    ///   - inputCornerRadius: Corner radius for input container
    ///   - actionCornerRadius: Corner radius for action buttons
    public func update(
        menuButtonFrame: CGRect,
        inputContainerFrame: CGRect,
        actionButtonsFrame: CGRect,
        menuCornerRadius: CGFloat = 28,
        inputCornerRadius: CGFloat = 18,
        actionCornerRadius: CGFloat = 28
    ) {
        self.menuButtonFrame = menuButtonFrame
        self.inputContainerFrame = inputContainerFrame
        self.actionButtonsFrame = actionButtonsFrame
        self.menuButtonCornerRadius = menuCornerRadius
        self.inputContainerCornerRadius = inputCornerRadius
        self.actionButtonsCornerRadius = actionCornerRadius
        
        updateShapesFromFrames()
//        metalView?.setNeedsDisplay()
    }
    
    /// Requests background texture update on next frame.
    /// Call when content behind the input bar changes (e.g., chat scroll).
    public func setNeedsBackgroundUpdate() {
        needsBackgroundUpdate = true
//        metalView?.setNeedsDisplay()
    }
    
    /// Pauses Metal rendering
    public func pause() {
        metalView?.isPaused = true
    }
    
    /// Resumes Metal rendering
    public func resume() {
        metalView?.isPaused = false
    }
    
    // MARK: - Stretch Animation API (Optional)
    
    /// Updates stretch parameters for menu button (for jelly animations)
    public func updateMenuButtonStretch(scale: SIMD2<Float>, offset: SIMD2<Float>) {
        self.menuButtonStretchScale = scale
        self.menuButtonStretchOffset = offset
        updateShapesFromFrames()
//        metalView?.setNeedsDisplay()
    }
    
    /// Updates stretch parameters for input container (for jelly animations)
    public func updateInputContainerStretch(scale: SIMD2<Float>, offset: SIMD2<Float>) {
        self.inputContainerStretchScale = scale
        self.inputContainerStretchOffset = offset
        updateShapesFromFrames()
//        metalView?.setNeedsDisplay()
    }
    
    /// Updates stretch parameters for action buttons (for jelly animations)
    public func updateActionButtonsStretch(scale: SIMD2<Float>, offset: SIMD2<Float>) {
        self.actionButtonsStretchScale = scale
        self.actionButtonsStretchOffset = offset
        updateShapesFromFrames()
//        metalView?.setNeedsDisplay()
    }
    
    // MARK: - Metal Setup
    
    private func setupMetal() {
        guard let metalDevice = MTLCreateSystemDefaultDevice() else {
            return
        }
        device = metalDevice
        
        guard let queue = device?.makeCommandQueue() else {
            return
        }
        commandQueue = queue
        
        setupMetalView()
        setupPipeline()
        setupSampler()
        setupBuffers()
        createTextures()
    }
    
    private func setupMetalView() {
        guard let device = device else { return }
        
        let view = MTKView(frame: bounds, device: device)
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
        view.isOpaque = false
        view.delegate = self
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.isUserInteractionEnabled = false
//        view.isPaused = true
//        view.enableSetNeedsDisplay = true
        
        insertSubview(view, at: 0)
        metalView = view
    }
    
    private func setupPipeline() {
        guard let device = device else { return }
        
        // Load Metal library from DisplayMetalBundle
        // The shaders (SolidSmoothUnionShaders.metal) are in Display module's MetalResources
        let mainBundle = Bundle(for: GlassBackgroundView.self)
        guard let bundlePath = mainBundle.path(forResource: "DisplayMetalBundle", ofType: "bundle"),
              let bundle = Bundle(path: bundlePath),
              let library = try? device.makeDefaultLibrary(bundle: bundle) else {
            return
        }
        
        // Geometry Pipeline
        let geometryDescriptor = MTLRenderPipelineDescriptor()
        geometryDescriptor.vertexFunction = library.makeFunction(name: "solidUnionVertex")
        geometryDescriptor.fragmentFunction = library.makeFunction(name: "solidGeometryPassFragment")
        geometryDescriptor.colorAttachments[0].pixelFormat = .rgba8Unorm
        
        do {
            geometryPipelineState = try device.makeRenderPipelineState(descriptor: geometryDescriptor)
        } catch {
            return
        }
        
        // Final Render Pipeline
        let finalDescriptor = MTLRenderPipelineDescriptor()
        finalDescriptor.vertexFunction = library.makeFunction(name: "solidUnionVertex")
        finalDescriptor.fragmentFunction = library.makeFunction(name: "solidFinalRenderFragment")
        finalDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        finalDescriptor.colorAttachments[0].isBlendingEnabled = true
        finalDescriptor.colorAttachments[0].sourceRGBBlendFactor = .one
        finalDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        finalDescriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        finalDescriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        
        do {
            finalRenderPipelineState = try device.makeRenderPipelineState(descriptor: finalDescriptor)
        } catch {
            return
        }
        
        // Blur Compute Pipelines
        guard let blurHorizontalFunction = library.makeFunction(name: "gaussianBlurHorizontal"),
              let blurVerticalFunction = library.makeFunction(name: "gaussianBlurVertical") else {
            return
        }
        
        do {
            blurHorizontalPipelineState = try device.makeComputePipelineState(function: blurHorizontalFunction)
            blurVerticalPipelineState = try device.makeComputePipelineState(function: blurVerticalFunction)
        } catch {
            return
        }
    }
    
    private func setupBuffers() {
        guard let device = device else { return }
        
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
        guard let device = device else { return }
        
        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge
        
        textureSampler = device.makeSamplerState(descriptor: samplerDescriptor)
    }
    
    // MARK: - Texture Creation
    
    private func createTextures() {
        guard let device = device, let metalView = metalView else { return }
        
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
        
        // Background capture using IOSurface (zero-copy)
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
        
        needsBackgroundUpdate = true
    }
    
    // MARK: - Background Capture
    
    private func captureBackgroundIfNeeded() {
        guard needsBackgroundUpdate else { return }
//        needsBackgroundUpdate = false
        captureBackground()
    }
    
    private func captureBackground() {
        guard let backgroundCapture = backgroundCapture,
              let window = window else { return }
        
        let scale = UIScreen.main.scale
        
        var frameInWindow: CGRect = .zero
        if #available(iOS 17.0, *) {
            frameInWindow = self.frame(in: window) ?? .zero
        } else {
            frameInWindow = convert(bounds, to: window)
        }
        
        backgroundCapture.render(
            window.layer,
            in: frameInWindow,
            scale: scale,
            hidingViews: [self]
        )
    }
    
    // MARK: - Shape Updates
    
    private func updateShapesFromFrames() {
        guard let metalView = metalView else { return }
        
        let scale = Float(metalView.contentScaleFactor)
        
        var newShapes: [LiquidGlassShape] = []
        
        // Menu button shape (ellipse/circle)
        // Use minimum dimension to ensure a perfect circle
        if menuButtonFrame.width > 0 && menuButtonFrame.height > 0 {
            let menuCircleSize = min(menuButtonFrame.width, menuButtonFrame.height)
            let menuShape = LiquidGlassShape(
                type: .ellipse,
                center: SIMD2<Float>(
                    Float(menuButtonFrame.midX) * scale,
                    Float(menuButtonFrame.midY) * scale
                ),
                size: SIMD2<Float>(
                    Float(menuCircleSize) * scale,
                    Float(menuCircleSize) * scale
                ),
                cornerRadius: Float(menuButtonCornerRadius) * scale,
                stretchScale: menuButtonStretchScale,
                stretchOffset: menuButtonStretchOffset * scale
            )
            newShapes.append(menuShape)
        }
        
        // Input container shape (squircle/rounded rect)
        if inputContainerFrame.width > 0 && inputContainerFrame.height > 0 {
            let inputShape = LiquidGlassShape(
                type: .squircle,
                center: SIMD2<Float>(
                    Float(inputContainerFrame.midX) * scale,
                    Float(inputContainerFrame.midY) * scale
                ),
                size: SIMD2<Float>(
                    Float(inputContainerFrame.width) * scale,
                    Float(inputContainerFrame.height) * scale
                ),
                cornerRadius: Float(inputContainerCornerRadius) * scale,
                stretchScale: inputContainerStretchScale,
                stretchOffset: inputContainerStretchOffset * scale
            )
            newShapes.append(inputShape)
        }
        
        // Action buttons shape (ellipse/circle)
        // Use minimum dimension to ensure a perfect circle
        if actionButtonsFrame.width > 0 && actionButtonsFrame.height > 0 {
            let actionCircleSize = min(actionButtonsFrame.width, actionButtonsFrame.height)
            let actionShape = LiquidGlassShape(
                type: .ellipse,
                center: SIMD2<Float>(
                    Float(actionButtonsFrame.midX) * scale,
                    Float(actionButtonsFrame.midY) * scale
                ),
                size: SIMD2<Float>(
                    Float(actionCircleSize) * scale,
                    Float(actionCircleSize) * scale
                ),
                cornerRadius: Float(actionButtonsCornerRadius) * scale,
                stretchScale: actionButtonsStretchScale,
                stretchOffset: actionButtonsStretchOffset * scale
            )
            newShapes.append(actionShape)
        }
        
        shapes = newShapes
        
        updateShapeBuffer()
        updateUniforms()
    }
    
    private func updateShapeBuffer() {
        guard let shapeDataBuffer = shapeDataBuffer else { return }
        
        var shapeData: [Float] = []
        for shape in shapes {
            shapeData.append(contentsOf: shape.asFloatArray)
        }
        
        // Pad to max shapes
        while shapeData.count < kMaxShapes * kFloatsPerShape {
            shapeData.append(0)
        }
        
        _ = shapeData.withUnsafeBytes { ptr in
            memcpy(shapeDataBuffer.contents(), ptr.baseAddress!, ptr.count)
        }
    }
    
    private func updateUniforms() {
        guard let metalView = metalView,
              let geometryUniformsBuffer = geometryUniformsBuffer,
              let renderUniformsBuffer = renderUniformsBuffer else { return }
        
        let width = Float(metalView.drawableSize.width)
        let height = Float(metalView.drawableSize.height)
        let size = SIMD2<Float>(width, height)
        
        // Apply dark mode settings if needed
        var settings = glassSettings
        if isDark {
            settings = InputBarMetalGlassSettings.dark
        }
        
        var geometryUniforms = GeometryUniforms(
            size: size,
            refractiveIndex: settings.refractiveIndex,
            thickness: settings.effectiveThickness,
            blend: settings.blend,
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
            numShapes: Float(shapes.count),
            blend: settings.blend
        )
        memcpy(
            renderUniformsBuffer.contents(),
            &renderUniforms,
            MemoryLayout<RenderUniforms>.stride
        )
    }
    
    // MARK: - MTKViewDelegate
    
    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        createTextures()
        setNeedsBackgroundUpdate()
        updateShapesFromFrames()
    }
    
    public func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let commandQueue = commandQueue,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let geometryTexture = geometryTexture,
              let backgroundTexture = backgroundCapture?.texture,
              let blurIntermediateTexture = blurIntermediateTexture,
              let blurredBackgroundTexture = blurredBackgroundTexture,
              let geometryPipelineState = geometryPipelineState,
              let finalRenderPipelineState = finalRenderPipelineState,
              let blurHorizontalPipelineState = blurHorizontalPipelineState,
              let blurVerticalPipelineState = blurVerticalPipelineState,
              let shapeDataBuffer = shapeDataBuffer,
              let geometryUniformsBuffer = geometryUniformsBuffer,
              let renderUniformsBuffer = renderUniformsBuffer,
              let blurParamsBuffer = blurParamsBuffer,
              let textureSampler = textureSampler else {
            return
        }
        
        // Skip if no shapes to render
        guard !shapes.isEmpty else { return }
        
        captureBackgroundIfNeeded()
        updateUniforms()
        
        let effectiveBlur = glassSettings.effectiveBlur
        let width = Int(view.drawableSize.width)
        let height = Int(view.drawableSize.height)
        
        // PASS 0: Blur Pass (if blur > 0)
        if effectiveBlur > 0.01 {
            var blurParams = BlurParams(sigma: effectiveBlur, textureSize: (width, height))
            memcpy(blurParamsBuffer.contents(), &blurParams, MemoryLayout<BlurParams>.stride)
            
            let threadGroupSize = MTLSize(width: 16, height: 16, depth: 1)
            let threadGroups = MTLSize(
                width: (width + threadGroupSize.width - 1) / threadGroupSize.width,
                height: (height + threadGroupSize.height - 1) / threadGroupSize.height,
                depth: 1
            )
            
            // Horizontal blur
            if let computeEncoder = commandBuffer.makeComputeCommandEncoder() {
                computeEncoder.setComputePipelineState(blurHorizontalPipelineState)
                computeEncoder.setTexture(backgroundTexture, index: 0)
                computeEncoder.setTexture(blurIntermediateTexture, index: 1)
                computeEncoder.setBuffer(blurParamsBuffer, offset: 0, index: 0)
                computeEncoder.dispatchThreadgroups(threadGroups, threadsPerThreadgroup: threadGroupSize)
                computeEncoder.endEncoding()
            }
            
            // Vertical blur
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
        
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: finalPassDescriptor) {
            encoder.setRenderPipelineState(finalRenderPipelineState)
            encoder.setFragmentBuffer(renderUniformsBuffer, offset: 0, index: 0)
            encoder.setFragmentBuffer(shapeDataBuffer, offset: 0, index: 1)
            encoder.setFragmentTexture(geometryTexture, index: 1)
            encoder.setFragmentTexture(effectiveBlur > 0.01 ? blurredBackgroundTexture : backgroundTexture, index: 2)
            encoder.setFragmentSamplerState(textureSampler, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}

