//
//  LiquidGlassInputBar.swift
//  MetalPlaygroud
//
//  Переиспользуемый компонент ввода с эффектом liquid glass и SDF.
//  Включает: attachButton (слева), textView (центр), actionButton (справа).
//  Использует Metal для рендеринга smooth union эффекта между элементами.
//

import UIKit
import Metal
import MetalKit

// MARK: - Delegate Protocol

/// Протокол делегата для LiquidGlassInputBar
protocol LiquidGlassInputBarDelegate: AnyObject {
    /// Вызывается при нажатии на кнопку attach (слева)
    func inputBarDidTapAttach(_ inputBar: LiquidGlassInputBar)
    
    /// Вызывается при нажатии на кнопку action (справа)
    func inputBarDidTapAction(_ inputBar: LiquidGlassInputBar)
    
    /// Вызывается при изменении текста
    func inputBar(_ inputBar: LiquidGlassInputBar, textDidChange text: String)
    
    /// Вызывается при изменении высоты компонента
    func inputBar(_ inputBar: LiquidGlassInputBar, heightDidChange height: CGFloat)
}

// MARK: - Default Implementation

extension LiquidGlassInputBarDelegate {
    func inputBarDidTapAttach(_ inputBar: LiquidGlassInputBar) {}
    func inputBarDidTapAction(_ inputBar: LiquidGlassInputBar) {}
    func inputBar(_ inputBar: LiquidGlassInputBar, textDidChange text: String) {}
    func inputBar(_ inputBar: LiquidGlassInputBar, heightDidChange height: CGFloat) {}
}

// MARK: - LiquidGlassInputBar

/// Компонент ввода с эффектом liquid glass и SDF smooth union.
/// Содержит кнопку attach слева, текстовое поле в центре и кнопку action справа.
final class LiquidGlassInputBar: UIView {
    
    // MARK: - Public Properties
    
    /// Делегат для обработки событий
    weak var delegate: LiquidGlassInputBarDelegate?
    
    /// Настройки liquid glass эффекта
    var glassSettings: InputBarGlassSettings = .default {
        didSet {
            if metalView != nil {
                updateUniforms()
            }
        }
    }
    
    /// Настройки растяжения (stretch) для желейной анимации
    var stretchSettings: InputBarStretchSettings = .default {
        didSet {
            applyStretchSettings()
        }
    }
    
    /// Текст в поле ввода
    var text: String {
        get { textView.text ?? "" }
        set {
            textView.text = newValue
            placeholderLabel.isHidden = !newValue.isEmpty
            updateActionButtonIcon()
            updateTextViewHeight()
        }
    }
    
    /// Placeholder текст
    var placeholder: String {
        get { placeholderLabel.text ?? "" }
        set { placeholderLabel.text = newValue }
    }
    
    /// Изображение для кнопки attach
    var attachButtonImage: UIImage? = UIImage() //{
//        get { attachButton.configuration?.image }
//        set {
//            var config = attachButton.configuration
//            config?.image = newValue
//            attachButton.configuration = config
//        }
//    }
    
    /// Изображение для кнопки action (когда нет текста)
    var actionButtonEmptyImage: UIImage? = UIImage(systemName: "mic.fill") {
        didSet { updateActionButtonIcon() }
    }
    
    /// Изображение для кнопки action (когда есть текст)
    var actionButtonFilledImage: UIImage? = UIImage(systemName: "arrow.up.circle.fill") {
        didSet { updateActionButtonIcon() }
    }
    
    // MARK: - Layout Constants
    
    private let textFieldMinWidth: CGFloat = 200
    private let textFieldHeight: CGFloat = 50
    private let textFieldCornerRadius: CGFloat = 12
    private let buttonSize: CGFloat = 56
    private let buttonCornerRadius: CGFloat = 28
    private let buttonSpacing: CGFloat = 10
    private let sideInset: CGFloat = 20
    private let textViewMaxHeight: CGFloat = 200
    
    // MARK: - Metal Properties
    
