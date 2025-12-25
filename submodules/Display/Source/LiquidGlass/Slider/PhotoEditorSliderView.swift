//
//  PhotoEditorSliderView.swift
//  Display
//
//  Created by Белоусов Дмитрий on 25.12.25.
//

import UIKit
import LegacyComponents

public protocol PhotoEditorSliderView: UIView {
    
    // Callbacks (ObjC blocks without nullability -> IUO in Swift)
    var interactionBegan: (() -> Void)! { get set }
    var interactionEnded: (() -> Void)! { get set }
    var reset: (() -> Void)! { get set }

    // Values
    var value: CGFloat { get set }
    var minimumValue: CGFloat { get set }
    var maximumValue: CGFloat { get set }
    var startValue: CGFloat { get set }
    var lowerBoundValue: CGFloat { get set }
    var minimumUndottedValue: Int { get set }
    var markValue: CGFloat { get set }

    // Appearance (ObjC object pointers -> IUO in Swift)
    var lineSize: CGFloat { get set }
    var trackCornerRadius: CGFloat { get set }
    var knobPadding: CGFloat { get set }
    var dotSize: CGFloat { get set }
    var backColor: UIColor! { get set }
    var trackColor: UIColor! { get set }
    var startColor: UIColor! { get set }
    var lowerBoundTrackColor: UIColor! { get set }
    var bordered: Bool { get set }

    // Modes
    var positionsCount: Int { get set }
    var useLinesForPositions: Bool { get set }
    var markPositions: Bool { get set }
    var displayEdges: Bool { get set }
    var disableSnapToPositions: Bool { get set }
    var enablePanHandling: Bool { get set }
    var enableEdgeTap: Bool { get set }
    var limitValueChangedToLatestState: Bool { get set }
    var interfaceOrientation: UIInterfaceOrientation { get set }

    // Methods
    func setValue(_ value: CGFloat, animated: Bool)
    func increase()
    func decrease()
    
}

// MARK: - TGPhotoEditorSliderView+PhotoEditorSliderView
extension TGPhotoEditorSliderView: PhotoEditorSliderView {
    
}

// MARK: -
public final class LiquidGlassPhotoEditorSliderView: UIControl, PhotoEditorSliderView, UIGestureRecognizerDelegate {
    
    // MARK: - Internal State
    
    private struct ViewState {
        var minimumValue: CGFloat = 0
        var maximumValue: CGFloat = 1
        var startValue: CGFloat = 0
        var lowerBoundValue: CGFloat = 0
        var minimumUndottedValue: Int = -1
        var markValue: CGFloat = 0
        var lineSize: CGFloat = 4
        var trackCornerRadius: CGFloat = 0
        var knobPadding: CGFloat = 19
        var dotSize: CGFloat = 10.5
        var backColor: UIColor
        var trackColor: UIColor
        var startColor: UIColor
        var lowerBoundTrackColor: UIColor?
        var bordered: Bool = false
        var positionsCount: Int = 0
        var useLinesForPositions: Bool = false
        var markPositions: Bool = true
        var displayEdges: Bool = false
        var disableSnapToPositions: Bool = false
        var enablePanHandling: Bool = true
        var enableEdgeTap: Bool = false
        var limitValueChangedToLatestState: Bool = false
        var interfaceOrientation: UIInterfaceOrientation = .unknown
        
        init(backColor: UIColor, trackColor: UIColor, startColor: UIColor) {
            self.backColor = backColor
            self.trackColor = trackColor
            self.startColor = startColor
        }
    }
    
    // MARK: - Callbacks (PhotoEditorSliderView)
    
    public var interactionBegan: (() -> Void)!
    public var interactionEnded: (() -> Void)!
    public var reset: (() -> Void)!
    
    // MARK: - Public Properties
    
    public var value: CGFloat {
        get { currentValue }
        set { setValueInternal(newValue, fromSlider: false, sendActions: false) }
    }
    
