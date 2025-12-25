//
//  AppleEasingAnimator.swift
//  MetalPlaygroud
//
//  Lightweight easing animator for CGFloat values (CADisplayLink).
//  Intended for non-spring transitions like lens visibility fade (easeInOut).
//

import QuartzCore
import UIKit

/// Easing animator for a single CGFloat value.
public final class AppleEasingAnimator {
    
    // MARK: - Timing
    
    public enum Timing: Equatable {
        case linear
        case easeInOut
        case easeIn
        case easeOut
        
        func transform(_ t: CGFloat) -> CGFloat {
            let clamped = min(max(t, 0), 1)
            switch self {
            case .linear:
                return clamped
            case .easeInOut:
                // Smoothstep: 3t^2 - 2t^3
                return clamped * clamped * (3 - 2 * clamped)
            case .easeIn:
                // Quadratic ease-in
                return clamped * clamped
            case .easeOut:
                // Quadratic ease-out
                let inv = 1 - clamped
                return 1 - inv * inv
            }
        }
    }
    
    // MARK: - Public Properties
    
    public private(set) var currentValue: CGFloat = 0
    
    public private(set) var targetValue: CGFloat = 0
    
    public var onUpdate: ((CGFloat) -> Void)?
    
    public var onComplete: (() -> Void)?
    
    /// Epsilon used to treat values as equal (prevents restarting every frame).
    public var equalityEpsilon: CGFloat = 0.0001
    
    // MARK: - Private Properties
    
    private var displayLink: CADisplayLink?
    private var isAnimating = false
    
    private var animationStartTime: CFTimeInterval = 0
    private var animationDuration: CFTimeInterval = 0.0
    private var timing: Timing = .easeInOut
    
    private var startValue: CGFloat = 0
    
    // MARK: - Initialization
    
    public init(initialValue: CGFloat = 0) {
        currentValue = initialValue
        targetValue = initialValue
    }
    
    deinit {
        stopAnimation()
    }
    
    // MARK: - Public API
    
    public func setValue(_ value: CGFloat) {
        stopAnimation()
        currentValue = value
        targetValue = value
        onUpdate?(currentValue)
    }
    
    public func animateTo(_ target: CGFloat, duration: CFTimeInterval, timing: Timing = .easeInOut) {
        // Avoid restarting if we're already heading to (or at) the same target.
        if approximatelyEqual(targetValue, target) {
            if !isAnimating {
                // Ensure we're not stuck slightly off target.
                if !approximatelyEqual(currentValue, target) {
                    setValue(target)
                }
            }
            return
        }
        
        targetValue = target
        
        let safeDuration = max(0.0, duration)
        if safeDuration <= 0.000_001 {
            setValue(target)
            onComplete?()
            return
        }
        
        self.timing = timing
        animationDuration = safeDuration
        animationStartTime = CACurrentMediaTime()
        startValue = currentValue
        
        startAnimationIfNeeded()
    }
    
    public func stopAnimation() {
        displayLink?.invalidate()
        displayLink = nil
        isAnimating = false
    }
    
    // MARK: - Internals
    
    private func startAnimationIfNeeded() {
        guard !isAnimating else { return }
        isAnimating = true
        
        displayLink?.invalidate()
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }
    
    @objc private func step(_ displayLink: CADisplayLink) {
        let elapsed = CACurrentMediaTime() - animationStartTime
        let rawT = CGFloat(elapsed / max(animationDuration, 0.000_001))
        let clampedT = min(max(rawT, 0), 1)
        let easedT = timing.transform(clampedT)
        
        currentValue = lerp(from: startValue, to: targetValue, t: easedT)
        onUpdate?(currentValue)
        
        if clampedT >= 1 {
            currentValue = targetValue
            onUpdate?(currentValue)
            stopAnimation()
            onComplete?()
        }
    }
    
    private func lerp(from: CGFloat, to: CGFloat, t: CGFloat) -> CGFloat {
        return from + (to - from) * t
    }
    
    private func approximatelyEqual(_ a: CGFloat, _ b: CGFloat) -> Bool {
        return abs(a - b) <= equalityEpsilon
    }
}