    private var metalView: MTKView!
    private var device: MTLDevice!
    private var commandQueue: MTLCommandQueue!
    
    // MARK: - Glass Effect Pipeline States
    
    private var geometryPipelineState: MTLRenderPipelineState!
    private var finalRenderPipelineState: MTLRenderPipelineState!
    private var backgroundPipelineState: MTLRenderPipelineState!
    
    // MARK: - Blur Compute Pipeline States
    
    private var blurHorizontalPipelineState: MTLComputePipelineState!
    private var blurVerticalPipelineState: MTLComputePipelineState!
    
    // MARK: - Textures
    
    private var geometryTexture: MTLTexture!
    private var blurIntermediateTexture: MTLTexture!
    private var blurredBackgroundTexture: MTLTexture!
    
    // MARK: - IOSurface Background Capture (zero-copy)
    
    private var backgroundCapture: IOSurfaceBackedTextureCapture?
    
    // MARK: - Buffers
    
    private var shapeDataBuffer: MTLBuffer!
    private var geometryUniformsBuffer: MTLBuffer!
    private var renderUniformsBuffer: MTLBuffer!
    private var blurParamsBuffer: MTLBuffer!
    
    // MARK: - Sampler
    
    private var textureSampler: MTLSamplerState!
    
    // MARK: - UI Elements
    
    private var attachButton: UIButton!
    private var textView: UITextView!
    private var placeholderLabel: UILabel!
    private var actionButton: UIButton!
    
    // MARK: - Shape Data
    
    private var shapes: [LiquidGlassShape] = []
    
    // MARK: - Stretch Controllers
    
    private var attachButtonStretchController: StretchableShapeController!
    private var textViewStretchController: StretchableShapeController!
    private var actionButtonStretchController: StretchableShapeController!
    
    // MARK: - Constraints
    
    private var textViewHeightConstraint: NSLayoutConstraint!
    
    // MARK: - State
    
    private var lastTextureSize: CGSize = .zero
    private var isMetalSetup = false
    private var isDraggingAttachButton = false
    private var isDraggingActionButton = false
    private var needsBackgroundUpdate = true
    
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
        setupStretchControllers()
        setupUI()
        setupGestures()
    }
    
    // MARK: - Lifecycle
    
    override func didMoveToWindow() {
        super.didMoveToWindow()
        
        if window != nil && !isMetalSetup {
            setupMetal()
            setupMetalView()
            setupPipeline()
            setupSampler()
            setupBuffers()
            createTextures()
            isMetalSetup = true
        }
    }
    
     private var onceLayoutCapture = false
    
    override func layoutSubviews() {
        super.layoutSubviews()
        
        metalView?.frame = bounds
        
        if isMetalSetup && !onceLayoutCapture {
            onceLayoutCapture = true
            createTextures()
            setNeedsBackgroundUpdate()
        }
        
        updateShapesFromUI()
    }
    
    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        
        if superview != nil {
            setNeedsBackgroundUpdate()
        }
    }
    
    override var intrinsicContentSize: CGSize {
        let height = textViewHeightConstraint?.constant ?? textFieldHeight
        return CGSize(width: UIView.noIntrinsicMetric, height: height)
    }
    
    // MARK: - Public Methods
    
    /// Запрашивает обновление фоновой текстуры на следующем кадре
    /// Вызывайте при изменении контента под компонентом (например при скролле)
    public func setNeedsBackgroundUpdate() {
        needsBackgroundUpdate = true
    }
    
    public func stop() {
        metalView.isPaused = true
    }
    
    public func start() {
        metalView.isPaused = false
    }
    