    public var minimumValue: CGFloat {
        get { viewState.minimumValue }
        set {
            viewState.minimumValue = newValue
            if viewState.maximumValue < viewState.minimumValue {
                viewState.maximumValue = viewState.minimumValue
            }
            viewState.lowerBoundValue = max(viewState.lowerBoundValue, viewState.minimumValue)
            currentValue = clampValue(currentValue)
            setNeedsLayout()
        }
    }
    
    public var maximumValue: CGFloat {
        get { viewState.maximumValue }
        set {
            viewState.maximumValue = newValue
            if viewState.minimumValue > viewState.maximumValue {
                viewState.minimumValue = viewState.maximumValue
            }
            currentValue = clampValue(currentValue)
            setNeedsLayout()
        }
    }
    
    public var startValue: CGFloat {
        get { viewState.startValue }
        set {
            viewState.startValue = newValue
            setNeedsLayout()
        }
    }
    
    public var lowerBoundValue: CGFloat {
        get { viewState.lowerBoundValue }
        set {
            viewState.lowerBoundValue = max(viewState.minimumValue, min(viewState.maximumValue, newValue))
            currentValue = clampValue(currentValue)
            setNeedsLayout()
        }
    }
    
    public var minimumUndottedValue: Int {
        get { viewState.minimumUndottedValue }
        set {
            viewState.minimumUndottedValue = newValue
            setNeedsLayout()
        }
    }
    
    public var markValue: CGFloat {
        get { viewState.markValue }
        set {
            viewState.markValue = newValue
            setNeedsLayout()
        }
    }
    
    public var lineSize: CGFloat {
        get { viewState.lineSize }
        set {
            viewState.lineSize = newValue
            setNeedsLayout()
        }
    }
    
    public var trackCornerRadius: CGFloat {
        get { viewState.trackCornerRadius }
        set {
            viewState.trackCornerRadius = newValue
            setNeedsLayout()
        }
    }
    
    public var knobPadding: CGFloat {
        get { viewState.knobPadding }
        set {
            viewState.knobPadding = newValue
            setNeedsLayout()
        }
    }
    
    public var dotSize: CGFloat {
        get { viewState.dotSize }
        set {
            viewState.dotSize = newValue
            setNeedsLayout()
        }
    }
    
    public var backColor: UIColor! {
        get { viewState.backColor }
        set {
            viewState.backColor = newValue ?? viewState.backColor
            setNeedsLayout()
        }
    }
    
    public var trackColor: UIColor! {
        get { viewState.trackColor }
        set {
            viewState.trackColor = newValue ?? viewState.trackColor
            setNeedsLayout()
        }
    }
    
    public var startColor: UIColor! {
        get { viewState.startColor }
        set {
            viewState.startColor = newValue ?? viewState.startColor
            setNeedsLayout()
        }
    }
    
    public var lowerBoundTrackColor: UIColor! {
        get { viewState.lowerBoundTrackColor }
        set {
            viewState.lowerBoundTrackColor = newValue
            setNeedsLayout()
        }
    }
    
    public var bordered: Bool {
        get { viewState.bordered }
        set {
            viewState.bordered = newValue
            setNeedsLayout()
        }
    }
    
    public var positionsCount: Int {
        get { viewState.positionsCount }
        set {
            viewState.positionsCount = max(0, newValue)
            updateGestureEnabling()
            setNeedsLayout()
        }
    }
    
    public var useLinesForPositions: Bool {
        get { viewState.useLinesForPositions }
        set {
            viewState.useLinesForPositions = newValue
            setNeedsLayout()
        }
    }
    
    public var markPositions: Bool {
        get { viewState.markPositions }
        set {
            viewState.markPositions = newValue
            setNeedsLayout()
        }
    }
    
    public var displayEdges: Bool {
        get { viewState.displayEdges }
        set {
            viewState.displayEdges = newValue
            setNeedsLayout()
        }
    }
    
