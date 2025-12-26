//
//  SpringAnimator.swift
//  LiquidStretch
//
//  Пружинный аниматор на CADisplayLink
//  Поддерживает interactive и bouncy spring режимы
//

import QuartzCore
import UIKit

/// Тип spring анимации
public enum SpringType: Equatable {
    /// Интерактивный spring - быстрая реакция во время drag
    case interactive
    /// Упругий spring - bouncy эффект после отпускания
    case bouncy
    /// Плавный spring - мягкое возвращение
    case smooth
    /// Пользовательские параметры spring
    case custom(stiffness: CGFloat, damping: CGFloat)
    
    /// Параметры spring анимации
    var parameters: (stiffness: CGFloat, damping: CGFloat) {
        switch self {
        case .interactive:
            return (stiffness: 0.4, damping: 0.95)
        case .bouncy:
            return (stiffness: 0.15, damping: 0.7)
        case .smooth:
            return (stiffness: 0.2, damping: 0.9)
        case .custom(let stiffness, let damping):
            return (stiffness: stiffness, damping: damping)
        }
    }
}

/// Аниматор для CGPoint/CGSize значений с spring физикой
public final class SpringAnimator {
    
    // MARK: - Public Properties
    
    /// Текущее значение анимации
    public private(set) var currentValue: CGSize = .zero
    
    /// Целевое значение
    public var targetValue: CGSize = .zero {
        didSet {
            if targetValue != oldValue {
                startAnimationIfNeeded()
            }
        }
    }
    
    /// Тип spring анимации
    public var springType: SpringType = .interactive {
        didSet {
            velocity = .zero // Сбрасываем velocity при смене типа
        }
    }
    
    /// Callback при обновлении значения
    public var onUpdate: ((CGSize) -> Void)?
    
    /// Callback при завершении анимации
    public var onComplete: (() -> Void)?
    
    /// Порог для остановки анимации
    public var completionThreshold: CGFloat = 0.5
    
    // MARK: - Private Properties
    
    private var displayLink: CADisplayLink?
    private var velocity: CGSize = .zero
    private var isAnimating = false
    
    // MARK: - Initialization
    
    public init() {}
    
    deinit {
        stopAnimation()
    }
    
    // MARK: - Public Methods
    
    /// Устанавливает значение мгновенно без анимации
    public func setValue(_ value: CGSize) {
        stopAnimation()
        currentValue = value
        targetValue = value
        velocity = .zero
        onUpdate?(currentValue)
    }
    
    /// Анимирует к целевому значению
    public func animateTo(_ target: CGSize, springType: SpringType? = nil) {
        if let type = springType {
            self.springType = type
        }
        targetValue = target
    }
    
    /// Останавливает анимацию
    public func stopAnimation() {
        displayLink?.invalidate()
        displayLink = nil
        isAnimating = false
    }
    
    // MARK: - Private Methods
    
    private func startAnimationIfNeeded() {
        guard !isAnimating else { return }
        
        isAnimating = true
        displayLink?.invalidate()
        displayLink = CADisplayLink(target: self, selector: #selector(updateAnimation))
        displayLink?.add(to: .main, forMode: .common)
    }
    
    @objc private func updateAnimation(_ displayLink: CADisplayLink) {
        let params = springType.parameters
        let stiffness = params.stiffness
        let damping = params.damping
        
        // Spring physics:
        // acceleration = stiffness * (target - current) - damping * velocity
        // velocity += acceleration
        // current += velocity
        
        let dx = targetValue.width - currentValue.width
        let dy = targetValue.height - currentValue.height
        
        // Acceleration
        let ax = stiffness * dx - (1 - damping) * velocity.width
        let ay = stiffness * dy - (1 - damping) * velocity.height
        
        // Update velocity
        velocity.width += ax
        velocity.height += ay
        
        // Apply damping to velocity
        velocity.width *= damping
        velocity.height *= damping
        
        // Update position
        currentValue.width += velocity.width
        currentValue.height += velocity.height
        
        // Notify
        onUpdate?(currentValue)
        
        // Check completion
        let distance = sqrt(dx * dx + dy * dy)
        let speed = sqrt(velocity.width * velocity.width + velocity.height * velocity.height)
        
        if distance < completionThreshold && speed < completionThreshold {
            currentValue = targetValue
            velocity = .zero
            onUpdate?(currentValue)
            stopAnimation()
            onComplete?()
        }
    }
}

// MARK: - CGFloat Spring Animator

/// Аниматор для одиночного CGFloat значения
public final class SingleSpringAnimator {
    
    public private(set) var currentValue: CGFloat = 0
    public var targetValue: CGFloat = 0 {
        didSet {
            if targetValue != oldValue {
                startAnimationIfNeeded()
            }
        }
    }
    
    public var springType: SpringType = .interactive {
        didSet { velocity = 0 }
    }
    
    public var onUpdate: ((CGFloat) -> Void)?
    public var onComplete: (() -> Void)?
    public var completionThreshold: CGFloat = 0.001
    
    private var displayLink: CADisplayLink?
    private var velocity: CGFloat = 0
    private var isAnimating = false
    
    public init() {}
    
    deinit {
        stopAnimation()
    }
    
    public func setValue(_ value: CGFloat) {
        stopAnimation()
        currentValue = value
        targetValue = value
        velocity = 0
        onUpdate?(currentValue)
    }
    
    public func animateTo(_ target: CGFloat, springType: SpringType? = nil) {
        if let type = springType {
            self.springType = type
        }
        targetValue = target
    }
    
    public func stopAnimation() {
        displayLink?.invalidate()
        displayLink = nil
        isAnimating = false
    }
    
    private func startAnimationIfNeeded() {
        guard !isAnimating else { return }
        
        isAnimating = true
        displayLink?.invalidate()
        displayLink = CADisplayLink(target: self, selector: #selector(updateAnimation))
        displayLink?.add(to: .main, forMode: .common)
    }
    
    @objc private func updateAnimation(_ displayLink: CADisplayLink) {
        let params = springType.parameters
        let stiffness = params.stiffness
        let damping = params.damping
        
        let delta = targetValue - currentValue
        let acceleration = stiffness * delta - (1 - damping) * velocity
        
        velocity += acceleration
        velocity *= damping
        currentValue += velocity
        
        onUpdate?(currentValue)
        
        if abs(delta) < completionThreshold && abs(velocity) < completionThreshold {
            currentValue = targetValue
            velocity = 0
            onUpdate?(currentValue)
            stopAnimation()
            onComplete?()
        }
    }
}

