import Foundation
import UIKit
import Metal
import MetalKit
import Display
import ComponentFlow
import GlassBackgroundComponent

private final class RestingBackgroundView: UIVisualEffectView {
    var isDark: Bool?

    static func colorMatrix(isDark: Bool) -> [Float32] {
        if isDark {
            return [1.082, -0.113, -0.011, 0.0, 0.135, -0.034, 1.003, -0.011, 0.0, 0.135, -0.034, -0.113, 1.105, 0.0, 0.135, 0.0, 0.0, 0.0, 1.0, 0.0]
        } else {
            return [1.185, -0.05, -0.005, 0.0, -0.2, -0.015, 1.15, -0.005, 0.0, -0.2, -0.015, -0.05, 1.195, 0.0, -0.2, 0.0, 0.0, 0.0, 1.0, 0.0]
        }
    }

    init() {
        let effect = UIBlurEffect(style: .light)
        super.init(effect: effect)
        
        for subview in self.subviews {
            if subview.description.contains("VisualEffectSubview") {
                subview.isHidden = true
            }
        }
        
        self.clipsToBounds = true
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(isDark: Bool) {
        if self.isDark == isDark {
            return
        }
        self.isDark = isDark
        
        if let sublayer = self.layer.sublayers?[0], let _ = sublayer.filters {
            sublayer.backgroundColor = nil
            sublayer.isOpaque = false
            
            if let classValue = NSClassFromString("CAFilter") as AnyObject as? NSObjectProtocol {
                let makeSelector = NSSelectorFromString("filterWithName:")
                let filter = classValue.perform(makeSelector, with: "colorMatrix").takeUnretainedValue() as? NSObject
                
                if let filter {
                    var matrix: [Float32] = RestingBackgroundView.colorMatrix(isDark: isDark)
                    filter.setValue(NSValue(bytes: &matrix, objCType: "{CAColorMatrix=ffffffffffffffffffff}"), forKey: "inputColorMatrix")
                    sublayer.filters = [filter]
                    sublayer.setValue(1.0, forKey: "scale")
                }
            }
        }
    }
}

public final class LiquidLensView: UIView, MTKViewDelegate {
    private struct Params: Equatable {
        var size: CGSize
        var selectionX: CGFloat
        var selectionWidth: CGFloat
        var isDark: Bool
        var isLifted: Bool

        init(size: CGSize, selectionX: CGFloat, selectionWidth: CGFloat, isDark: Bool, isLifted: Bool) {
            self.size = size
            self.selectionX = selectionX
            self.selectionWidth = selectionWidth
            self.isLifted = isLifted
            self.isDark = isDark
        }
    }

    private struct LensParams: Equatable {
        var baseFrame: CGRect
        var isLifted: Bool

        init(baseFrame: CGRect, isLifted: Bool) {
            self.baseFrame = baseFrame
            self.isLifted = isLifted
        }
    }

    private let containerView: UIView
    private let backgroundContainerContainer: UIView
    private let backgroundContainer: GlassBackgroundContainerView
    private let backgroundView: GlassBackgroundView
    private var lensView: UIView?
    private let liftedContainerView: UIView
    public let contentView: UIView
    private let restingBackgroundView: RestingBackgroundView
    
    private var legacySelectionView: GlassBackgroundView.ContentImageView?
    private var legacyContentMaskView: UIView?
    private var legacyContentMaskBlobView: UIImageView?
    private var legacyLiftedContentBlobMaskView: UIImageView?
    
    // MARK: - Metal Rendering Properties (iOS < 26)
    
    private var useMetalRendering: Bool = false
    
    /// Base Metal view - рендерит контейнер таб-бара (под кнопками)
    private var baseMetalView: MTKView?
    
    /// Overlay Metal view - рендерит линзу-индикатор (над кнопками)
    private var overlayMetalView: MTKView?
    
    private var device: MTLDevice?
    private var commandQueue: MTLCommandQueue?
    
    // MARK: - Glass Effect Pipeline States
    
    private var geometryPipelineState: MTLRenderPipelineState?
    private var finalRenderPipelineState: MTLRenderPipelineState?
    private var backgroundPipelineState: MTLRenderPipelineState?
    
    // MARK: - Blur Compute Pipeline States
    
    private var blurHorizontalPipelineState: MTLComputePipelineState?
    private var blurVerticalPipelineState: MTLComputePipelineState?
    
    // MARK: - Base Layer Textures
    
    private var geometryTexture: MTLTexture?
    private var blurIntermediateTexture: MTLTexture?
    private var blurredBackgroundTexture: MTLTexture?
    
    /// Результат рендеринга base glass (для использования в overlay)
    private var baseResultTexture: MTLTexture?
    
    // MARK: - Overlay Layer Textures
    
    private var overlayGeometryTexture: MTLTexture?
    
    // MARK: - Composite Textures (для линзы)
    
    /// Композит: baseResultTexture + contentView snapshot
    private var compositeTexture: MTLTexture?
    
    // MARK: - IOSurface Background Captures (zero-copy)
    
    /// Background capture (superview snapshot)
    private var backgroundCapture: IOSurfaceBackedTextureCapture?
    
    /// Content capture (tab buttons)
    private var contentCapture: IOSurfaceBackedTextureCapture?
    
    /// Selected content capture (lifted tab icons for lens)
    private var selectedContentCapture: IOSurfaceBackedTextureCapture?
    
    // MARK: - Buffers
    
    private var shapeDataBuffer: MTLBuffer?
    private var geometryUniformsBuffer: MTLBuffer?
    private var renderUniformsBuffer: MTLBuffer?
    private var blurParamsBuffer: MTLBuffer?
    
    // MARK: - Overlay Buffers
    