    public var disableSnapToPositions: Bool {
        get { viewState.disableSnapToPositions }
        set {
            viewState.disableSnapToPositions = newValue
            updateGestureEnabling()
            setNeedsLayout()
        }
    }
    
    public var enablePanHandling: Bool {
        get { viewState.enablePanHandling }
        set {
            viewState.enablePanHandling = newValue
            updateGestureEnabling()
        }
    }
    
    public var enableEdgeTap: Bool {
        get { viewState.enableEdgeTap }
        set {
            viewState.enableEdgeTap = newValue
            updateGestureEnabling()
        }
    }
    
    public var limitValueChangedToLatestState: Bool {
        get { viewState.limitValueChangedToLatestState }
        set {
            viewState.limitValueChangedToLatestState = newValue
        }
    }
    
    public var interfaceOrientation: UIInterfaceOrientation {
        get { viewState.interfaceOrientation }
        set {
            viewState.interfaceOrientation = newValue
            setNeedsLayout()
        }
    }
    
    // MARK: - Private Properties
    
    private let sliderView = LiquidGlassSliderView()
//    private let overlayView = SliderOverlayView()
    
    private lazy var doubleTapGesture: UITapGestureRecognizer = {
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap))
        recognizer.numberOfTapsRequired = 2
        recognizer.isEnabled = false
        return recognizer
    }()
    
    private lazy var edgeTapGesture: UITapGestureRecognizer = {
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(handleEdgeTap(_:)))
        recognizer.cancelsTouchesInView = true
        recognizer.isEnabled = viewState.enableEdgeTap
        return recognizer
    }()
    
    private var viewState: ViewState
    private var currentValue: CGFloat
    private var pendingValue: CGFloat?
    private var suppressHandling = false
    private var tapDependencyConfigured = false
    private var desiredThumbSize = CGSize(width: 38, height: 24)
    private var feedbackGenerator: UISelectionFeedbackGenerator?
    
    private var tapSnappingEnabled: Bool {
        viewState.positionsCount > 1 && !viewState.disableSnapToPositions
    }
    
    // MARK: - Init
    
    public override init(frame: CGRect) {
        let backColor = TGPhotoEditorInterfaceAssets.sliderBackColor()!
        let trackColor = TGPhotoEditorInterfaceAssets.sliderTrackColor()!
        self.viewState = ViewState(backColor: backColor, trackColor: trackColor, startColor: trackColor)
        self.currentValue = viewState.startValue
        super.init(frame: frame)
        commonInit()
    }
    
    public required init?(coder: NSCoder) {
        let backColor = TGPhotoEditorInterfaceAssets.sliderBackColor()!
        let trackColor = TGPhotoEditorInterfaceAssets.sliderTrackColor()!
        self.viewState = ViewState(backColor: backColor, trackColor: trackColor, startColor: trackColor)
        self.currentValue = viewState.startValue
        super.init(coder: coder)
        commonInit()
    }
    
    private func commonInit() {
        backgroundColor = .clear
        viewState.knobPadding = desiredThumbSize.width * 0.5
        
        sliderView.delegate = self
        sliderView.backgroundColor = .clear
        sliderView.fillColor = viewState.trackColor
        sliderView.trackColor = viewState.backColor
        sliderView.trackHeight = viewState.lineSize
        sliderView.thumbSize = desiredThumbSize
        addSubview(sliderView)
        
//        overlayView.isUserInteractionEnabled = false
//        self.addSubview(overlayView)
        
        addGestureRecognizer(doubleTapGesture)
        addGestureRecognizer(edgeTapGesture)
        edgeTapGesture.delegate = self
        
        feedbackGenerator = UISelectionFeedbackGenerator()
        updateGestureEnabling()
        setNeedsLayout()
    }
    
    // MARK: - Layout
    
    public override func layoutSubviews() {
        super.layoutSubviews()
        
        sliderView.frame = bounds
//        overlayView.frame = sliderView.frame
        
        applySliderConfiguration()
//        overlayView.state = makeOverlayState()
        configureTapDependenciesIfNeeded()
    }
    
    private func applySliderConfiguration() {
        sliderView.minimumValue = Float(viewState.minimumValue)
        sliderView.maximumValue = Float(viewState.maximumValue)
        sliderView.fillColor = viewState.trackColor
        sliderView.trackColor = viewState.backColor
        sliderView.trackHeight = viewState.lineSize
        sliderView.thumbSize = desiredThumbSize
        sliderView.setPanEnabled(viewState.enablePanHandling)
        
        suppressHandling = true
        sliderView.value = Float(currentValue)
        suppressHandling = false
    }
    
    private func fallbackThumbFrame(for size: CGSize) -> CGRect {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        return CGRect(origin: CGPoint(x: center.x - size.width * 0.5, y: center.y - size.height * 0.5), size: size)
    }
    
    private func configureTapDependenciesIfNeeded() {
        guard !tapDependencyConfigured, let tapGesture = sliderView.tapGestureRecognizer else {
            return
        }
        tapGesture.require(toFail: doubleTapGesture)
        tapDependencyConfigured = true
    }
    
    // MARK: - Value Handling
    
    public func setValue(_ value: CGFloat, animated: Bool) {
        if animated {
            UIView.animate(withDuration: 0.15) {
                self.setValueInternal(value, fromSlider: false, sendActions: false)
                self.layoutIfNeeded()
            }
        } else {
            setValueInternal(value, fromSlider: false, sendActions: false)
        }
    }
    
    public func increase() {
        setValueInternal(currentValue + 1, fromSlider: false, sendActions: true)
    }
    
    public func decrease() {
        setValueInternal(currentValue - 1, fromSlider: false, sendActions: true)
    }
    
    private func setValueInternal(_ value: CGFloat, fromSlider: Bool, sendActions: Bool) {
        let clamped = clampValue(value)
        let snapped = snapValueIfNeeded(clamped)
        let changed = snapped != currentValue
        currentValue = snapped
        
        if !fromSlider {
            suppressHandling = true
            sliderView.value = Float(snapped)
            suppressHandling = false
        }
        
//        overlayView.state = makeOverlayState()
        
        if sendActions {
            if fromSlider && viewState.limitValueChangedToLatestState {
                if changed {
                    pendingValue = snapped
                }
            } else if changed {
                self.sendActions(for: .valueChanged)
            }
        }
    }
    
    private func clampValue(_ value: CGFloat) -> CGFloat {
        let lowerBound = viewState.lowerBoundValue > viewState.minimumValue ? viewState.lowerBoundValue : viewState.minimumValue
        return min(viewState.maximumValue, max(lowerBound, value))
    }
    
    private func snapValueIfNeeded(_ value: CGFloat) -> CGFloat {
        guard tapSnappingEnabled, viewState.maximumValue > viewState.minimumValue, viewState.positionsCount > 1 else {
            return value
        }
        let step = (viewState.maximumValue - viewState.minimumValue) / CGFloat(viewState.positionsCount - 1)
        guard step > 0 else { return value }
        let snapped = round((value - viewState.minimumValue) / step) * step + viewState.minimumValue
        return clampValue(snapped)
    }
    
    private func makeOverlayState() -> SliderOverlayView.State {
        let thumbSize = sliderView.thumbFrame(in: sliderView)?.size ?? (sliderView.thumbSize == .zero ? desiredThumbSize : sliderView.thumbSize)
        let isVertical: Bool
        switch viewState.interfaceOrientation {
        case .portrait, .portraitUpsideDown:
            isVertical = true
        case .landscapeLeft, .landscapeRight:
            isVertical = false
        default:
            isVertical = bounds.height > bounds.width
        }
        let startValue = min(max(viewState.startValue, viewState.minimumValue), viewState.maximumValue)
        return SliderOverlayView.State(
            minimumValue: viewState.minimumValue,
            maximumValue: viewState.maximumValue,
            startValue: startValue,
            value: currentValue,
            lowerBoundValue: viewState.lowerBoundValue,
            minimumUndottedValue: viewState.minimumUndottedValue,
            markValue: viewState.markValue,
            lineSize: viewState.lineSize,
            trackCornerRadius: viewState.trackCornerRadius,
            knobPadding: viewState.knobPadding,
            dotSize: viewState.dotSize,
            backColor: viewState.backColor,
            trackColor: viewState.trackColor,
            startColor: viewState.startColor,
            lowerBoundTrackColor: viewState.lowerBoundTrackColor,
            bordered: viewState.bordered,
            positionsCount: viewState.positionsCount,
            useLinesForPositions: viewState.useLinesForPositions,
            markPositions: viewState.markPositions,
            displayEdges: viewState.displayEdges,
            thumbSize: thumbSize,
            isVertical: isVertical
        )
    }
    
    // MARK: - Gestures
    
    private func updateGestureEnabling() {
        doubleTapGesture.isEnabled = !tapSnappingEnabled
        edgeTapGesture.isEnabled = viewState.enableEdgeTap
        sliderView.setPanEnabled(viewState.enablePanHandling)
    }
    
    @objc private func handleDoubleTap() {
        reset?()
    }
    
    @objc private func handleEdgeTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        
        let location = recognizer.location(in: self)
        let edgeWidth: CGFloat = 16.0
        var newValue: CGFloat?
        
        if location.x < edgeWidth {
            newValue = viewState.minimumValue
        } else if location.x > bounds.width - edgeWidth {
            newValue = viewState.maximumValue
        }
        
        guard let value = newValue else {
            return
        }
        
        handleInteractionBegan()
        setValueInternal(value, fromSlider: false, sendActions: true)
        handleInteractionEnded()
    }
    
    public override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === edgeTapGesture {
            guard viewState.enableEdgeTap else { return false }
            
            let location = gestureRecognizer.location(in: self)
            let edgeWidth: CGFloat = 16.0
            guard location.x < edgeWidth || location.x > bounds.width - edgeWidth else {
                return false
            }
            
            if let thumbFrame = sliderView.thumbFrame(in: self)?.insetBy(dx: -8.0, dy: -8.0), thumbFrame.contains(location) {
                return false
            }
        }
        return true
    }
    
    // MARK: - Interaction callbacks
    
    private func handleInteractionBegan() {
        feedbackGenerator?.prepare()
        interactionBegan?()
    }
    
    private func handleInteractionEnded() {
        if viewState.limitValueChangedToLatestState, pendingValue != nil {
            pendingValue = nil
            sendActions(for: .valueChanged)
        }
        interactionEnded?()
    }
}

