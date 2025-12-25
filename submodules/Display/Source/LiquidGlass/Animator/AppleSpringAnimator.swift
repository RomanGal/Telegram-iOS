//
//  AppleSpringAnimator.swift
//  MetalPlaygroud
//
//  Apple-style spring animator с dampingRatio и response параметрами
//  Использует физику damped harmonic oscillator как UISpringTimingParameters
//

import QuartzCore
import UIKit

// MARK: - Apple Spring Parameters

/// Параметры spring анимации в стиле Apple
/// dampingRatio: 0.0-1.0+ (1.0 = critically damped, без колебаний)
/// response: время отклика в секундах (меньше = быстрее)
public struct AppleSpringParameters: Equatable {
    /// Коэффициент демпфирования (0.0 - underdamped с колебаниями, 1.0 - critically damped)
    public let dampingRatio: CGFloat
    
    /// Время отклика в секундах
    public let response: CGFloat
    
    /// Создаёт spring с заданными параметрами
    public init(dampingRatio: CGFloat = 0.85, response: CGFloat = 0.4) {
        self.dampingRatio = max(0.01, dampingRatio) // Защита от деления на 0
        self.response = max(0.01, response)
    }
    
    // MARK: - Presets
    
    /// Interactive spring - быстрая реакция для drag
    public static let interactive = AppleSpringParameters(dampingRatio: 1, response: 0.04)
    
    /// Bouncy spring - лёгкие колебания для приятного эффекта
    public static let bouncy = AppleSpringParameters(dampingRatio: 0.7, response: 0.5)
    
    /// Smooth spring - плавное движение без колебаний
    public static let smooth = AppleSpringParameters(dampingRatio: 0.95, response: 0.4)
    
    /// iOS-like spring - похоже на Liquid Glass iOS 26
    public static let iosLike = AppleSpringParameters(dampingRatio: 0.85, response: 0.35)
    
    /// Snappy spring - быстрый и чёткий
    public static let snappy = AppleSpringParameters(dampingRatio: 0.9, response: 0.25)
    
    /// Snappy visibility - для анимации появления/скрытия линзы (как во Flutter 300ms)
    public static let snappyVisibility = AppleSpringParameters(dampingRatio: 0.85, response: 0.3)
}

// MARK: - Apple Spring Animator (CGSize)

/// Spring animator для CGSize значений с Apple-style физикой
public final class AppleSpringAnimator {
    
    // MARK: - Public Properties
    
    /// Текущее значение
    public private(set) var currentValue: CGSize = .zero
    
    /// Целевое значение
    public var targetValue: CGSize = .zero {
        didSet {
            if targetValue != oldValue {
                captureVelocity()
                startAnimationIfNeeded()
            }
        }
    }
    
    /// Параметры spring
    public var springParameters: AppleSpringParameters = .smooth {
        didSet {
            updateSpringConstants()
        }
    }
    
    /// Callback при обновлении
    public var onUpdate: ((CGSize) -> Void)?
    
    /// Callback при завершении
    public var onComplete: (() -> Void)?
    
    /// Порог завершения
    public var completionThreshold: CGFloat = 0.5
    
    // MARK: - Private Properties
    
    private var displayLink: CADisplayLink?
    private var velocity: CGSize = .zero
    private var isAnimating = false
    
    // Вычисленные spring константы
    private var omega: CGFloat = 0        // natural frequency (ω₀)
    private var dampedOmega: CGFloat = 0  // damped frequency (ω_d)
    private var dampingFactor: CGFloat = 0 // exponential decay factor
    
    // Начальные условия для текущей анимации
    private var animationStartTime: CFTimeInterval = 0
    private var initialPosition: CGSize = .zero
    private var initialVelocity: CGSize = .zero
    
    // MARK: - Initialization
    
    public init(springParameters: AppleSpringParameters = .smooth) {
        self.springParameters = springParameters
        updateSpringConstants()
    }
    
    deinit {
        stopAnimation()
    }
    
    // MARK: - Public Methods
    
    /// Устанавливает значение без анимации
    public func setValue(_ value: CGSize) {
        stopAnimation()
        currentValue = value
        targetValue = value
        velocity = .zero
        onUpdate?(currentValue)
    }
    