    private var overlayShapeBuffer: MTLBuffer?
    private var overlayGeometryUniformsBuffer: MTLBuffer?
    private var overlayRenderUniformsBuffer: MTLBuffer?
    
    // MARK: - Sampler
    
    private var textureSampler: MTLSamplerState?
    
    // MARK: - Shapes
    
    private var baseShapes: [LiquidGlassShape] = []
    private var overlayShapes: [LiquidGlassShape] = []
    
    // MARK: - Stretch Controller
    
    private var lensStretchController: StretchableShapeController?
    
    /// Velocity animator для сглаживания jelly эффекта
    private lazy var velocityAnimator: AppleSingleSpringAnimator = {
        let animator = AppleSingleSpringAnimator(springParameters: .init(dampingRatio: 0.5, response: 0.5))
        animator.onUpdate = { [weak self] _ in
            self?.updateLensStretchFromVelocity()
        }
        return animator
    }()
    
    // MARK: - Settings
    
    private var containerGlassSettings: TabBarContainerGlassSettings = .default
    private var indicatorGlassSettings: TabBarIndicatorGlassSettings = .default
    
    // MARK: - Metal State
    
    private var isMetalSetup = false
    private var needsBackgroundUpdate = true
    private var needsContentUpdate = true
    private var needsSelectedContentUpdate = true
    private var lastTextureSize: CGSize = .zero
    
    /// Padding для drawable чтобы вместить тени и увеличенную линзу
    private let drawablePadding: CGFloat = 10
    
    // MARK: - Velocity Tracking (для jelly эффекта)
    
    /// Последняя нормализованная X позиция для вычисления velocity
    private var lastDragNormalizedX: CGFloat = 0
    
    /// Время последнего drag события
    private var lastDragTime: CFTimeInterval = 0
    
    /// Вычисленная velocity для jelly эффекта
    private var computedVelocity: CGFloat = 0

    public var selectedContentView: UIView {
        return self.liftedContainerView
    }

    private var params: Params?
    private var appliedLensParams: LensParams?
    private var isApplyingLensParams: Bool = false
    private var pendingLensParams: LensParams?

    private var liftedDisplayLink: SharedDisplayLinkDriver.Link?

    public var selectionX: CGFloat? {
        return self.params?.selectionX
    }

    public var selectionWidth: CGFloat? {
        return self.params?.selectionWidth
    }

    override public init(frame: CGRect) {
        self.containerView = UIView()
        
        self.backgroundContainerContainer = UIView()
        self.backgroundContainer = GlassBackgroundContainerView()
        
        self.backgroundView = GlassBackgroundView()
        
        self.contentView = UIView()
        self.liftedContainerView = UIView()

        self.restingBackgroundView = RestingBackgroundView()

        super.init(frame: frame)
        
        // Отключаем обрезку для отрисовки Metal effects (теней, линзы) за границами view
        self.clipsToBounds = false
        
        self.backgroundContainerContainer.addSubview(self.backgroundContainer)
        self.addSubview(self.backgroundContainerContainer)
        
        self.backgroundContainer.contentView.addSubview(self.backgroundView)
        self.backgroundView.contentView.addSubview(self.containerView)
        self.containerView.isUserInteractionEnabled = false
        
        if #available(iOS 26.0, *) {
            if let viewClass = NSClassFromString("_UILiquidLensView") as AnyObject as? NSObjectProtocol {
                let allocSelector = NSSelectorFromString("alloc")
                let initSelector = NSSelectorFromString("initWithRestingBackground:")
                let objcAlloc = viewClass.perform(allocSelector).takeUnretainedValue()
                let instance = objcAlloc.perform(initSelector, with: UIView()).takeUnretainedValue()
                self.lensView = instance as? UIView
            }
        }
        
        if let lensView = self.lensView {
            self.backgroundContainer.layer.zPosition = 1
            lensView.layer.zPosition = 10.0
            
            self.liftedContainerView.addSubview(self.restingBackgroundView)
            
            self.containerView.addSubview(self.liftedContainerView)
            self.containerView.addSubview(lensView)
            self.containerView.addSubview(self.contentView)
            
            lensView.perform(NSSelectorFromString("setLiftedContainerView:"), with: self.backgroundContainer.contentView)
            lensView.perform(NSSelectorFromString("setLiftedContentView:"), with: self.liftedContainerView)
            lensView.perform(NSSelectorFromString("setOverridePunchoutView:"), with: self.contentView)
            
            do {
                let selector = NSSelectorFromString("setLiftedContentMode:")
                if let method = lensView.method(for: selector) {
                    typealias ObjCMethod = @convention(c) (AnyObject, Selector, Int32) -> Void
                    let function = unsafeBitCast(method, to: ObjCMethod.self)
                    function(lensView, selector, 1)
                }
            }
            
            do {
                let selector = NSSelectorFromString("setStyle:")
                if let method = lensView.method(for: selector) {
                    typealias ObjCMethod = @convention(c) (AnyObject, Selector, Int32) -> Void
                    let function = unsafeBitCast(method, to: ObjCMethod.self)
                    function(lensView, selector, 1)
                }
            }
            
            do {
                let selector = NSSelectorFromString("setWarpsContentBelow:")
                if let method = lensView.method(for: selector) {
                    typealias ObjCMethod = @convention(c) (AnyObject, Selector, Bool) -> Void
                    let function = unsafeBitCast(method, to: ObjCMethod.self)
                    function(lensView, selector, true)
                }
            }
            
            lensView.setValue(UIColor(white: 0.0, alpha: 0.1), forKey: "restingBackgroundColor")
        } else {
            // Check if Metal is available for iOS < 26
            if MTLCreateSystemDefaultDevice() != nil {
                self.useMetalRendering = true
                
                // Hide GlassBackground - Metal handles the glass effect
                self.backgroundContainerContainer.isHidden = true
                
                // Add containerView directly to self (not through backgroundView)
                self.addSubview(self.containerView)
                self.containerView.addSubview(self.contentView)
                self.containerView.addSubview(self.liftedContainerView)
                
                // Hide liftedContainerView - it will only be visible through the lens via texture capture
                self.liftedContainerView.isHidden = true
                
                // Setup Metal rendering (deferred to didMoveToSuperview)
                self.setupStretchController()
            } else {
                // Legacy fallback for devices without Metal (very old devices)
                let legacySelectionView = GlassBackgroundView.ContentImageView()
                self.legacySelectionView = legacySelectionView
                self.backgroundView.contentView.insertSubview(legacySelectionView, at: 0)
                
                let legacyContentMaskView = UIView()
                legacyContentMaskView.backgroundColor = .white
                self.legacyContentMaskView = legacyContentMaskView
                self.contentView.mask = legacyContentMaskView
                
                if let filter = CALayer.luminanceToAlpha() {
                    legacyContentMaskView.layer.filters = [filter]
                }
                
                let legacyContentMaskBlobView = UIImageView()
                self.legacyContentMaskBlobView = legacyContentMaskBlobView
                legacyContentMaskView.addSubview(legacyContentMaskBlobView)
                
                self.containerView.addSubview(self.contentView)
                
                let legacyLiftedContentBlobMaskView = UIImageView()
                self.legacyLiftedContentBlobMaskView = legacyLiftedContentBlobMaskView
                self.liftedContainerView.mask = legacyLiftedContentBlobMaskView
                
                self.containerView.addSubview(self.liftedContainerView)
            }
        }
    }
    