// MARK: - LiquidGlassSliderViewDelegate

extension LiquidGlassPhotoEditorSliderView: LiquidGlassSliderViewDelegate {
    func sliderViewDidBeginInteraction(_ view: LiquidGlassSliderView) {
        handleInteractionBegan()
    }
    
    func sliderViewDidEndInteraction(_ view: LiquidGlassSliderView) {
        handleInteractionEnded()
    }
    
    func sliderView(_ view: LiquidGlassSliderView, didChangeValue value: Float) {
        guard !suppressHandling else { return }
        let previousValue = currentValue
        setValueInternal(CGFloat(value), fromSlider: true, sendActions: true)
        
        if tapSnappingEnabled && previousValue != currentValue {
            feedbackGenerator?.selectionChanged()
            feedbackGenerator?.prepare()
        }
    }
}

// MARK: - Overlay

private final class SliderOverlayView: UIView {
    
    struct State {
        var minimumValue: CGFloat
        var maximumValue: CGFloat
        var startValue: CGFloat
        var value: CGFloat
        var lowerBoundValue: CGFloat
        var minimumUndottedValue: Int
        var markValue: CGFloat
        var lineSize: CGFloat
        var trackCornerRadius: CGFloat
        var knobPadding: CGFloat
        var dotSize: CGFloat
        var backColor: UIColor
        var trackColor: UIColor
        var startColor: UIColor
        var lowerBoundTrackColor: UIColor?
        var bordered: Bool
        var positionsCount: Int
        var useLinesForPositions: Bool
        var markPositions: Bool
        var displayEdges: Bool
        var thumbSize: CGSize
        var isVertical: Bool
    }
    
