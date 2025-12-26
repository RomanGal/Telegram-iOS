//
//  NativePhotoEditorSliderView.swift
//  Telegram
//
//  Created by Белоусов Дмитрий on 25.12.25.
//

import UIKit
import LegacyComponents

@available(iOS 26.0, *)
public final class NativePhotoEditorSliderView: UIControl, UIGestureRecognizerDelegate {
    
    // MARK: - PhotoEditorSliderView callbacks
    
    public var interactionBegan: (() -> Void)!
    public var interactionEnded: (() -> Void)!
    public var reset: (() -> Void)!
    
    let underlyingSlider = UISlider()
    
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
        var trackColor: UIColor!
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
    
    private var viewState: ViewState
    private var currentValue: CGFloat
    private var pendingValue: CGFloat?
    private var suppressValueHandling = false
    private lazy var feedbackGenerator = UISelectionFeedbackGenerator()
    
    private lazy var doubleTapGesture: UITapGestureRecognizer = {
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap))
        recognizer.numberOfTapsRequired = 2
        return recognizer
    }()
    
    private lazy var edgeTapGesture: UITapGestureRecognizer = {
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(handleEdgeTap(_:)))
        recognizer.cancelsTouchesInView = true
        recognizer.isEnabled = viewState.enableEdgeTap
        return recognizer
    }()
    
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
        
        underlyingSlider.isContinuous = true
        underlyingSlider.minimumValue = Float(viewState.minimumValue)
        underlyingSlider.maximumValue = Float(viewState.maximumValue)
        underlyingSlider.addTarget(self, action: #selector(handleValueChanged), for: .valueChanged)
        underlyingSlider.addTarget(self, action: #selector(handleTouchDown), for: .touchDown)
        underlyingSlider.addTarget(self, action: #selector(handleTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        addSubview(underlyingSlider)
        
        addGestureRecognizer(doubleTapGesture)
        addGestureRecognizer(edgeTapGesture)
        edgeTapGesture.delegate = self
        
        applyConfiguration(animated: false)
    }
    
    public override func layoutSubviews() {
        super.layoutSubviews()
        let sliderHeight: CGFloat = max(31.0, viewState.lineSize + 16.0)
        underlyingSlider.frame = bounds.insetBy(dx: 0.0, dy: max(0.0, (bounds.height - sliderHeight) * 0.5))
    }
    
    // MARK: - Configuration
    
    private func applyConfiguration(animated: Bool) {
        underlyingSlider.minimumValue = Float(viewState.minimumValue)
        underlyingSlider.maximumValue = Float(viewState.maximumValue)
        applyAppearance()
        updateInteractionEnabling()
        setValueInternal(currentValue, fromSlider: false, sendActions: false, animated: animated)
    }
    
    private func applyAppearance() {
        underlyingSlider.minimumTrackTintColor = viewState.trackColor
        underlyingSlider.maximumTrackTintColor = viewState.backColor
        layer.borderWidth = viewState.bordered ? 1.0 : 0.0
        layer.borderColor = viewState.trackColor.cgColor
        layer.cornerRadius = viewState.trackCornerRadius
    }
    
    private func updateInteractionEnabling() {
        underlyingSlider.isUserInteractionEnabled = viewState.enablePanHandling
        edgeTapGesture.isEnabled = viewState.enableEdgeTap
    }
    
    // MARK: - Value handling
    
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
    
    private func setValueInternal(_ value: CGFloat, fromSlider: Bool, sendActions: Bool, animated: Bool) {
        let clamped = clampValue(value)
        let snapped = snapValueIfNeeded(clamped)
        let changed = snapped != currentValue
        currentValue = snapped
        
        if !fromSlider || (tapSnappingEnabled && CGFloat(underlyingSlider.value) != snapped) {
            suppressValueHandling = true
            underlyingSlider.setValue(Float(snapped), animated: animated)
            suppressValueHandling = false
        }
        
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
    
    private func handleInteractionBegan() {
        feedbackGenerator.prepare()
        interactionBegan?()
    }
    
    private func handleInteractionEnded() {
        if viewState.limitValueChangedToLatestState, pendingValue != nil {
            pendingValue = nil
            sendActions(for: .valueChanged)
        }
        interactionEnded?()
    }
    
    // MARK: - Actions
    
    @objc private func handleValueChanged() {
        guard !suppressValueHandling else { return }
        let previousValue = currentValue
        setValueInternal(CGFloat(underlyingSlider.value), fromSlider: true, sendActions: true, animated: false)
        if tapSnappingEnabled && previousValue != currentValue {
            feedbackGenerator.selectionChanged()
            feedbackGenerator.prepare()
        }
    }
    
    @objc private func handleTouchDown() {
        handleInteractionBegan()
    }
    
    @objc private func handleTouchUp() {
        handleInteractionEnded()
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
        setValueInternal(value, fromSlider: false, sendActions: true, animated: true)
        handleInteractionEnded()
    }
    
    // MARK: - UIGestureRecognizerDelegate
    
    public override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === edgeTapGesture else {
            return true
        }
        guard viewState.enableEdgeTap else {
            return false
        }
        let location = gestureRecognizer.location(in: self)
        let edgeWidth: CGFloat = 16.0
        if location.x < edgeWidth || location.x > bounds.width - edgeWidth {
            return true
        }
        return false
    }
}

// MARK: - PhotoEditorSliderView

@available(iOS 26.0, *)
extension NativePhotoEditorSliderView: PhotoEditorSliderView {
    
    public var value: CGFloat {
        get { currentValue }
        set { setValueInternal(newValue, fromSlider: false, sendActions: false, animated: false) }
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
            applyConfiguration(animated: false)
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
            applyConfiguration(animated: false)
        }
    }
    
    public var startValue: CGFloat {
        get { viewState.startValue }
        set { viewState.startValue = newValue }
    }
    
    public var lowerBoundValue: CGFloat {
        get { viewState.lowerBoundValue }
        set {
            viewState.lowerBoundValue = max(viewState.minimumValue, min(viewState.maximumValue, newValue))
            currentValue = clampValue(currentValue)
            applyConfiguration(animated: false)
        }
    }
    
    public var minimumUndottedValue: Int {
        get { viewState.minimumUndottedValue }
        set { viewState.minimumUndottedValue = newValue }
    }
    
    public var markValue: CGFloat {
        get { viewState.markValue }
        set { viewState.markValue = newValue }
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
            applyAppearance()
        }
    }
    
    public var knobPadding: CGFloat {
        get { viewState.knobPadding }
        set { viewState.knobPadding = newValue }
    }
    
    public var dotSize: CGFloat {
        get { viewState.dotSize }
        set { viewState.dotSize = newValue }
    }
    
    public var backColor: UIColor! {
        get { viewState.backColor }
        set {
            viewState.backColor = newValue ?? viewState.backColor
            applyAppearance()
        }
    }
    
    public var trackColor: UIColor! {
        get { viewState.trackColor }
        set {
            viewState.trackColor = newValue ?? viewState.trackColor
            applyAppearance()
        }
    }
    
    public var startColor: UIColor! {
        get { viewState.startColor }
        set { viewState.startColor = newValue ?? viewState.startColor }
    }
    
    public var lowerBoundTrackColor: UIColor! {
        get { viewState.lowerBoundTrackColor }
        set {
            viewState.lowerBoundTrackColor = newValue
            applyAppearance()
        }
    }
    
    public var bordered: Bool {
        get { viewState.bordered }
        set {
            viewState.bordered = newValue
            applyAppearance()
        }
    }
    
    public var positionsCount: Int {
        get { viewState.positionsCount }
        set {
            viewState.positionsCount = max(0, newValue)
        }
    }
    
    public var useLinesForPositions: Bool {
        get { viewState.useLinesForPositions }
        set { viewState.useLinesForPositions = newValue }
    }
    
    public var markPositions: Bool {
        get { viewState.markPositions }
        set { viewState.markPositions = newValue }
    }
    
    public var displayEdges: Bool {
        get { viewState.displayEdges }
        set { viewState.displayEdges = newValue }
    }
    
    public var disableSnapToPositions: Bool {
        get { viewState.disableSnapToPositions }
        set { viewState.disableSnapToPositions = newValue }
    }
    
    public var enablePanHandling: Bool {
        get { viewState.enablePanHandling }
        set {
            viewState.enablePanHandling = newValue
            updateInteractionEnabling()
        }
    }
    
    public var enableEdgeTap: Bool {
        get { viewState.enableEdgeTap }
        set {
            viewState.enableEdgeTap = newValue
            updateInteractionEnabling()
        }
    }
    
    public var limitValueChangedToLatestState: Bool {
        get { viewState.limitValueChangedToLatestState }
        set { viewState.limitValueChangedToLatestState = newValue }
    }
    
    public var interfaceOrientation: UIInterfaceOrientation {
        get { viewState.interfaceOrientation }
        set { viewState.interfaceOrientation = newValue }
    }
    
    public func setValue(_ value: CGFloat, animated: Bool) {
        setValueInternal(value, fromSlider: false, sendActions: false, animated: animated)
    }
    
    public func increase() {
        setValueInternal(currentValue + 1.0, fromSlider: false, sendActions: true, animated: false)
    }
    
    public func decrease() {
        setValueInternal(currentValue - 1.0, fromSlider: false, sendActions: true, animated: false)
    }
}