    // MARK: - Metal Setup
    
    private func setupStretchController() {
        let controller = StretchableShapeController()
        controller.interactionScale = 1.0
        controller.stretchFactor = 1.4
        controller.resistance = 0.08
        controller.volumeFactor = 0.7
        controller.bouncySpring = AppleSpringParameters(dampingRatio: 0.85, response: 0.35)
        
        controller.onStretchUpdate = { [weak self] scale, offset in
            self?.updateLensStretch(scale: scale, offset: offset)
        }
        
        self.lensStretchController = controller
    }
    
    private func updateLensStretch(scale: CGSize, offset: CGSize) {
        // Update overlay shapes with new stretch values
        guard !overlayShapes.isEmpty else { return }
        
        // Добавляем jelly scale от velocity
        let jellyScale = buildJellyScale(velocity: velocityAnimator.currentValue)
        let combinedScale = CGSize(
            width: scale.width * jellyScale.width,
            height: scale.height * jellyScale.height
        )
        
        for i in 0..<overlayShapes.count {
            overlayShapes[i].stretchScaleX = Float(combinedScale.width)
            overlayShapes[i].stretchScaleY = Float(combinedScale.height)
            overlayShapes[i].stretchOffsetX = Float(offset.width)
            overlayShapes[i].stretchOffsetY = Float(offset.height)
        }
        
        updateOverlayShapeBuffer()
//        overlayMetalView?.setNeedsDisplay()
    }
    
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
    
    /// Обновляет stretch с учётом velocity-based jelly
    private func updateLensStretchFromVelocity() {
        guard !overlayShapes.isEmpty else { return }
        
        let jellyScale = buildJellyScale(velocity: velocityAnimator.currentValue)
        let stretchScale = lensStretchController?.currentStretchScale ?? CGSize(width: 1, height: 1)
        let stretchOffset = lensStretchController?.currentStretchOffset ?? .zero
        
        // Комбинируем stretch от controller и jelly от velocity
        let combinedScale = CGSize(
            width: stretchScale.width * jellyScale.width,
            height: stretchScale.height * jellyScale.height
        )
        
        for i in 0..<overlayShapes.count {
            overlayShapes[i].stretchScaleX = Float(combinedScale.width)
            overlayShapes[i].stretchScaleY = Float(combinedScale.height)
            overlayShapes[i].stretchOffsetX = Float(stretchOffset.width)
            overlayShapes[i].stretchOffsetY = Float(stretchOffset.height)
        }
        
        updateOverlayShapeBuffer()
    }
    
    private func setupMetalIfNeeded() {
        guard useMetalRendering else { return }
        guard !isMetalSetup else { return }
        guard superview != nil else { return }
        
        setupMetal()
        setupMetalViews()
        setupPipeline()
        setupSampler()
        setupBuffers()
        
        isMetalSetup = true
    }
    
    private func setupMetal() {
        guard let metalDevice = MTLCreateSystemDefaultDevice() else {
            return
        }
        device = metalDevice
        
        guard let queue = device?.makeCommandQueue() else {
            return
        }
        commandQueue = queue
    }
    
    private func setupMetalViews() {
        guard let device = device else { return }
        
        // Base Metal view (под кнопками) - рендерит контейнер
        let baseView = MTKView(frame: bounds, device: device)
        baseView.colorPixelFormat = .bgra8Unorm
        baseView.clearColor = MTLClearColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
        baseView.isOpaque = false
        baseView.delegate = self
        baseView.isUserInteractionEnabled = false
        baseView.tag = 1
        baseView.autoResizeDrawable = false
        baseView.clipsToBounds = false
//        baseView.enableSetNeedsDisplay = true
//        baseView.isPaused = true
        
        insertSubview(baseView, at: 0)
        self.baseMetalView = baseView
        
        // Overlay Metal view (над кнопками) - рендерит линзу-индикатор
        let overlayView = MTKView(frame: bounds, device: device)
        overlayView.colorPixelFormat = .bgra8Unorm
        overlayView.clearColor = MTLClearColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
        overlayView.isOpaque = false
        overlayView.delegate = self
        overlayView.isUserInteractionEnabled = false
        overlayView.tag = 2
        overlayView.autoResizeDrawable = false
        overlayView.clipsToBounds = false
//        overlayView.enableSetNeedsDisplay = true
//        overlayView.isPaused = true
        
        addSubview(overlayView)
        self.overlayMetalView = overlayView
        
        // Ensure proper z-ordering
        bringSubviewToFront(containerView)
        bringSubviewToFront(overlayView)
    }
    
