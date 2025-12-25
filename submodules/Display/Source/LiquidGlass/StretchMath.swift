//
//  StretchMath.swift
//  LiquidStretch
//
//  Математические формулы для эффекта squash & stretch
//  Порт из Flutter liquid_glass_renderer
//

import CoreGraphics
import Foundation

/// Namespace для математических функций эффекта растяжения
public enum StretchMath {
    
    // MARK: - Resistance
    
    /// Применяет нелинейное сопротивление к offset.
    /// Чем дальше offset от нуля, тем сильнее сопротивление.
    ///
    /// Формула: `resistedMagnitude = magnitude / (1 + magnitude * resistance)`
    ///
    /// - Parameters:
    ///   - offset: Исходное смещение в пикселях
    ///   - resistance: Коэффициент сопротивления (0 = нет сопротивления, 0.08 = default)
    /// - Returns: Смещение с применённым сопротивлением
    public static func applyResistance(to offset: CGPoint, resistance: CGFloat) -> CGPoint {
        guard resistance > 0 else { return offset }
        
        let magnitude = sqrt(offset.x * offset.x + offset.y * offset.y)
        guard magnitude > 0 else { return .zero }
        
        // Нелинейное затухание: resistedMagnitude = magnitude / (1 + magnitude * resistance)
        let resistedMagnitude = magnitude / (1 + magnitude * resistance)
        let scale = resistedMagnitude / magnitude
        
        return CGPoint(x: offset.x * scale, y: offset.y * scale)
    }
    
    /// Применяет сопротивление к CGSize
    public static func applyResistance(to size: CGSize, resistance: CGFloat) -> CGSize {
        let point = applyResistance(to: CGPoint(x: size.width, y: size.height), resistance: resistance)
        return CGSize(width: point.x, height: point.y)
    }
    
    // MARK: - Stretch Scale
    
    /// Вычисляет масштаб для эффекта squash & stretch с сохранением объёма.
    ///
    /// Алгоритм:
    /// 1. Конвертирует пиксели stretch в относительные значения
    /// 2. Вычисляет базовый масштаб
    /// 3. Применяет коррекцию для сохранения "объёма" (площади)
    ///
    /// - Parameters:
    ///   - stretchPixels: Смещение растяжения в пикселях
    ///   - viewSize: Размер view для нормализации
    ///   - stretchFactor: Множитель силы растяжения (default: 1.0)
    ///   - volumeFactor: Множитель сохранения объёма (default: 0.5)
    /// - Returns: Scale для применения к transform (width = scaleX, height = scaleY)
    public static func computeStretchScale(
        stretchPixels: CGSize,
        viewSize: CGSize,
        stretchFactor: CGFloat = 1.0,
        volumeFactor: CGFloat = 0.5
    ) -> CGSize {
        // Защита от деления на ноль
        guard viewSize.width > 0, viewSize.height > 0 else {
            return CGSize(width: 1, height: 1)
        }
        
        let stretchX = abs(stretchPixels.width)
        let stretchY = abs(stretchPixels.height)
        
        // Конвертация пикселей в относительные значения (0..1)
        let relativeStretchX = stretchX / viewSize.width
        let relativeStretchY = stretchY / viewSize.height
        
        // Базовый масштаб: 1 + relativeStretch * stretchFactor
        let baseScaleX = 1 + relativeStretchX * stretchFactor
        let baseScaleY = 1 + relativeStretchY * stretchFactor
        
        // Вычисление коррекции для сохранения объёма (площади)
        let magnitude = sqrt(relativeStretchX * relativeStretchX + relativeStretchY * relativeStretchY)
        let targetVolume = 1 + magnitude * volumeFactor
        let currentVolume = baseScaleX * baseScaleY
        
        // Коррекция: volumeCorrection = sqrt(targetVolume / currentVolume)
        let volumeCorrection = sqrt(targetVolume / currentVolume)
        
        // Финальный масштаб
        let finalScaleX = baseScaleX * volumeCorrection
        let finalScaleY = baseScaleY * volumeCorrection
        
        return CGSize(width: finalScaleX, height: finalScaleY)
    }
    
    // MARK: - Transform Building
    
    /// Строит CGAffineTransform для эффекта растяжения.
    ///
    /// Порядок трансформаций:
    /// 1. Scale (scaleX, scaleY)
    /// 2. Translate (offsetX, offsetY)
    ///
    /// - Parameters:
    ///   - offset: Смещение в пикселях
    ///   - scale: Масштаб (из computeStretchScale)
    /// - Returns: CGAffineTransform для применения к view
    public static func buildStretchTransform(
        offset: CGSize,
        scale: CGSize
    ) -> CGAffineTransform {
        // Сначала scale, потом translate
        return CGAffineTransform(scaleX: scale.width, y: scale.height)
            .translatedBy(x: offset.width, y: offset.height)
    }
    
    /// Полный расчёт трансформации для эффекта растяжения.
    ///
    /// Комбинирует все шаги:
    /// 1. Применение сопротивления к offset
    /// 2. Вычисление scale с сохранением объёма
    /// 3. Построение transform
    ///
    /// - Parameters:
    ///   - rawOffset: Исходное смещение от drag gesture
    ///   - viewSize: Размер view
    ///   - stretchFactor: Множитель растяжения (default: 0.5)
    ///   - resistance: Сопротивление drag (default: 0.08)
    /// - Returns: CGAffineTransform для применения к view
    public static func computeFullStretchTransform(
        rawOffset: CGSize,
        viewSize: CGSize,
        stretchFactor: CGFloat = 0.5,
        resistance: CGFloat = 0.08
    ) -> CGAffineTransform {
        // 1. Применяем сопротивление
        let resistedOffset = applyResistance(to: rawOffset, resistance: resistance)
        
        // 2. Умножаем на stretchFactor для получения effective stretch
        let effectiveStretch = CGSize(
            width: resistedOffset.width * stretchFactor,
            height: resistedOffset.height * stretchFactor
        )
        
        // 3. Вычисляем scale
        let scale = computeStretchScale(
            stretchPixels: effectiveStretch,
            viewSize: viewSize
        )
        
        // 4. Строим transform
        return buildStretchTransform(offset: effectiveStretch, scale: scale)
    }
}