    var state: State? {
        didSet {
            setNeedsDisplay()
        }
    }
    
    override func draw(_ rect: CGRect) {
        guard let state, let context = UIGraphicsGetCurrentContext() else { return }
        
        let range = state.maximumValue - state.minimumValue
        guard range > 0.0001 else { return }
        
        let thumbDimension = state.isVertical ? state.thumbSize.height : state.thumbSize.width
        let padding = max(state.knobPadding, thumbDimension * 0.5)
        let trackLength = (state.isVertical ? rect.height : rect.width) - padding * 2.0
        guard trackLength > 0 else { return }
        
        let trackOrigin = padding
        let trackLineSize = max(1, state.lineSize)
        let centerOffset = (state.isVertical ? rect.width : rect.height - trackLineSize) / 2.0
        
        let trackRect: CGRect
        if state.isVertical {
            trackRect = CGRect(x: centerOffset, y: trackOrigin, width: trackLineSize, height: trackLength)
        } else {
            trackRect = CGRect(x: trackOrigin, y: centerOffset, width: trackLength, height: trackLineSize)
        }
        
        func fillRounded(_ rect: CGRect, color: UIColor) {
            if state.trackCornerRadius > 0 {
                let radius = min(state.trackCornerRadius, min(rect.width, rect.height) * 0.5)
                let path = UIBezierPath(roundedRect: rect, cornerRadius: radius)
                context.addPath(path.cgPath)
                context.setFillColor(color.cgColor)
                context.fillPath()
            } else {
                context.setFillColor(color.cgColor)
                context.fill(rect)
            }
        }
        
        func position(for value: CGFloat) -> CGFloat {
            let progress = (value - state.minimumValue) / range
            if state.isVertical {
                return trackRect.maxY - trackLength * progress
            } else {
                return trackRect.minX + trackLength * progress
            }
        }
        
        let startPosition = position(for: state.startValue)
        let knobPosition = position(for: state.value)
        let lowerBoundPosition = position(for: state.lowerBoundValue)
        
        if state.bordered {
            let shadowRect = trackRect.insetBy(dx: -1.0, dy: -1.0)
            context.setFillColor(UIColor(white: 0, alpha: 0.6).cgColor)
            context.fill(shadowRect)
        }
        
        fillRounded(trackRect, color: state.backColor)
        
        if state.lowerBoundValue > state.minimumValue, let lowerColor = state.lowerBoundTrackColor {
            let lowerRect: CGRect
            if state.isVertical {
                lowerRect = CGRect(x: trackRect.minX, y: lowerBoundPosition, width: trackRect.width, height: trackRect.maxY - lowerBoundPosition)
            } else {
                lowerRect = CGRect(x: trackRect.minX, y: trackRect.minY, width: max(0, lowerBoundPosition - trackRect.minX), height: trackRect.height)
            }
            fillRounded(lowerRect, color: lowerColor)
        }
        
        let fillStart = min(startPosition, knobPosition)
        let fillEnd = max(startPosition, knobPosition)
        let fillRect: CGRect
        if state.isVertical {
            fillRect = CGRect(x: trackRect.minX, y: fillStart, width: trackRect.width, height: fillEnd - fillStart)
        } else {
            fillRect = CGRect(x: fillStart, y: trackRect.minY, width: fillEnd - fillStart, height: trackRect.height)
        }
        
        fillRounded(fillRect, color: state.trackColor)
        
        if state.markValue > state.minimumValue && state.markValue < state.maximumValue {
            let markPosition = position(for: state.markValue)
            let markRect: CGRect
            if state.isVertical {
                markRect = CGRect(x: trackRect.midX - 1.0, y: markPosition - 6.0, width: 2.0, height: 12.0)
            } else {
                markRect = CGRect(x: markPosition - 1.0, y: trackRect.midY - 6.0, width: 2.0, height: 12.0)
            }
            context.setFillColor(state.trackColor.cgColor)
            context.fill(markRect)
        }
        
        if state.displayEdges {
            let edgeSize = CGSize(width: 4.0, height: 12.0)
            let startRect: CGRect
            let endRect: CGRect
            if state.isVertical {
                startRect = CGRect(x: trackRect.midX - edgeSize.width * 0.5, y: trackRect.minY - edgeSize.height * 0.5, width: edgeSize.width, height: edgeSize.height)
                endRect = CGRect(x: trackRect.midX - edgeSize.width * 0.5, y: trackRect.maxY - edgeSize.height * 0.5, width: edgeSize.width, height: edgeSize.height)
            } else {
                startRect = CGRect(x: trackRect.minX - edgeSize.width * 0.5, y: trackRect.midY - edgeSize.height * 0.5, width: edgeSize.width, height: edgeSize.height)
                endRect = CGRect(x: trackRect.maxX - edgeSize.width * 0.5, y: trackRect.midY - edgeSize.height * 0.5, width: edgeSize.width, height: edgeSize.height)
            }
            context.setFillColor(state.startColor.cgColor)
            context.fill(startRect)
            context.setFillColor(state.backColor.cgColor)
            context.fill(endRect)
        }
        
        if state.positionsCount > 1 {
            let highlightStart = min(fillStart, fillEnd)
            let highlightEnd = max(fillStart, fillEnd)
            
            for index in 0..<state.positionsCount {
                if !state.markPositions && index != 0 && index != state.positionsCount - 1 {
                    continue
                }
                if state.minimumUndottedValue >= 0 && index < state.minimumUndottedValue {
                    continue
                }
                
                let fraction = CGFloat(index) / CGFloat(state.positionsCount - 1)
                let markerPosition: CGFloat
                if state.isVertical {
                    markerPosition = trackRect.maxY - trackLength * fraction
                } else {
                    markerPosition = trackRect.minX + trackLength * fraction
                }
                
                let highlighted = markerPosition >= highlightStart - 0.5 && markerPosition <= highlightEnd + 0.5
                let color = highlighted ? state.trackColor : state.backColor
                
                if state.useLinesForPositions {
                    let size = CGSize(width: 4.0, height: 12.0)
                    let lineRect: CGRect
                    if state.isVertical {
                        lineRect = CGRect(x: trackRect.midX - size.width * 0.5, y: markerPosition - size.height * 0.5, width: size.width, height: size.height)
                    } else {
                        lineRect = CGRect(x: markerPosition - size.width * 0.5, y: trackRect.midY - size.height * 0.5, width: size.width, height: size.height)
                    }
                    context.setFillColor(color.cgColor)
                    context.fill(lineRect)
                } else {
                    let outerSize = state.dotSize + 3.0
                    let dotSize = state.dotSize
                    let outerRect: CGRect
                    if state.isVertical {
                        outerRect = CGRect(x: trackRect.midX - outerSize * 0.5, y: markerPosition - outerSize * 0.5, width: outerSize, height: outerSize)
                    } else {
                        outerRect = CGRect(x: markerPosition - outerSize * 0.5, y: trackRect.midY - outerSize * 0.5, width: outerSize, height: outerSize)
                    }
                    context.setFillColor(backgroundColor?.cgColor ?? UIColor.clear.cgColor)
                    context.fillEllipse(in: outerRect)
                    
                    let innerRect = outerRect.insetBy(dx: (outerSize - dotSize) * 0.5, dy: (outerSize - dotSize) * 0.5)
                    context.setFillColor(color.cgColor)
                    context.fillEllipse(in: innerRect)
                }
            }
        }
    }
}