//    public func setNeedsRedraw() {
//        metalView.setNeedsDisplay()
//    }
    
    private var needsRedraw = false
    
    func setNeedsRedraw() {
        guard !needsRedraw else { return }
        needsRedraw = true
        DispatchQueue.main.async { [weak self] in
            self?.needsRedraw = false
            self?.metalView.setNeedsDisplay()
            print("redraw")
        }
    }
    
    // MARK: - Background Capture
    
    private func captureBackgroundIfNeeded() {
        guard needsBackgroundUpdate else { return }
        needsBackgroundUpdate = false
        captureBackground()
    }
    
    /// Captures the background using IOSurface-backed zero-copy rendering.
    /// The IOSurface memory is shared between Core Graphics and Metal,
    /// so no data copying between CPU and GPU is needed.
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
    
    /// Устанавливает изображение кнопки action с анимацией
    func setActionButtonImage(_ image: UIImage?, animated: Bool) {
        if animated {
            UIView.transition(
                with: actionButton,
                duration: 0.15,
                options: [.transitionCrossDissolve, .allowUserInteraction]
            ) {
//                var config = self.actionButton.configuration
//                config?.image = image
//                self.actionButton.configuration = config
            }
        } else {
//            var config = actionButton.configuration
//            config?.image = image
//            actionButton.configuration = config
        }
    }
    
    // MARK: - Metal Setup
    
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
        metalView.isPaused = true
        metalView.enableSetNeedsDisplay = true
        
        insertSubview(metalView, at: 0)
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
        finalDescriptor.colorAttachments[0].pixelFormat = metalView.colorPixelFormat
        
        // Enable alpha blending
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
        // Shape data buffer (3 shapes: attachButton + textView + actionButton)
        let shapeDataSize = kMaxShapes * kFloatsPerShape * MemoryLayout<Float>.stride
        shapeDataBuffer = device.makeBuffer(length: shapeDataSize, options: .storageModeShared)
        
        // Geometry uniforms buffer
        geometryUniformsBuffer = device.makeBuffer(
            length: MemoryLayout<GeometryUniforms>.stride,
            options: .storageModeShared
        )
        
        // Render uniforms buffer
        renderUniformsBuffer = device.makeBuffer(
            length: MemoryLayout<RenderUniforms>.stride,
            options: .storageModeShared
        )
        
        // Blur params buffer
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
    
    private func createTextures() {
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
    }
    
    // MARK: - Stretch Controllers Setup
    
    private func setupStretchControllers() {
        // Attach button stretch controller
        attachButtonStretchController = StretchableShapeController()
        attachButtonStretchController.viewSize = CGSize(width: buttonSize, height: buttonSize)
        attachButtonStretchController.onStretchUpdate = { [weak self] scale, offset in
            guard let self = self else { return }
            self.updateShapesFromUI()
            self.applyStretchTransform(to: self.attachButton, scale: scale, offset: offset)
        }
        
        // TextView stretch controller
        textViewStretchController = StretchableShapeController()
        textViewStretchController.viewSize = CGSize(width: textFieldMinWidth, height: textFieldHeight)
        textViewStretchController.onStretchUpdate = { [weak self] scale, offset in
            guard let self = self else { return }
            self.updateShapesFromUI()
            if let textView = self.textView {
                self.applyStretchTransform(to: textView, scale: scale, offset: offset)
            }
        }
        
        // Action button stretch controller
        actionButtonStretchController = StretchableShapeController()
        actionButtonStretchController.viewSize = CGSize(width: buttonSize, height: buttonSize)
        actionButtonStretchController.onStretchUpdate = { [weak self] scale, offset in
            guard let self = self else { return }
            self.updateShapesFromUI()
            self.applyStretchTransform(to: self.actionButton, scale: scale, offset: offset)
        }
        
        applyStretchSettings()
    }
    
    private func applyStretchSettings() {
        attachButtonStretchController?.applySettings(stretchSettings)
        textViewStretchController?.applySettings(stretchSettings)
        actionButtonStretchController?.applySettings(stretchSettings)
    }
    
    private func applyStretchTransform(to view: UIView, scale: CGSize, offset: CGSize) {
        let transform = CGAffineTransform(scaleX: scale.width, y: scale.height)
            .translatedBy(
                x: offset.width / scale.width,
                y: offset.height / scale.height
            )
        view.transform = transform
    }
    
    // MARK: - UI Setup
    
    private func setupUI() {
        setupAttachButton()
        setupActionButton()
        setupTextView()
        updateActionButtonIcon()
    }
    
    private func setupAttachButton() {
//        var config = UIButton.Configuration.plain()
//        config.baseForegroundColor = UIColor(red: 20/255.0, green: 26/255.0, blue: 30/255.0, alpha: 1.0)
//        config.image = UIImage(systemName: "paperclip")
//        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
//            pointSize: 20,
//            weight: .semibold
//        )
//        
//        attachButton = UIButton(configuration: config)
//        attachButton.backgroundColor = .clear
//        attachButton.translatesAutoresizingMaskIntoConstraints = false
//        
//        addSubview(attachButton)
    }
    
    private func setupTextView() {
        textView = UITextView()
        textView.font = UIFont.systemFont(ofSize: 17)
        textView.textColor = UIColor(red: 20/255.0, green: 26/255.0, blue: 30/255.0, alpha: 1.0)
        textView.tintColor = UIColor(red: 20/255.0, green: 26/255.0, blue: 30/255.0, alpha: 1.0)
        textView.backgroundColor = .clear
        textView.isScrollEnabled = false
        textView.textContainerInset = UIEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        textView.textContainer.lineFragmentPadding = 0
        textView.delegate = self
        textView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textView)
        
        // Placeholder label
        placeholderLabel = UILabel()
        placeholderLabel.text = "Введите текст..."
        placeholderLabel.font = UIFont.systemFont(ofSize: 17)
        placeholderLabel.textColor = UIColor(red: 187/255.0, green: 197/255.0, blue: 177/255.0, alpha: 1.0)
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        textView.addSubview(placeholderLabel)
        
        textViewHeightConstraint = textView.heightAnchor.constraint(equalToConstant: textFieldHeight)
        
        NSLayoutConstraint.activate([
            // Attach button слева
            attachButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: sideInset),
            attachButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            attachButton.widthAnchor.constraint(equalToConstant: buttonSize),
            attachButton.heightAnchor.constraint(equalToConstant: buttonSize),
            
            // TextView между кнопками
            textView.leadingAnchor.constraint(equalTo: attachButton.trailingAnchor, constant: buttonSpacing),
            textView.trailingAnchor.constraint(equalTo: actionButton.leadingAnchor, constant: -buttonSpacing),
            textView.centerYAnchor.constraint(equalTo: centerYAnchor),
            textView.widthAnchor.constraint(greaterThanOrEqualToConstant: textFieldMinWidth),
            textViewHeightConstraint,
            
            // Action button справа
            actionButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -sideInset),
            actionButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            actionButton.widthAnchor.constraint(equalToConstant: buttonSize),
            actionButton.heightAnchor.constraint(equalToConstant: buttonSize),
            
            // Placeholder
            placeholderLabel.leadingAnchor.constraint(equalTo: textView.leadingAnchor, constant: 14),
            placeholderLabel.topAnchor.constraint(equalTo: textView.topAnchor, constant: 10)
        ])
    }
    
    private func setupActionButton() {
//        var config = UIButton.Configuration.plain()
//        config.baseForegroundColor = UIColor(red: 20/255.0, green: 26/255.0, blue: 30/255.0, alpha: 1.0)
//        config.image = UIImage(systemName: "mic.fill")
//        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
//            pointSize: 20,
//            weight: .semibold
//        )
//        
//        actionButton = UIButton(configuration: config)
//        actionButton.backgroundColor = .clear
//        actionButton.translatesAutoresizingMaskIntoConstraints = false
//        actionButton.addTarget(self, action: #selector(actionButtonTapped), for: .touchUpInside)
//        
//        addSubview(actionButton)
    }
    
    // MARK: - Gesture Setup
    
    private func setupGestures() {
        // Attach button gestures
        let attachButtonTouchGesture = UILongPressGestureRecognizer(
            target: self,
            action: #selector(handleAttachButtonTouch)
        )
        attachButtonTouchGesture.minimumPressDuration = 0
        attachButtonTouchGesture.delegate = self
        attachButton.addGestureRecognizer(attachButtonTouchGesture)
        
        let attachButtonPanGesture = UIPanGestureRecognizer(target: self, action: #selector(handleAttachButtonPan))
        attachButtonPanGesture.delegate = self
        attachButton.addGestureRecognizer(attachButtonPanGesture)
        
        // Action button gestures
        let actionButtonTouchGesture = UILongPressGestureRecognizer(
            target: self,
            action: #selector(handleActionButtonTouch)
        )
        actionButtonTouchGesture.minimumPressDuration = 0
        actionButtonTouchGesture.delegate = self
        actionButton.addGestureRecognizer(actionButtonTouchGesture)
        
        let actionButtonPanGesture = UIPanGestureRecognizer(target: self, action: #selector(handleActionButtonPan))
        actionButtonPanGesture.delegate = self
        actionButton.addGestureRecognizer(actionButtonPanGesture)
        
        // TextView gestures
        let textViewTouchGesture = UILongPressGestureRecognizer(
            target: self,
            action: #selector(handleTextViewTouch)
        )
        textViewTouchGesture.minimumPressDuration = 0.2
        textViewTouchGesture.delegate = self
        textView.addGestureRecognizer(textViewTouchGesture)
        
        let textViewPanGesture = UIPanGestureRecognizer(
            target: self,
            action: #selector(handleTextViewPan)
        )
        textViewPanGesture.delegate = self
        textView.addGestureRecognizer(textViewPanGesture)
    }
    
    // MARK: - Gesture Handlers
    
    @objc private func handleAttachButtonTouch(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            attachButtonStretchController.handleTouchBegan()
        case .ended, .cancelled, .failed:
            if !isDraggingAttachButton {
                attachButtonStretchController.handleTouchEnded()
                delegate?.inputBarDidTapAttach(self)
            }
        default:
            break
        }
    }
    
    @objc private func handleAttachButtonPan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            isDraggingAttachButton = true
        case .changed:
            let translation = gesture.translation(in: self)
            attachButtonStretchController.handleDrag(
                translation: CGSize(width: translation.x, height: translation.y)
            )
        case .ended, .cancelled:
            isDraggingAttachButton = false
            attachButtonStretchController.handleTouchEnded()
        default:
            break
        }
    }
    
    @objc private func handleActionButtonTouch(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            actionButtonStretchController.handleTouchBegan()
        case .ended, .cancelled, .failed:
            if !isDraggingActionButton {
                actionButtonStretchController.handleTouchEnded()
            }
        default:
            break
        }
    }
    
    @objc private func handleActionButtonPan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            isDraggingActionButton = true
        case .changed:
            let translation = gesture.translation(in: self)
            actionButtonStretchController.handleDrag(
                translation: CGSize(width: translation.x, height: translation.y)
            )
        case .ended, .cancelled:
            isDraggingActionButton = false
            actionButtonStretchController.handleTouchEnded()
        default:
            break
        }
    }
    
    @objc private func handleTextViewTouch(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            textViewStretchController.handleTouchBegan()
        case .ended, .cancelled, .failed:
            textViewStretchController.handleTouchEnded()
        default:
            break
        }
    }
    
    @objc private func handleTextViewPan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .changed:
            let translation = gesture.translation(in: self)
            textViewStretchController.handleDrag(
                translation: CGSize(width: translation.x, height: translation.y)
            )
        case .ended, .cancelled:
            textViewStretchController.handleTouchEnded()
        default:
            break
        }
    }
    
    // MARK: - Button Actions
    
    @objc private func actionButtonTapped() {
        delegate?.inputBarDidTapAction(self)
    }
    
    // MARK: - Text View Handling
    
    private func updateTextViewHeight() {
        guard let textView = textView else { return }
        
        let fixedWidth = textView.frame.width
        let newSize = textView.sizeThatFits(CGSize(width: fixedWidth, height: .greatestFiniteMagnitude))
        let newHeight = min(max(textFieldHeight, newSize.height), textViewMaxHeight)
        
        textView.isScrollEnabled = newHeight >= textViewMaxHeight
        
        let oldHeight = textViewHeightConstraint.constant
        
        UIView.animate(withDuration: 0.15, delay: 0, options: .curveEaseOut) {
            self.textViewHeightConstraint.constant = newHeight
            self.layoutIfNeeded()
        } completion: { _ in
            self.textViewStretchController.viewSize = textView.bounds.size
            self.updateShapesFromUI()
            
            if oldHeight != newHeight {
                self.invalidateIntrinsicContentSize()
                self.delegate?.inputBar(self, heightDidChange: newHeight)
            }
        }
        
        setNeedsRedraw()
    }
    
    private func updateActionButtonIcon() {
//        guard let textView = textView, let actionButton = actionButton else { return }
//        
//        let hasText = !textView.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
//        let image = hasText ? actionButtonFilledImage : actionButtonEmptyImage
//        let config = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
//        let configuredImage = image?.withConfiguration(config)
        
//        UIView.transition(
//            with: actionButton,
//            duration: 0.15,
//            options: [.transitionCrossDissolve, .allowUserInteraction]
//        ) {
//            actionButton.configuration?.image = configuredImage
//        }
    }
    
    // MARK: - Shape Data Update
    
    private func updateShapesFromUI() {
        guard metalView != nil else { return }
        
        let scale = Float(metalView.contentScaleFactor)
        
        attachButtonStretchController.viewSize = attachButton.bounds.size
        textViewStretchController.viewSize = textView.bounds.size
        actionButtonStretchController.viewSize = actionButton.bounds.size
        
        // Attach button shape (ellipse for circle)
        let attachButtonShape = LiquidGlassShape(
            type: .ellipse,
            center: SIMD2<Float>(
                Float(attachButton.center.x) * scale,
                Float(attachButton.center.y) * scale
            ),
            size: SIMD2<Float>(
                Float(attachButton.bounds.width) * scale,
                Float(attachButton.bounds.height) * scale
            ),
            cornerRadius: Float(buttonCornerRadius) * scale,
            stretchScale: attachButtonStretchController.stretchScaleSIMD,
            stretchOffset: attachButtonStretchController.stretchOffsetSIMD * scale
        )
        
        // TextView shape (squircle)
        let textViewShape = LiquidGlassShape(
            type: .squircle,
            center: SIMD2<Float>(
                Float(textView.center.x) * scale,
                Float(textView.center.y) * scale
            ),
            size: SIMD2<Float>(
                Float(textView.bounds.width) * scale,
                Float(textView.bounds.height) * scale
            ),
            cornerRadius: Float(textFieldCornerRadius) * scale,
            stretchScale: textViewStretchController.stretchScaleSIMD,
            stretchOffset: textViewStretchController.stretchOffsetSIMD * scale
        )
        
        // Action button shape (ellipse for circle)
        let actionButtonShape = LiquidGlassShape(
            type: .ellipse,
            center: SIMD2<Float>(
                Float(actionButton.center.x) * scale,
                Float(actionButton.center.y) * scale
            ),
            size: SIMD2<Float>(
                Float(actionButton.bounds.width) * scale,
                Float(actionButton.bounds.height) * scale
            ),
            cornerRadius: Float(buttonCornerRadius) * scale,
            stretchScale: actionButtonStretchController.stretchScaleSIMD,
            stretchOffset: actionButtonStretchController.stretchOffsetSIMD * scale
        )
        
        shapes = [attachButtonShape, textViewShape, actionButtonShape]
        
        updateShapeBuffer()
        updateUniforms()
        start()
        let workItem = DispatchWorkItem { [weak self] in
            self?.stop()
        }
        DispatchQueue
            .main.asyncAfter(
                deadline: .now() + 10,
                execute: workItem
            )
//        setNeedsRedraw()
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
        let width = Float(metalView.drawableSize.width)
        let height = Float(metalView.drawableSize.height)
        let size = SIMD2<Float>(width, height)
        
        var geometryUniforms = GeometryUniforms(
            size: size,
            refractiveIndex: glassSettings.refractiveIndex,
            thickness: glassSettings.effectiveThickness,
            blend: glassSettings.blend,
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
            glassColor: glassSettings.effectiveGlassColor,
            refractiveIndex: glassSettings.refractiveIndex,
            chromaticAberration: glassSettings.effectiveChromaticAberration,
            thickness: glassSettings.effectiveThickness,
            lightIntensity: glassSettings.effectiveLightIntensity,
            ambientStrength: glassSettings.effectiveAmbientStrength,
            saturation: glassSettings.effectiveSaturation,
            blur: glassSettings.effectiveBlur,
            lightDirection: glassSettings.lightDirection,
            shadowRadius: glassSettings.effectiveShadowRadius,
            shadowOpacity: glassSettings.effectiveShadowOpacity,
            shadowOffset: glassSettings.effectiveShadowOffset,
            shadowSpread: glassSettings.effectiveShadowSpread,
            shadowSoftness: glassSettings.effectiveShadowSoftness,
            shadowSampleQuality: Float(glassSettings.shadowSampleQuality),
            numShapes: Float(shapes.count),
            blend: glassSettings.blend
        )
        memcpy(
            renderUniformsBuffer.contents(),
            &renderUniforms,
            MemoryLayout<RenderUniforms>.stride
        )
    }
}