    private func setupPipeline() {
        guard let device = device else { return }
        
        // Load shaders from Display bundle
        guard let bundleURL = Bundle(for: GlassBackgroundView.self).url(forResource: "DisplayMetalBundle", withExtension: "bundle"),
              let bundle = Bundle(url: bundleURL),
              let metalURL = bundle.url(forResource: "default", withExtension: "metallib"),
              let library = try? device.makeLibrary(URL: metalURL) else {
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
        
        // Background Pipeline
        let backgroundDescriptor = MTLRenderPipelineDescriptor()
        backgroundDescriptor.vertexFunction = library.makeFunction(name: "solidBackgroundVertex")
        backgroundDescriptor.fragmentFunction = library.makeFunction(name: "solidBackgroundFragment")
        backgroundDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        backgroundDescriptor.colorAttachments[0].isBlendingEnabled = true
        backgroundDescriptor.colorAttachments[0].sourceRGBBlendFactor = .one
        backgroundDescriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        backgroundDescriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        backgroundDescriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        
        do {
            backgroundPipelineState = try device.makeRenderPipelineState(descriptor: backgroundDescriptor)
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
        guard let device = device, let baseMetalView = baseMetalView else { return }
        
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
        
        // Base result texture
        let baseResultDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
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
        
        // Content capture using IOSurface (zero-copy)
        if contentCapture == nil {
            contentCapture = IOSurfaceBackedTextureCapture()
        }
        contentCapture?.resize(width: width, height: height, device: device)
        
        // Selected content capture using IOSurface (zero-copy) - for lifted icons in lens
        if selectedContentCapture == nil {
            selectedContentCapture = IOSurfaceBackedTextureCapture()
        }
        selectedContentCapture?.resize(width: width, height: height, device: device)
        
        // Composite texture
        let compositeDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        compositeDescriptor.usage = [.renderTarget, .shaderRead]
        compositeDescriptor.storageMode = .private
        compositeTexture = device.makeTexture(descriptor: compositeDescriptor)
        
        needsBackgroundUpdate = true
        needsContentUpdate = true
        needsSelectedContentUpdate = true
    }
    
    // MARK: - Background Capture
    
    public func setNeedsBackgroundUpdate() {
        needsBackgroundUpdate = true
//        baseMetalView?.setNeedsDisplay()
    }
    
    private func captureBackgroundIfNeeded() {
        guard needsBackgroundUpdate else { return }
//        needsBackgroundUpdate = false
        captureBackground()
    }
    
    private func captureBackground() {
        guard let backgroundCapture = backgroundCapture,
              let superview = superview else { return }
        
        let scale = UIScreen.main.scale
        
        var frameInWindow: CGRect = .zero
        
        if #available(iOS 17.0, *) {
            frameInWindow = self.frame(in: window!) ?? .zero
        }
        
        // Расширяем область захвата на padding для соответствия drawableSize
        let extendedFrame = frameInWindow.insetBy(dx: -drawablePadding, dy: -drawablePadding)
        
        backgroundCapture.render(
            superview.window!.layer,
            in: extendedFrame,
            scale: scale,
            hidingViews: [self]
        )
    }
    
    private func captureContentIfNeeded() {
        guard needsContentUpdate else { return }
        needsContentUpdate = false
        captureContent()
    }
    
    private func captureContent() {
        guard let contentCapture = contentCapture else { return }
        
        let scale = UIScreen.main.scale
        
        // Захватываем с offset для центрирования в расширенной текстуре
        contentCapture.render(
            contentView.layer,
            in: CGRect(
                origin: CGPoint(
                    x: -contentView.frame.origin.x - drawablePadding,
                    y: -contentView.frame.origin.y - drawablePadding
                ),
                size: CGSize(
                    width: contentView.bounds.size.width + drawablePadding * 2,
                    height: contentView.bounds.size.height + drawablePadding * 2
                )
            ),
            scale: scale
        )
    }
    
    // MARK: - Selected Content Capture (for lens)
    
    private func captureSelectedContentIfNeeded() {
        guard needsSelectedContentUpdate else { return }
        needsSelectedContentUpdate = false
        captureSelectedContent()
    }
    
    private func captureSelectedContent() {
        guard let selectedContentCapture = selectedContentCapture else { return }
        
        let scale = UIScreen.main.scale
        
        // Temporarily show liftedContainerView for capture
        liftedContainerView.isHidden = false
        
        // Захватываем с offset для центрирования в расширенной текстуре
        selectedContentCapture.render(
            liftedContainerView.layer,
            in: CGRect(
                origin: CGPoint(
                    x: -liftedContainerView.frame.origin.x - drawablePadding,
                    y: -liftedContainerView.frame.origin.y - drawablePadding
                ),
                size: CGSize(
                    width: liftedContainerView.bounds.size.width + drawablePadding * 2,
                    height: liftedContainerView.bounds.size.height + drawablePadding * 2
                )
            ),
            scale: scale
        )
        
        // Hide again - it should only be visible through the lens
        liftedContainerView.isHidden = true
    }
    
    // MARK: - Shape Updates
    
    private func updateShapesFromParams() {
        guard let params = params else { return }
        guard useMetalRendering else { return }
        guard let baseMetalView = baseMetalView else { return }
        
        let scale = UIScreen.main.scale
        let width = Float(baseMetalView.drawableSize.width)
        let height = Float(baseMetalView.drawableSize.height)
        
        // Offset для компенсации расширенного drawable (shapes рендерятся с учетом padding)
        let paddingOffset = Float(drawablePadding * scale)
        
        // Container shape (base layer) - позиционируем в центре с учетом padding
        let containerCenter = SIMD2<Float>(width / 2, height / 2)
        let containerSize = SIMD2<Float>(
            Float(params.size.width * scale),
            Float(params.size.height * scale)
        )
        let containerCornerRadius = Float(params.size.height * 0.5 * scale)
        
        let containerShape = LiquidGlassShape(
            type: .squircle,
            center: containerCenter,
            size: containerSize,
            cornerRadius: containerCornerRadius,
            layer: .base
        )
        baseShapes = [containerShape]
        
        // Lens indicator shape (overlay layer)
        let selectionX = params.selectionX
        let selectionWidth = params.selectionWidth
        let lensFrame = CGRect(
            x: max(0.0, min(selectionX, params.size.width - selectionWidth)),
            y: 0.0,
            width: selectionWidth,
            height: params.size.height
        ).insetBy(dx: 4.0, dy: 4.0)
        
        if params.isLifted {
            let liftedInset: CGFloat = -2.0
            let effectiveLensFrame = lensFrame.insetBy(dx: liftedInset, dy: liftedInset)
            
            // Добавляем paddingOffset к координатам линзы
            let lensCenter = SIMD2<Float>(
                Float((effectiveLensFrame.midX) * scale) + paddingOffset,
                Float((effectiveLensFrame.midY) * scale) + paddingOffset
            )
            let lensScaleFactor: Float = 1.2
            let lensSize = SIMD2<Float>(
                Float(effectiveLensFrame.width * scale) * lensScaleFactor,
                Float(effectiveLensFrame.height * scale) * lensScaleFactor
            )
            let lensCornerRadius = Float(effectiveLensFrame.height * 0.5 * scale) * lensScaleFactor
            
            let stretchScale = lensStretchController?.stretchScaleSIMD ?? SIMD2<Float>(1, 1)
            let stretchOffset = lensStretchController?.stretchOffsetSIMD ?? .zero
            
            // Применяем jelly scale от velocity
            let jellyScale = buildJellyScale(velocity: velocityAnimator.currentValue)
            let combinedStretchScale = SIMD2<Float>(
                stretchScale.x * Float(jellyScale.width),
                stretchScale.y * Float(jellyScale.height)
            )
            
            let lensShape = LiquidGlassShape(
                type: .squircle,
                center: lensCenter,
                size: lensSize,
                cornerRadius: lensCornerRadius,
                stretchScale: combinedStretchScale,
                stretchOffset: stretchOffset,
                layer: .overlay
            )
            overlayShapes = [lensShape]
        } else {
            overlayShapes = []
        }
        
        // Update view size for stretch controller
        lensStretchController?.viewSize = params.size
        
        // Trigger content updates for next render
        needsSelectedContentUpdate = true
        
        updateShapeBuffer()
        updateOverlayShapeBuffer()
        updateUniforms()
    }
    
    private func updateShapeBuffer() {
        guard let shapeDataBuffer = shapeDataBuffer else { return }
        
        var shapeData: [Float] = []
        for shape in baseShapes {
            shapeData.append(contentsOf: shape.asFloatArray)
        }
        
        while shapeData.count < kMaxShapes * kFloatsPerShape {
            shapeData.append(0)
        }
        
        _ = shapeData.withUnsafeBytes { ptr in
            memcpy(shapeDataBuffer.contents(), ptr.baseAddress!, ptr.count)
        }
    }
    
    private func updateOverlayShapeBuffer() {
        guard let overlayShapeBuffer = overlayShapeBuffer else { return }
        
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
    
    private func updateUniforms() {
        guard let baseMetalView = baseMetalView,
              let geometryUniformsBuffer = geometryUniformsBuffer,
              let renderUniformsBuffer = renderUniformsBuffer else { return }
        
        let width = Float(baseMetalView.drawableSize.width)
        let height = Float(baseMetalView.drawableSize.height)
        let size = SIMD2<Float>(width, height)
        
        let isDark = params?.isDark ?? false
        
        // Update container glass settings based on theme
        var containerGlass = containerGlassSettings
        if isDark {
            containerGlass = containerGlass.copyWith(glassColor: SIMD4<Float>(0, 0, 0, 0.5))
        }
        
        var geometryUniforms = GeometryUniforms(
            size: size,
            refractiveIndex: containerGlass.refractiveIndex,
            thickness: containerGlass.effectiveThickness,
            blend: containerGlass.blend,
            numShapes: baseShapes.count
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
            numShapes: Float(baseShapes.count),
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
        guard let overlayGeometryUniformsBuffer = overlayGeometryUniformsBuffer,
              let overlayRenderUniformsBuffer = overlayRenderUniformsBuffer else { return }
        
        let indicatorGlass = indicatorGlassSettings
        let isLifted = params?.isLifted ?? false
        let visibility: Float = isLifted ? 1.0 : 0.0
        
        var overlayGeometryUniforms = GeometryUniforms(
            size: size,
            refractiveIndex: indicatorGlass.refractiveIndex,
            thickness: indicatorGlass.effectiveThickness * visibility,
            blend: indicatorGlass.blend,
            numShapes: overlayShapes.count
        )
        memcpy(
            overlayGeometryUniformsBuffer.contents(),
            &overlayGeometryUniforms,
            MemoryLayout<GeometryUniforms>.stride
        )
        
        // Calculate lens center from first overlay shape
        var lensCenter = SIMD2<Float>(0.5, 0.5)
        if let firstShape = overlayShapes.first {
            lensCenter = SIMD2<Float>(
                firstShape.centerX / size.x,
                firstShape.centerY / size.y
            )
        }
        
        var overlayRenderUniforms = RenderUniforms(
            size: size,
            geometryOffset: .zero,
            geometrySize: size,
            glassColor: SIMD4<Float>(
                indicatorGlass.glassColor.x,
                indicatorGlass.glassColor.y,
                indicatorGlass.glassColor.z,
                indicatorGlass.glassColor.w * visibility
            ),
            refractiveIndex: indicatorGlass.refractiveIndex,
            chromaticAberration: indicatorGlass.effectiveChromaticAberration * visibility,
            thickness: indicatorGlass.effectiveThickness * visibility,
            lightIntensity: indicatorGlass.effectiveLightIntensity * visibility,
            ambientStrength: indicatorGlass.effectiveAmbientStrength,
            saturation: indicatorGlass.effectiveSaturation,
            blur: 0,
            lightDirection: indicatorGlass.lightDirection,
            shadowRadius: indicatorGlass.effectiveShadowRadius * visibility,
            shadowOpacity: indicatorGlass.effectiveShadowOpacity * visibility,
            shadowOffset: indicatorGlass.effectiveShadowOffset * visibility,
            shadowSpread: indicatorGlass.effectiveShadowSpread,
            shadowSoftness: indicatorGlass.effectiveShadowSoftness,
            shadowSampleQuality: Float(indicatorGlass.shadowSampleQuality),
            numShapes: Float(overlayShapes.count),
            blend: indicatorGlass.blend,
            magnification: indicatorGlass.magnification,
            parallaxCompensation: indicatorGlass.parallaxCompensation,
            lensCenter: lensCenter,
            neutralCenter: lensCenter,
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
    
    // MARK: - MTKViewDelegate
    
    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        createTextures()
        setNeedsBackgroundUpdate()
        updateShapesFromParams()
    }
    
    public func draw(in view: MTKView) {
        if view.tag == 1 {
            drawBase(in: view)
        } else if view.tag == 2 {
            drawOverlay(in: view)
        }
    }
    
    // MARK: - Base Layer Rendering
    
    private func drawBase(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let commandQueue = commandQueue,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let geometryTexture = geometryTexture,
              let backgroundTexture = backgroundCapture?.texture,
              let blurIntermediateTexture = blurIntermediateTexture,
              let blurredBackgroundTexture = blurredBackgroundTexture,
              let baseResultTexture = baseResultTexture,
              let geometryPipelineState = geometryPipelineState,
              let finalRenderPipelineState = finalRenderPipelineState,
              let backgroundPipelineState = backgroundPipelineState,
              let blurHorizontalPipelineState = blurHorizontalPipelineState,
              let blurVerticalPipelineState = blurVerticalPipelineState,
              let shapeDataBuffer = shapeDataBuffer,
              let geometryUniformsBuffer = geometryUniformsBuffer,
              let renderUniformsBuffer = renderUniformsBuffer,
              let blurParamsBuffer = blurParamsBuffer,
              let textureSampler = textureSampler else {
            return
        }
        
        captureBackgroundIfNeeded()
        updateUniforms()
        
        let effectiveBlur = containerGlassSettings.effectiveBlur
        let width = Int(view.drawableSize.width)
        let height = Int(view.drawableSize.height)
        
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
        
        // PASS 2: Base Glass Render → baseResultTexture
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
        
        // PASS 3: Render to drawable
        guard let finalPassDescriptor = view.currentRenderPassDescriptor else { return }
        
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: finalPassDescriptor) {
            encoder.setRenderPipelineState(finalRenderPipelineState)
            encoder.setFragmentSamplerState(textureSampler, index: 0)
            encoder.setFragmentBuffer(renderUniformsBuffer, offset: 0, index: 0)
            encoder.setFragmentBuffer(shapeDataBuffer, offset: 0, index: 1)
            encoder.setFragmentTexture(geometryTexture, index: 1)
            encoder.setFragmentTexture(effectiveBlur > 0.01 ? blurredBackgroundTexture : backgroundTexture, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        
        // PASS 4: Create composite for lens (base glass + selected content)
        captureSelectedContentIfNeeded()
        
        if let compositeTexture = compositeTexture, let selectedContentTexture = selectedContentCapture?.texture {
            let compositePassDescriptor = MTLRenderPassDescriptor()
            compositePassDescriptor.colorAttachments[0].texture = compositeTexture
            compositePassDescriptor.colorAttachments[0].loadAction = .clear
            compositePassDescriptor.colorAttachments[0].storeAction = .store
            compositePassDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            
            if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: compositePassDescriptor) {
                // Draw base glass result as background
                encoder.setRenderPipelineState(backgroundPipelineState)
                encoder.setFragmentTexture(baseResultTexture, index: 0)
                encoder.setFragmentSamplerState(textureSampler, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                
                // Draw selected content (lifted icons) on top with alpha blending
                encoder.setFragmentTexture(selectedContentTexture, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                encoder.endEncoding()
            }
        }
        
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
    
    // MARK: - Overlay Layer Rendering
    
    private func drawOverlay(in view: MTKView) {
        guard overlayShapes.count > 0 else {
            // Clear if no overlay shapes
            guard let drawable = view.currentDrawable,
                  let commandQueue = commandQueue,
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
              let commandQueue = commandQueue,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let compositeTexture = compositeTexture,
              let overlayGeometryTexture = overlayGeometryTexture,
              let geometryPipelineState = geometryPipelineState,
              let finalRenderPipelineState = finalRenderPipelineState,
              let overlayShapeBuffer = overlayShapeBuffer,
              let overlayGeometryUniformsBuffer = overlayGeometryUniformsBuffer,
              let overlayRenderUniformsBuffer = overlayRenderUniformsBuffer,
              let textureSampler = textureSampler else {
            return
        }
        
        let width = Int(view.drawableSize.width)
        let height = Int(view.drawableSize.height)
        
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
        
        // PASS 2: Overlay Glass Final Render
        guard let finalPassDescriptor = view.currentRenderPassDescriptor else { return }
        
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: finalPassDescriptor) {
            encoder.setRenderPipelineState(finalRenderPipelineState)
            encoder.setFragmentBuffer(overlayRenderUniformsBuffer, offset: 0, index: 0)
            encoder.setFragmentBuffer(overlayShapeBuffer, offset: 0, index: 1)
            encoder.setFragmentTexture(compositeTexture, index: 0)
            encoder.setFragmentTexture(overlayGeometryTexture, index: 1)
            encoder.setFragmentTexture(compositeTexture, index: 2)
            encoder.setFragmentSamplerState(textureSampler, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
    
    // MARK: - Public Stretch Methods
    
    public func startLensInteraction() {
        guard useMetalRendering else { return }
        
        // Reset velocity tracking
        lastDragNormalizedX = 0
        lastDragTime = CACurrentMediaTime()
        computedVelocity = 0
        velocityAnimator.setValue(0)
        
        lensStretchController?.handleTouchBegan()
    }
    
    public func updateLensStretchTranslation(_ translation: CGPoint) {
        guard useMetalRendering else { return }
        guard let params = params else { return }
        
        // Нормализация translation к -1..1 относительно ширины selection
        let referenceWidth = max(params.selectionWidth, 1.0)
        let normalizedX = translation.x / referenceWidth
        
        // Compute velocity (в нормализованных координатах)
        let currentTime = CACurrentMediaTime()
        let dt = currentTime - lastDragTime
        
        if dt > 0.001 {
            computedVelocity = (normalizedX - lastDragNormalizedX) / CGFloat(dt)
        }
        lastDragNormalizedX = normalizedX
        lastDragTime = currentTime
        
        // Update jelly effect based on velocity
        // Multiplier 15 для выраженного jelly эффекта (как в TabBarIndicator/Slider)
        let jellyOffset = CGSize(width: computedVelocity * 15, height: 0)
        lensStretchController?.handleDrag(translation: jellyOffset)
        
        // Animate velocity для smooth jelly
        velocityAnimator.animateTo(computedVelocity)
    }
    
    public func endLensInteraction() {
        guard useMetalRendering else { return }
        
        // Release jelly
        lensStretchController?.handleTouchEnded()
        velocityAnimator.animateTo(0)
    }
    
    // MARK: - Lifecycle
    
    public override func didMoveToSuperview() {
        super.didMoveToSuperview()
        
        if superview != nil && useMetalRendering {
            setupMetalIfNeeded()
            createTextures()
            setNeedsBackgroundUpdate()
        }
    }
    
    public override func layoutSubviews() {
        super.layoutSubviews()
        
        if isMetalSetup {
            // Расширяем frame Metal views с отрицательным origin для отрисовки за границами
            let extendedFrame = bounds.insetBy(dx: -drawablePadding, dy: -drawablePadding)
            baseMetalView?.frame = extendedFrame
            overlayMetalView?.frame = extendedFrame
            
            // Устанавливаем drawableSize с учетом padding
            let scale = UIScreen.main.scale
            let extendedDrawableSize = CGSize(
                width: extendedFrame.width * scale,
                height: extendedFrame.height * scale
            )
            baseMetalView?.drawableSize = extendedDrawableSize
            overlayMetalView?.drawableSize = extendedDrawableSize
            
            createTextures()
            setNeedsBackgroundUpdate()
            updateShapesFromParams()
            
            bringSubviewToFront(containerView)
            if let overlayMetalView = overlayMetalView {
                bringSubviewToFront(overlayMetalView)
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(size: CGSize, selectionX: CGFloat, selectionWidth: CGFloat, isDark: Bool, isLifted: Bool, transition: ComponentTransition) {
        let params = Params(size: size, selectionX: selectionX, selectionWidth: selectionWidth, isDark: isDark, isLifted: isLifted)
        if self.params == params {
            return
        }
        self.update(params: params, transition: transition)
    }

    private func update(transition: ComponentTransition) {
        guard let params = self.params else {
            return
        }
        self.update(params: params, transition: transition)
    }

    private func updateLens(params: LensParams, animated: Bool) {
        guard let lensView = self.lensView else {
            return
        }

        if self.isApplyingLensParams {
            self.pendingLensParams = params
            return
        }
        self.isApplyingLensParams = true
        let previousParams = self.appliedLensParams

        let transition: ComponentTransition = animated ? .easeInOut(duration: 0.3) : .immediate

        if previousParams?.isLifted != params.isLifted {
            let selector = NSSelectorFromString("setLifted:animated:alongsideAnimations:completion:")
            var shouldScheduleUpdate = false
            var didProcessUpdate = false
            self.pendingLensParams = params
            if let lensView = self.lensView, let method = lensView.method(for: selector) {
                typealias ObjCMethod = @convention(c) (AnyObject, Selector, Bool, Bool, @escaping () -> Void, AnyObject?) -> Void
                let function = unsafeBitCast(method, to: ObjCMethod.self)
                function(lensView, selector, params.isLifted, !transition.animation.isImmediate, { [weak self] in
                    guard let self else {
                        return
                    }
                    let liftedInset: CGFloat = params.isLifted ? 4.0 : -4.0
                    lensView.bounds = CGRect(origin: CGPoint(), size: CGSize(width: params.baseFrame.width + liftedInset * 2.0, height: params.baseFrame.height + liftedInset * 2.0))
                    didProcessUpdate = true
                    if shouldScheduleUpdate {
                        DispatchQueue.main.async { [weak self] in
                            guard let self, let pendingLensParams = self.pendingLensParams else {
                                return
                            }
                            self.isApplyingLensParams = false
                            self.pendingLensParams = nil
                            self.updateLens(params: pendingLensParams, animated: !transition.animation.isImmediate)
                        }
                    }
                }, nil)
            }
            if didProcessUpdate {
                transition.animateView {
                    lensView.center = CGPoint(x: params.baseFrame.midX, y: params.baseFrame.midY)
                }
                self.pendingLensParams = nil
                self.isApplyingLensParams = false
            } else {
                shouldScheduleUpdate = true
            }
        } else {
            transition.animateView {
                let liftedInset: CGFloat = params.isLifted ? 4.0 : -4.0
                lensView.bounds = CGRect(origin: CGPoint(), size: CGSize(width: params.baseFrame.width + liftedInset * 2.0, height: params.baseFrame.height + liftedInset * 2.0))
                lensView.center = CGPoint(x: params.baseFrame.midX, y: params.baseFrame.midY)
            }
            self.isApplyingLensParams = false
        }
    }

    private func updateLiftedLensPosition() {
        // Without this, the lens won't update its bouncing animations unless it's being moved
        if self.isApplyingLensParams {
            return
        }
        guard let lensView = self.lensView else {
            return
        }
        guard let params = self.appliedLensParams else {
            return
        }
        lensView.center = CGPoint(x: params.baseFrame.midX, y: params.baseFrame.midY)
    }

    private func update(params: Params, transition: ComponentTransition) {
        let isFirstTime = self.params == nil
        let transition: ComponentTransition = isFirstTime ? .immediate : transition

        self.params = params

        transition.setFrame(view: self.containerView, frame: CGRect(origin: CGPoint(), size: params.size))
        
        // Only update GlassBackground views if NOT using Metal rendering
        if !useMetalRendering {
            transition.setFrame(view: self.backgroundContainerContainer, frame: CGRect(origin: CGPoint(), size: params.size))
            transition.setFrame(view: self.backgroundContainer, frame: CGRect(origin: CGPoint(), size: params.size))
            self.backgroundContainer.update(size: params.size, isDark: params.isDark, transition: transition)
            transition.setFrame(view: self.backgroundView, frame: CGRect(origin: CGPoint(), size: params.size))
            self.backgroundView.update(size: params.size, cornerRadius: params.size.height * 0.5, isDark: params.isDark, tintColor: GlassBackgroundView.TintColor.init(kind: .panel, color: UIColor(white: params.isDark ? 0.0 : 1.0, alpha: 0.6)), isInteractive: true, transition: transition)
        }
        
        transition.setFrame(view: self.contentView, frame: CGRect(origin: CGPoint(), size: params.size))
        transition.setFrame(view: self.liftedContainerView, frame: CGRect(origin: CGPoint(), size: params.size))

        let baseLensFrame = CGRect(origin: CGPoint(x: max(0.0, min(params.selectionX, params.size.width - params.selectionWidth)), y: 0.0), size: CGSize(width: params.selectionWidth, height: params.size.height))
        
        if useMetalRendering {
            // Update Metal rendering
            updateShapesFromParams()
            needsContentUpdate = true
//            baseMetalView?.setNeedsDisplay()
//            overlayMetalView?.setNeedsDisplay()
        } else if lensView != nil {
            // iOS 26+ native lens
            self.updateLens(params: LensParams(baseFrame: baseLensFrame, isLifted: params.isLifted), animated: !transition.animation.isImmediate)
        } else {
            // Legacy fallback
            if let legacyContentMaskView = self.legacyContentMaskView {
                transition.setFrame(view: legacyContentMaskView, frame: CGRect(origin: CGPoint(), size: params.size))
            }
            if let legacyContentMaskBlobView = self.legacyContentMaskBlobView, let legacyLiftedContentBlobMaskView = self.legacyLiftedContentBlobMaskView, let legacySelectionView = self.legacySelectionView {
                let lensFrame = baseLensFrame.insetBy(dx: 4.0, dy: 4.0)
                let effectiveLensFrame = lensFrame.insetBy(dx: params.isLifted ? -2.0 : 0.0, dy: params.isLifted ? -2.0 : 0.0)
                
                if legacyContentMaskBlobView.image?.size.height != lensFrame.height {
                    legacyContentMaskBlobView.image = generateStretchableFilledCircleImage(diameter: lensFrame.height, color: .black)
                    legacyLiftedContentBlobMaskView.image = legacyContentMaskBlobView.image
                    legacySelectionView.image = generateStretchableFilledCircleImage(diameter: lensFrame.height, color: .white)?.withRenderingMode(.alwaysTemplate)
                }
                transition.setFrame(view: legacyContentMaskBlobView, frame: effectiveLensFrame)
                transition.setFrame(view: legacyLiftedContentBlobMaskView, frame: effectiveLensFrame)
                
                legacySelectionView.tintColor = UIColor(white: params.isDark ? 1.0 : 0.0, alpha: params.isDark ? 0.1 : 0.075)
                transition.setFrame(view: legacySelectionView, frame: effectiveLensFrame)
            }
        }

        transition.setFrame(view: self.restingBackgroundView, frame: CGRect(origin: CGPoint(), size: params.size))
        self.restingBackgroundView.update(isDark: params.isDark)
        transition.setAlpha(view: self.restingBackgroundView, alpha: params.isLifted ? 0.0 : 1.0)

        if params.isLifted {
            if self.liftedDisplayLink == nil {
                self.liftedDisplayLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] _ in
                    guard let self else {
                        return
                    }
                    if self.useMetalRendering {
//                        self.overlayMetalView?.setNeedsDisplay()
                    } else {
                        self.updateLiftedLensPosition()
                    }
                })
            }
        } else if let liftedDisplayLink = self.liftedDisplayLink {
            self.liftedDisplayLink = nil
            liftedDisplayLink.invalidate()
        }
    }
}