    /// Анимирует к целевому значению
    public func animateTo(_ target: CGSize, springParameters: AppleSpringParameters? = nil) {
        if let params = springParameters {
            self.springParameters = params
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
    
    private func updateSpringConstants() {
        let response = springParameters.response
        let dampingRatio = springParameters.dampingRatio
        
        // Natural frequency: ω₀ = 2π / response
        omega = (2 * .pi) / response
        
        // Damped frequency: ω_d = ω₀ * sqrt(1 - ξ²)
        // Только для underdamped (ξ < 1)
        if dampingRatio < 1.0 {
            dampedOmega = omega * sqrt(1 - dampingRatio * dampingRatio)
        } else {
            dampedOmega = 0
        }
        
        // Damping factor for exponential decay: ξ * ω₀
        dampingFactor = dampingRatio * omega
    }
    
    private func captureVelocity() {
        // Сохраняем начальные условия для новой анимации
        animationStartTime = CACurrentMediaTime()
        initialPosition = currentValue
        initialVelocity = velocity
    }
    
    private func startAnimationIfNeeded() {
        guard !isAnimating else { return }
        
        isAnimating = true
        animationStartTime = CACurrentMediaTime()
        initialPosition = currentValue
        initialVelocity = velocity
        
        displayLink?.invalidate()
        displayLink = CADisplayLink(target: self, selector: #selector(updateAnimation))
        displayLink?.add(to: .main, forMode: .common)
    }
    
    @objc private func updateAnimation(_ displayLink: CADisplayLink) {
        let t = CACurrentMediaTime() - animationStartTime
        let dampingRatio = springParameters.dampingRatio
        
        // Вычисляем позицию и velocity для каждой оси
        let (posX, velX) = computeSpringValue(
            target: targetValue.width,
            initial: initialPosition.width,
            initialVelocity: initialVelocity.width,
            time: t,
            dampingRatio: dampingRatio
        )
        
        let (posY, velY) = computeSpringValue(
            target: targetValue.height,
            initial: initialPosition.height,
            initialVelocity: initialVelocity.height,
            time: t,
            dampingRatio: dampingRatio
        )
        
        currentValue = CGSize(width: posX, height: posY)
        velocity = CGSize(width: velX, height: velY)
        
        onUpdate?(currentValue)
        
        // Проверяем завершение
        let distX = abs(targetValue.width - currentValue.width)
        let distY = abs(targetValue.height - currentValue.height)
        let speedX = abs(velocity.width)
        let speedY = abs(velocity.height)
        
        let distance = sqrt(distX * distX + distY * distY)
        let speed = sqrt(speedX * speedX + speedY * speedY)
        
        if distance < completionThreshold && speed < completionThreshold {
            currentValue = targetValue
            velocity = .zero
            onUpdate?(currentValue)
            stopAnimation()
            onComplete?()
        }
    }
    
    /// Вычисляет позицию и velocity для damped harmonic oscillator
    private func computeSpringValue(
        target: CGFloat,
        initial: CGFloat,
        initialVelocity: CGFloat,
        time: CGFloat,
        dampingRatio: CGFloat
    ) -> (position: CGFloat, velocity: CGFloat) {
        
        let x0 = initial - target  // displacement from target
        let v0 = initialVelocity
        let t = time
        
        // Exponential decay factor
        let decay = exp(-dampingFactor * t)
        
        if dampingRatio < 1.0 {
            // Underdamped: колебания
            let wd = dampedOmega
            let cosWt = cos(wd * t)
            let sinWt = sin(wd * t)
            
            // Coefficients A and B from initial conditions:
            // x(0) = A = x0
            // v(0) = -ξω₀A + ω_d*B = v0
            // B = (v0 + ξω₀*x0) / ω_d
            let A = x0
            let B = (v0 + dampingFactor * x0) / max(wd, 0.001)
            
            // Position: x(t) = e^(-ξω₀t) * (A*cos(ω_d*t) + B*sin(ω_d*t))
            let position = target + decay * (A * cosWt + B * sinWt)
            
            // Velocity: derivative of position
            let velocity = decay * (
                (-dampingFactor) * (A * cosWt + B * sinWt) +
                wd * (-A * sinWt + B * cosWt)
            )
            
            return (position, velocity)
            
        } else if dampingRatio == 1.0 {
            // Critically damped: без колебаний, быстро
            // x(t) = (A + B*t) * e^(-ω₀*t)
            // A = x0, B = v0 + ω₀*x0
            let A = x0
            let B = v0 + omega * x0
            
            let position = target + (A + B * t) * decay
            let velocity = (B - omega * (A + B * t)) * decay
            
            return (position, velocity)
            
        } else {
            // Overdamped: без колебаний, медленно
            // Используем два экспоненциальных члена
            let sqrtTerm = sqrt(dampingRatio * dampingRatio - 1)
            let r1 = -omega * (dampingRatio - sqrtTerm)
            let r2 = -omega * (dampingRatio + sqrtTerm)
            
            // Solve for A and B from initial conditions
            let A = (x0 * r2 - v0) / (r2 - r1)
            let B = x0 - A
            
            let exp1 = exp(r1 * t)
            let exp2 = exp(r2 * t)
            
            let position = target + A * exp1 + B * exp2
            let velocity = A * r1 * exp1 + B * r2 * exp2
            
            return (position, velocity)
        }
    }
}

// MARK: - Apple Spring Animator (CGFloat)

/// Spring animator для одиночного CGFloat значения
public final class AppleSingleSpringAnimator {
    
    public private(set) var currentValue: CGFloat = 0
    
    public var targetValue: CGFloat = 0 {
        didSet {
            if targetValue != oldValue {
                captureVelocity()
                startAnimationIfNeeded()
            }
        }
    }
    
    public var springParameters: AppleSpringParameters = .smooth {
        didSet {
            updateSpringConstants()
        }
    }
    
    public var onUpdate: ((CGFloat) -> Void)?
    public var onComplete: (() -> Void)?
    public var completionThreshold: CGFloat = 0.001
    
    private var displayLink: CADisplayLink?
    private var velocity: CGFloat = 0
    private var isAnimating = false
    
    private var omega: CGFloat = 0
    private var dampedOmega: CGFloat = 0
    private var dampingFactor: CGFloat = 0
    
    private var animationStartTime: CFTimeInterval = 0
    private var initialPosition: CGFloat = 0
    private var initialVelocity: CGFloat = 0
    
    public init(springParameters: AppleSpringParameters = .smooth) {
        self.springParameters = springParameters
        updateSpringConstants()
    }
    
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
    
    public func animateTo(_ target: CGFloat, springParameters: AppleSpringParameters? = nil) {
        if let params = springParameters {
            self.springParameters = params
        }
        targetValue = target
    }
    
    public func stopAnimation() {
        displayLink?.invalidate()
        displayLink = nil
        isAnimating = false
    }
    
    private func updateSpringConstants() {
        let response = springParameters.response
        let dampingRatio = springParameters.dampingRatio
        
        omega = (2 * .pi) / response
        
        if dampingRatio < 1.0 {
            dampedOmega = omega * sqrt(1 - dampingRatio * dampingRatio)
        } else {
            dampedOmega = 0
        }
        
        dampingFactor = dampingRatio * omega
    }
    
    private func captureVelocity() {
        animationStartTime = CACurrentMediaTime()
        initialPosition = currentValue
        initialVelocity = velocity
    }
    
    private func startAnimationIfNeeded() {
        guard !isAnimating else { return }
        
        isAnimating = true
        animationStartTime = CACurrentMediaTime()
        initialPosition = currentValue
        initialVelocity = velocity
        
        displayLink?.invalidate()
        displayLink = CADisplayLink(target: self, selector: #selector(updateAnimation))
        displayLink?.add(to: .main, forMode: .common)
    }
    
    @objc private func updateAnimation(_ displayLink: CADisplayLink) {
        let t = CACurrentMediaTime() - animationStartTime
        let dampingRatio = springParameters.dampingRatio
        
        let (position, vel) = computeSpringValue(
            target: targetValue,
            initial: initialPosition,
            initialVelocity: initialVelocity,
            time: t,
            dampingRatio: dampingRatio
        )
        
        currentValue = position
        velocity = vel
        
        onUpdate?(currentValue)
        
        let distance = abs(targetValue - currentValue)
        let speed = abs(velocity)
        
        if distance < completionThreshold && speed < completionThreshold {
            currentValue = targetValue
            velocity = 0
            onUpdate?(currentValue)
            stopAnimation()
            onComplete?()
        }
    }
    
    private func computeSpringValue(
        target: CGFloat,
        initial: CGFloat,
        initialVelocity: CGFloat,
        time: CGFloat,
        dampingRatio: CGFloat
    ) -> (position: CGFloat, velocity: CGFloat) {
        
        let x0 = initial - target
        let v0 = initialVelocity
        let t = time
        let decay = exp(-dampingFactor * t)
        
        if dampingRatio < 1.0 {
            let wd = dampedOmega
            let cosWt = cos(wd * t)
            let sinWt = sin(wd * t)
            
            let A = x0
            let B = (v0 + dampingFactor * x0) / max(wd, 0.001)
            
            let position = target + decay * (A * cosWt + B * sinWt)
            let velocity = decay * (
                (-dampingFactor) * (A * cosWt + B * sinWt) +
                wd * (-A * sinWt + B * cosWt)
            )
            
            return (position, velocity)
            
        } else if dampingRatio == 1.0 {
            let A = x0
            let B = v0 + omega * x0
            
            let position = target + (A + B * t) * decay
            let velocity = (B - omega * (A + B * t)) * decay
            
            return (position, velocity)
            
        } else {
            let sqrtTerm = sqrt(dampingRatio * dampingRatio - 1)
            let r1 = -omega * (dampingRatio - sqrtTerm)
            let r2 = -omega * (dampingRatio + sqrtTerm)
            
            let A = (x0 * r2 - v0) / (r2 - r1)
            let B = x0 - A
            
            let exp1 = exp(r1 * t)
            let exp2 = exp(r2 * t)
            
            let position = target + A * exp1 + B * exp2
            let velocity = A * r1 * exp1 + B * r2 * exp2
            
            return (position, velocity)
        }
    }
}