// MARK: - MTKViewDelegate

extension LiquidGlassInputBar: MTKViewDelegate {
    
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        createTextures()
        setNeedsBackgroundUpdate()
        updateShapesFromUI()
    }
    
    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let geometryTexture = geometryTexture,
              let backgroundTexture = backgroundCapture?.texture,
              let blurIntermediateTexture = blurIntermediateTexture,
              let blurredBackgroundTexture = blurredBackgroundTexture else {
            return
        }
        
        captureBackgroundIfNeeded()
        updateUniforms()
        
        let effectiveBlur = glassSettings.effectiveBlur
        let width = Int(metalView.drawableSize.width)
        let height = Int(metalView.drawableSize.height)
        
        // PASS 0: Blur Pass (если blur > 0)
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
            // Set background texture (IOSurface-backed, zero-copy)
            encoder.setFragmentTexture(backgroundTexture, index: 0)
            encoder.setFragmentSamplerState(textureSampler, index: 0)
            
            // Draw glass effect
            encoder.setRenderPipelineState(finalRenderPipelineState)
            encoder.setFragmentBuffer(renderUniformsBuffer, offset: 0, index: 0)
            encoder.setFragmentBuffer(shapeDataBuffer, offset: 0, index: 1)
            encoder.setFragmentTexture(geometryTexture, index: 1)
            encoder.setFragmentTexture(effectiveBlur > 0.01 ? blurredBackgroundTexture : backgroundTexture, index: 2)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}

// MARK: - UITextViewDelegate

extension LiquidGlassInputBar: UITextViewDelegate {
    
    func textViewDidChange(_ textView: UITextView) {
        placeholderLabel.isHidden = !textView.text.isEmpty
        updateTextViewHeight()
        updateActionButtonIcon()
        delegate?.inputBar(self, textDidChange: textView.text)
    }
}

// MARK: - UIGestureRecognizerDelegate

extension LiquidGlassInputBar: UIGestureRecognizerDelegate {
    
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        let isLongPress = gestureRecognizer is UILongPressGestureRecognizer
        let isPan = gestureRecognizer is UIPanGestureRecognizer
        let otherIsLongPress = otherGestureRecognizer is UILongPressGestureRecognizer
        let otherIsPan = otherGestureRecognizer is UIPanGestureRecognizer
        
        return (isLongPress && otherIsPan) || (isPan && otherIsLongPress)
    }
}

