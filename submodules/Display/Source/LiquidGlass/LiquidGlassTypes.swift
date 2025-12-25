//
//  LiquidGlassTypes.swift
//  MetalPlaygroud
//
//  Created by Roman on 09.12.2025.
//

import Foundation
import simd

// MARK: - Shape Types

/// Типы форм для liquid glass эффекта
public enum LiquidGlassShapeType: Float {
    case none = 0
    case squircle = 1
    case ellipse = 2
    case roundedRect = 3
}

// MARK: - Glass Layers

/// Слои для многопроходного glass рендеринга
/// Позволяет реализовать эффект "стекло поверх стекла"
public enum LiquidGlassLayer: Int {
    /// Базовый слой - рендерится первым, показывает фон
    case base = 0
    /// Overlay слой - рендерится поверх base, показывает уже преломлённый контент base слоя
    case overlay = 1
}

// MARK: - Shape Data

/// Данные одной формы для liquid glass
/// Соответствует структуре в шейдере: 10 floats на форму
/// [type, centerX, centerY, sizeW, sizeH, cornerRadius, stretchScaleX, stretchScaleY, stretchOffsetX, stretchOffsetY]
///
/// Stretch применяется в SDF через инверсную трансформацию координат.
/// Это позволяет cornerRadius корректно масштабироваться при растяжении.
/// Используйте view.bounds (не frame) для size, чтобы избежать дублирования stretch.
public struct LiquidGlassShape {
    public var type: Float           // ShapeType
    public var centerX: Float        // Центр X (из view.center)
    public var centerY: Float        // Центр Y (из view.center)
    public var sizeW: Float          // Ширина (из view.bounds, НЕ frame!)
    public var sizeH: Float          // Высота (из view.bounds, НЕ frame!)
    public var cornerRadius: Float   // Радиус скругления
    
    // Stretch-параметры для SDF
    public var stretchScaleX: Float  // Масштаб по X (1.0 = норма)
    public var stretchScaleY: Float  // Масштаб по Y (1.0 = норма)
    public var stretchOffsetX: Float // Смещение при stretch по X
    public var stretchOffsetY: Float // Смещение при stretch по Y
    
    /// Слой для многопроходного рендеринга (не передаётся в шейдер)
    /// .base - рендерится первым, показывает фон
    /// .overlay - рендерится поверх, показывает уже преломлённый контент
    public var layer: LiquidGlassLayer = .base
    
    public init(
        type: LiquidGlassShapeType,
        center: SIMD2<Float>,
        size: SIMD2<Float>,
        cornerRadius: Float,
        stretchScale: SIMD2<Float> = SIMD2<Float>(1, 1),
        stretchOffset: SIMD2<Float> = .zero,
        layer: LiquidGlassLayer = .base
    ) {
        self.type = type.rawValue
        self.centerX = center.x
        self.centerY = center.y
        self.sizeW = size.x
        self.sizeH = size.y
        self.cornerRadius = cornerRadius
        self.stretchScaleX = stretchScale.x
        self.stretchScaleY = stretchScale.y
        self.stretchOffsetX = stretchOffset.x
        self.stretchOffsetY = stretchOffset.y
        self.layer = layer
    }
    
    /// Преобразование в массив Float для передачи в шейдер
    /// Примечание: layer не включается, т.к. это Swift-side параметр для организации passes
    public var asFloatArray: [Float] {
        return [
            type, centerX, centerY, sizeW, sizeH, cornerRadius,
            stretchScaleX, stretchScaleY, stretchOffsetX, stretchOffsetY
        ]
    }
}

// MARK: - Geometry Pass Uniforms

/// Uniforms для geometry pass шейдера
public struct GeometryUniforms {
    public var uSize: SIMD2<Float>        // Размер текстуры
    public var uRefractiveIndex: Float    // Коэффициент преломления
    public var uChromaticAberration: Float // Хроматическая аберрация (не используется в geometry pass)
    public var uThickness: Float          // Толщина стекла
    public var uBlend: Float              // Blend фактор для smooth union
    public var uNumShapes: Float          // Количество форм
    public var _padding: Float = 0        // Padding для выравнивания
    
    public init(size: SIMD2<Float>, refractiveIndex: Float = 1.4, thickness: Float = 40.0, blend: Float = 20.0, numShapes: Int) {
        self.uSize = size
        self.uRefractiveIndex = refractiveIndex
        self.uChromaticAberration = 0.0
        self.uThickness = thickness
        self.uBlend = blend
        self.uNumShapes = Float(numShapes)
    }
}

// MARK: - Render Pass Uniforms

/// Uniforms для final render pass шейдера
public struct RenderUniforms {
    public var uSize: SIMD2<Float>           // Размер экрана
    public var uGeometryOffset: SIMD2<Float> // Смещение geometry текстуры
    public var uGeometrySize: SIMD2<Float>   // Размер geometry текстуры
    
    // Glass color (RGBA)
    public var uGlassColor: SIMD4<Float>
    
    // Optical properties
    public var uRefractiveIndex: Float       // Коэффициент преломления
    public var uChromaticAberration: Float   // Хроматическая аберрация
    public var uThickness: Float             // Толщина стекла
    public var _padding1: Float = 0
    
    // Light config
    public var uLightIntensity: Float        // Интенсивность света
    public var uAmbientStrength: Float       // Сила ambient освещения
    public var uSaturation: Float            // Насыщенность
    public var uBlur: Float                  // Размытие фона (sigma для Gaussian blur)
    
    // Light direction
    public var uLightDirection: SIMD2<Float> // Направление света (нормализованное)
    
    // Shadow properties
    public var uShadowRadius: Float          // Радиус размытия тени
    public var uShadowOpacity: Float         // Прозрачность тени (0-1)
    public var uShadowOffset: SIMD2<Float>   // Смещение тени в пикселях
    
    // Shadow blur properties
    public var uShadowSpread: Float          // Множитель разброса сэмплов (0.1-1.0)
    public var uShadowSoftness: Float        // Мягкость затухания краёв (0.1-1.0)
    public var uShadowSampleQuality: Float   // Качество сэмплирования (3, 5, или 7)
    public var _padding4: Float = 0          // Padding для выравнивания
    
    // SDF parameters for shadow calculation
    public var uNumShapes: Float             // Количество форм для SDF
    public var uBlend: Float                 // Blend фактор для smooth union
    
    // Magnification (zoom) for lens effect
    public var uMagnification: Float         // Коэффициент увеличения (1.0 = без увеличения)
    public var uParallaxCompensation: Float  // Сила компенсации параллакса (0.0 - 1.0)
    public var uLensCenter: SIMD2<Float>     // Центр линзы в UV координатах
    public var uNeutralCenter: SIMD2<Float>  // Нейтральная позиция (центр выбранного таба) для компенсации параллакса
    
    // Lens gradient
    public var uLensGradientEnabled: Float   // Включен ли градиент линзы (0.0 = false, 1.0 = true)
    public var uLensGradientGrayValue: Float // Значение серого цвета для градиента (0.0 - 1.0)
    public var uLensGradientIntensity: Float // Интенсивность смешивания градиента (0.0 - 1.0)
    public var uLensGradientStart: Float     // Начальная точка градиента (0.0 - 1.0)
    public var uLensGradientEnd: Float       // Конечная точка градиента (0.0 - 1.0)
    public var _padding6: Float = 0          // Padding для выравнивания
    public var _padding7: SIMD2<Float> = .zero // Padding для выравнивания
    
    // Highlight color
    public var uHighlightColor: SIMD3<Float> // Цвет блика (RGB)
    public var _padding8: Float = 0          // Padding для выравнивания
    
    public init(
        size: SIMD2<Float>,
        geometryOffset: SIMD2<Float> = .zero,
        geometrySize: SIMD2<Float>? = nil,
        glassColor: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 0),
        refractiveIndex: Float = 1.4,
        chromaticAberration: Float = 0.3,
        thickness: Float = 40.0,
        lightIntensity: Float = 0.8,
        ambientStrength: Float = 0.3,
        saturation: Float = 1.0,
        blur: Float = 0.0,
        lightDirection: SIMD2<Float> = normalize(SIMD2<Float>(0.7, -0.7)),
        shadowRadius: Float = 12.0,
        shadowOpacity: Float = 0.15,
        shadowOffset: SIMD2<Float> = SIMD2<Float>(0, 2),
        shadowSpread: Float = 0.4,
        shadowSoftness: Float = 0.5,
        shadowSampleQuality: Float = 5.0,
        numShapes: Float = 0,
        blend: Float = 40.0,
        magnification: Float = 1.0,
        parallaxCompensation: Float = 1.0,
        lensCenter: SIMD2<Float> = SIMD2<Float>(0.5, 0.5),
        neutralCenter: SIMD2<Float> = SIMD2<Float>(0.5, 0.5),
        lensGradientEnabled: Bool = false,
        lensGradientGrayValue: Float = 0.3,
        lensGradientIntensity: Float = 0.2,
        lensGradientStart: Float = 0.0,
        lensGradientEnd: Float = 1.0,
        highlightColor: SIMD3<Float> = SIMD3<Float>(1, 1, 1)
    ) {
        self.uSize = size
        self.uGeometryOffset = geometryOffset
        self.uGeometrySize = geometrySize ?? size
        self.uGlassColor = glassColor
        self.uRefractiveIndex = refractiveIndex
        self.uChromaticAberration = chromaticAberration
        self.uThickness = thickness
        self.uLightIntensity = lightIntensity
        self.uAmbientStrength = ambientStrength
        self.uSaturation = saturation
        self.uBlur = blur
        self.uLightDirection = lightDirection
        self.uShadowRadius = shadowRadius
        self.uShadowOpacity = shadowOpacity
        self.uShadowOffset = shadowOffset
        self.uShadowSpread = shadowSpread
        self.uShadowSoftness = shadowSoftness
        self.uShadowSampleQuality = shadowSampleQuality
        self.uNumShapes = numShapes
        self.uBlend = blend
        self.uMagnification = magnification
        self.uParallaxCompensation = parallaxCompensation
        self.uLensCenter = lensCenter
        self.uNeutralCenter = neutralCenter
        self.uLensGradientEnabled = lensGradientEnabled ? 1.0 : 0.0
        self.uLensGradientGrayValue = lensGradientGrayValue
        self.uLensGradientIntensity = lensGradientIntensity
        self.uLensGradientStart = lensGradientStart
        self.uLensGradientEnd = lensGradientEnd
        self.uHighlightColor = highlightColor
    }
}

// MARK: - Vertex Data

/// Вершина для fullscreen quad
public struct FullscreenVertex {
    public var position: SIMD2<Float>
    public var texCoord: SIMD2<Float>
}

// MARK: - Constants

/// Максимальное количество форм (должно соответствовать MAX_SHAPES в шейдере)
public let kMaxShapes: Int = 16

/// Количество float'ов на одну форму (включая stretch-параметры для SDF)
public let kFloatsPerShape: Int = 10

// MARK: - Blur Parameters

/// Параметры для Gaussian blur compute shader
/// Структура должна соответствовать BlurParams в Metal шейдере
public struct BlurParams {
    public var sigma: Float           // Стандартное отклонение для Gaussian
    public var textureSizeX: UInt32   // Ширина текстуры
    public var textureSizeY: UInt32   // Высота текстуры
    public var _padding: UInt32 = 0   // Padding для выравнивания
    
    public init(sigma: Float, textureSize: (width: Int, height: Int)) {
        self.sigma = sigma
        self.textureSizeX = UInt32(textureSize.width)
        self.textureSizeY = UInt32(textureSize.height)
    }
}

// MARK: - =====================================================
// MARK: - NEW COMPONENT-SPECIFIC SETTINGS TYPES
// MARK: - =====================================================

// MARK: - TabBar Container Glass Settings

/// Настройки glass эффекта для контейнера таб-бара (без lens параметров)
public struct TabBarContainerGlassSettings {
    
    // MARK: - Properties
    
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
    
    // MARK: - Initialization
    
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
        blend: Float = 40.0,
        shadowRadius: Float = 50.0,
        shadowOpacity: Float = 0.03,
        shadowOffset: SIMD2<Float> = SIMD2<Float>(0, 10.7),
        shadowSpread: Float = 0.05,
        shadowSoftness: Float = 1.0,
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
    
    // MARK: - Effective Values
    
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
    
    // MARK: - Copy With
    
    public func copyWith(
        visibility: Float? = nil,
        glassColor: SIMD4<Float>? = nil,
        thickness: Float? = nil,
        blur: Float? = nil,
        chromaticAberration: Float? = nil,
        lightAngle: Float? = nil,
        lightIntensity: Float? = nil,
        ambientStrength: Float? = nil,
        refractiveIndex: Float? = nil,
        saturation: Float? = nil,
        blend: Float? = nil,
        shadowRadius: Float? = nil,
        shadowOpacity: Float? = nil,
        shadowOffset: SIMD2<Float>? = nil,
        shadowSpread: Float? = nil,
        shadowSoftness: Float? = nil,
        shadowSampleQuality: Int? = nil
    ) -> TabBarContainerGlassSettings {
        TabBarContainerGlassSettings(
            visibility: visibility ?? self.visibility,
            glassColor: glassColor ?? self.glassColor,
            thickness: thickness ?? self.thickness,
            blur: blur ?? self.blur,
            chromaticAberration: chromaticAberration ?? self.chromaticAberration,
            lightAngle: lightAngle ?? self.lightAngle,
            lightIntensity: lightIntensity ?? self.lightIntensity,
            ambientStrength: ambientStrength ?? self.ambientStrength,
            refractiveIndex: refractiveIndex ?? self.refractiveIndex,
            saturation: saturation ?? self.saturation,
            blend: blend ?? self.blend,
            shadowRadius: shadowRadius ?? self.shadowRadius,
            shadowOpacity: shadowOpacity ?? self.shadowOpacity,
            shadowOffset: shadowOffset ?? self.shadowOffset,
            shadowSpread: shadowSpread ?? self.shadowSpread,
            shadowSoftness: shadowSoftness ?? self.shadowSoftness,
            shadowSampleQuality: shadowSampleQuality ?? self.shadowSampleQuality
        )
    }
    
    // MARK: - Presets
    
    public static let `default` = TabBarContainerGlassSettings()
}

// MARK: - TabBar Indicator Glass Settings

/// Настройки glass эффекта для индикатора (линзы) таб-бара
/// Включает lens-специфичные параметры: magnification, parallaxCompensation, lensGradient*
public struct TabBarIndicatorGlassSettings {
    
    // MARK: - Base Glass Properties
    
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
    
    // MARK: - Lens-Specific Properties
    
    public var magnification: Float
    public var parallaxCompensation: Float
    public var lensGradientEnabled: Bool
    public var lensGradientGrayValue: Float
    public var lensGradientIntensity: Float
    public var lensGradientStart: Float
    public var lensGradientEnd: Float
    
    // MARK: - Initialization
    
    public init(
        visibility: Float = 1.0,
        glassColor: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 0.1),
        thickness: Float = 20.0,
        blur: Float = 0.0,
        chromaticAberration: Float = 0.5,
        lightAngle: Float = .pi / 4,
        lightIntensity: Float = 2.0,
        ambientStrength: Float = 0.3,
        refractiveIndex: Float = 1.15,
        saturation: Float = 1.5,
        blend: Float = 40.0,
        shadowRadius: Float = 40.0,
        shadowOpacity: Float = 0.03,
        shadowOffset: SIMD2<Float> = SIMD2<Float>(0, 8),
        shadowSpread: Float = 0.3,
        shadowSoftness: Float = 1.0,
        shadowSampleQuality: Int = 5,
        magnification: Float = 1.08,
        parallaxCompensation: Float = 0.0,
        lensGradientEnabled: Bool = true,
        lensGradientGrayValue: Float = 0.0,
        lensGradientIntensity: Float = 0.03,
        lensGradientStart: Float = 0.0,
        lensGradientEnd: Float = 1.0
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
        self.magnification = magnification
        self.parallaxCompensation = parallaxCompensation
        self.lensGradientEnabled = lensGradientEnabled
        self.lensGradientGrayValue = lensGradientGrayValue
        self.lensGradientIntensity = lensGradientIntensity
        self.lensGradientStart = lensGradientStart
        self.lensGradientEnd = lensGradientEnd
    }
    
    // MARK: - Effective Values
    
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
    
    // MARK: - Copy With
    
    public func copyWith(
        visibility: Float? = nil,
        glassColor: SIMD4<Float>? = nil,
        thickness: Float? = nil,
        blur: Float? = nil,
        chromaticAberration: Float? = nil,
        lightAngle: Float? = nil,
        lightIntensity: Float? = nil,
        ambientStrength: Float? = nil,
        refractiveIndex: Float? = nil,
        saturation: Float? = nil,
        blend: Float? = nil,
        shadowRadius: Float? = nil,
        shadowOpacity: Float? = nil,
        shadowOffset: SIMD2<Float>? = nil,
        shadowSpread: Float? = nil,
        shadowSoftness: Float? = nil,
        shadowSampleQuality: Int? = nil,
        magnification: Float? = nil,
        parallaxCompensation: Float? = nil,
        lensGradientEnabled: Bool? = nil,
        lensGradientGrayValue: Float? = nil,
        lensGradientIntensity: Float? = nil,
        lensGradientStart: Float? = nil,
        lensGradientEnd: Float? = nil
    ) -> TabBarIndicatorGlassSettings {
        TabBarIndicatorGlassSettings(
            visibility: visibility ?? self.visibility,
            glassColor: glassColor ?? self.glassColor,
            thickness: thickness ?? self.thickness,
            blur: blur ?? self.blur,
            chromaticAberration: chromaticAberration ?? self.chromaticAberration,
            lightAngle: lightAngle ?? self.lightAngle,
            lightIntensity: lightIntensity ?? self.lightIntensity,
            ambientStrength: ambientStrength ?? self.ambientStrength,
            refractiveIndex: refractiveIndex ?? self.refractiveIndex,
            saturation: saturation ?? self.saturation,
            blend: blend ?? self.blend,
            shadowRadius: shadowRadius ?? self.shadowRadius,
            shadowOpacity: shadowOpacity ?? self.shadowOpacity,
            shadowOffset: shadowOffset ?? self.shadowOffset,
            shadowSpread: shadowSpread ?? self.shadowSpread,
            shadowSoftness: shadowSoftness ?? self.shadowSoftness,
            shadowSampleQuality: shadowSampleQuality ?? self.shadowSampleQuality,
            magnification: magnification ?? self.magnification,
            parallaxCompensation: parallaxCompensation ?? self.parallaxCompensation,
            lensGradientEnabled: lensGradientEnabled ?? self.lensGradientEnabled,
            lensGradientGrayValue: lensGradientGrayValue ?? self.lensGradientGrayValue,
            lensGradientIntensity: lensGradientIntensity ?? self.lensGradientIntensity,
            lensGradientStart: lensGradientStart ?? self.lensGradientStart,
            lensGradientEnd: lensGradientEnd ?? self.lensGradientEnd
        )
    }
    
    // MARK: - Presets
    
    public static let `default` = TabBarIndicatorGlassSettings()
}

// MARK: - TabBar Indicator Stretch Settings

/// Настройки stretch для jelly эффекта индикатора таб-бара
public struct TabBarIndicatorStretchSettings {
    
    public var interactionScale: Float
    public var stretchFactor: Float
    public var resistance: Float
    public var volumeFactor: Float
    public var springStiffness: Float
    public var springDamping: Float
    
    public init(
        interactionScale: Float = 1.0,
        stretchFactor: Float = 1.4,
        resistance: Float = 0.08,
        volumeFactor: Float = 0.7,
        springStiffness: Float = 0.5,
        springDamping: Float = 0.5
    ) {
        self.interactionScale = interactionScale
        self.stretchFactor = stretchFactor
        self.resistance = resistance
        self.volumeFactor = volumeFactor
        self.springStiffness = springStiffness
        self.springDamping = springDamping
    }
    
    public func copyWith(
        interactionScale: Float? = nil,
        stretchFactor: Float? = nil,
        resistance: Float? = nil,
        volumeFactor: Float? = nil,
        springStiffness: Float? = nil,
        springDamping: Float? = nil
    ) -> TabBarIndicatorStretchSettings {
        TabBarIndicatorStretchSettings(
            interactionScale: interactionScale ?? self.interactionScale,
            stretchFactor: stretchFactor ?? self.stretchFactor,
            resistance: resistance ?? self.resistance,
            volumeFactor: volumeFactor ?? self.volumeFactor,
            springStiffness: springStiffness ?? self.springStiffness,
            springDamping: springDamping ?? self.springDamping
        )
    }
    
    public static let `default` = TabBarIndicatorStretchSettings()
}

// MARK: - TabBar Settings

/// Полные настройки таб-бара, объединяющие layout, glass и stretch
public struct TabBarSettings {
    
    // MARK: - Layout
    
    public var spacing: CGFloat
    public var horizontalPadding: CGFloat
    public var bottomPadding: CGFloat
    public var barHeight: CGFloat
    public var containerCornerRadius: CGFloat
    public var pressScale: CGFloat
    
    // MARK: - Container Glass
    
    public var containerGlass: TabBarContainerGlassSettings
    
    // MARK: - Indicator
    
    public var showIndicator: Bool
    public var indicatorCornerRadius: CGFloat
    public var indicatorColor: SIMD4<Float>?
    public var indicatorGlass: TabBarIndicatorGlassSettings
    public var indicatorStretch: TabBarIndicatorStretchSettings
    
    // MARK: - Initialization
    
    public init(
        spacing: CGFloat = 8,
        horizontalPadding: CGFloat = 20,
        bottomPadding: CGFloat = 20,
        barHeight: CGFloat = 64,
        containerCornerRadius: CGFloat = 32,
        pressScale: CGFloat = 1.0,
        containerGlass: TabBarContainerGlassSettings = .default,
        showIndicator: Bool = true,
        indicatorCornerRadius: CGFloat = 64,
        indicatorColor: SIMD4<Float>? = nil,
        indicatorGlass: TabBarIndicatorGlassSettings = .default,
        indicatorStretch: TabBarIndicatorStretchSettings = .default
    ) {
        self.spacing = spacing
        self.horizontalPadding = horizontalPadding
        self.bottomPadding = bottomPadding
        self.barHeight = barHeight
        self.containerCornerRadius = containerCornerRadius
        self.pressScale = pressScale
        self.containerGlass = containerGlass
        self.showIndicator = showIndicator
        self.indicatorCornerRadius = indicatorCornerRadius
        self.indicatorColor = indicatorColor
        self.indicatorGlass = indicatorGlass
        self.indicatorStretch = indicatorStretch
    }
    
    // MARK: - Presets
    
    public static let `default` = TabBarSettings()
    
    public static let compact = TabBarSettings(
        spacing: 4,
        horizontalPadding: 16,
        bottomPadding: 12,
        barHeight: 56,
        containerCornerRadius: 28
    )
}

// MARK: - Slider Stretch Settings

/// Настройки stretch для jelly эффекта линзы слайдера
struct SliderStretchSettings {
    
    var interactionScale: Float
    var stretchFactor: Float
    var resistance: Float
    var volumeFactor: Float
    var springStiffness: Float
    var springDamping: Float
    
    init(
        interactionScale: Float = 1.0,
        stretchFactor: Float = 0.5,
        resistance: Float = 0.08,
        volumeFactor: Float = 0.12,
        springStiffness: Float = 0.87,
        springDamping: Float = 0.5
    ) {
        self.interactionScale = interactionScale
        self.stretchFactor = stretchFactor
        self.resistance = resistance
        self.volumeFactor = volumeFactor
        self.springStiffness = springStiffness
        self.springDamping = springDamping
    }
    
    func copyWith(
        interactionScale: Float? = nil,
        stretchFactor: Float? = nil,
        resistance: Float? = nil,
        volumeFactor: Float? = nil,
        springStiffness: Float? = nil,
        springDamping: Float? = nil
    ) -> SliderStretchSettings {
        SliderStretchSettings(
            interactionScale: interactionScale ?? self.interactionScale,
            stretchFactor: stretchFactor ?? self.stretchFactor,
            resistance: resistance ?? self.resistance,
            volumeFactor: volumeFactor ?? self.volumeFactor,
            springStiffness: springStiffness ?? self.springStiffness,
            springDamping: springDamping ?? self.springDamping
        )
    }
    
    static let `default` = SliderStretchSettings()
}

// MARK: - Slider Lens Settings

/// Настройки линзы для слайдера
struct SliderLensSettings {
    
    // MARK: - Layout
    
    var lensSize: CGSize
    var lensCornerRadius: CGFloat
    
    // MARK: - Glass Properties
    
    var visibility: Float
    var glassColor: SIMD4<Float>
    var thickness: Float
    var blur: Float
    var chromaticAberration: Float
    var lightAngle: Float
    var lightIntensity: Float
    var ambientStrength: Float
    var refractiveIndex: Float
    var saturation: Float
    var blend: Float
    var shadowRadius: Float
    var shadowOpacity: Float
    var shadowOffset: SIMD2<Float>
    var shadowSpread: Float
    var shadowSoftness: Float
    var shadowSampleQuality: Int
    
    // MARK: - Lens Properties
    
    var magnification: Float
    var parallaxCompensation: Float
    var lensGradientEnabled: Bool
    var lensGradientGrayValue: Float
    var lensGradientIntensity: Float
    var lensGradientStart: Float
    var lensGradientEnd: Float
    
    // MARK: - Highlight Properties
    
    /// Цвет блика (RGB). По умолчанию белый (1,1,1)
    var highlightColor: SIMD3<Float>
    
    // MARK: - Stretch Settings
    
    var stretchSettings: SliderStretchSettings
    
    // MARK: - Initialization
    
    init(
        lensSize: CGSize = CGSize(width: 56, height: 40),
        lensCornerRadius: CGFloat = 64,
        visibility: Float = 1.0,
        glassColor: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 0.1),
        thickness: Float = 25.0,
        blur: Float = 1.0,
        chromaticAberration: Float = 0.02,
        lightAngle: Float = .pi / 4,
        lightIntensity: Float = 1.01,
        ambientStrength: Float = 0.3,
        refractiveIndex: Float = 1.08,
        saturation: Float = 1.0,
        blend: Float = 40.0,
        shadowRadius: Float = 80.0,
        shadowOpacity: Float = 0.08,
        shadowOffset: SIMD2<Float> = SIMD2<Float>(0, 6),
        shadowSpread: Float = 0.05,
        shadowSoftness: Float = 0.3,
        shadowSampleQuality: Int = 5,
        magnification: Float = 1.0,
        parallaxCompensation: Float = 1.0,
        lensGradientEnabled: Bool = true,
        lensGradientGrayValue: Float = 0.0,
        lensGradientIntensity: Float = 0.20,
        lensGradientStart: Float = 0.0,
        lensGradientEnd: Float = 0.5,
        highlightColor: SIMD3<Float> = SIMD3<Float>(0, 0, 0),
        stretchSettings: SliderStretchSettings = .default
    ) {
        self.lensSize = lensSize
        self.lensCornerRadius = lensCornerRadius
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
        self.magnification = magnification
        self.parallaxCompensation = parallaxCompensation
        self.lensGradientEnabled = lensGradientEnabled
        self.lensGradientGrayValue = lensGradientGrayValue
        self.lensGradientIntensity = lensGradientIntensity
        self.lensGradientStart = lensGradientStart
        self.lensGradientEnd = lensGradientEnd
        self.highlightColor = highlightColor
        self.stretchSettings = stretchSettings
    }
    
    // MARK: - Effective Values
    
    var effectiveGlassColor: SIMD4<Float> {
        SIMD4<Float>(glassColor.x, glassColor.y, glassColor.z, glassColor.w * visibility)
    }
    
    var effectiveThickness: Float { thickness * visibility }
    var effectiveBlur: Float { blur * visibility }
    var effectiveChromaticAberration: Float { chromaticAberration * visibility }
    var effectiveLightIntensity: Float { lightIntensity * visibility }
    var effectiveAmbientStrength: Float { ambientStrength * visibility }
    var effectiveSaturation: Float { 1.0 + (saturation - 1.0) * visibility }
    var lightDirection: SIMD2<Float> { normalize(SIMD2<Float>(cos(lightAngle), sin(lightAngle))) }
    var effectiveShadowRadius: Float { shadowRadius * visibility }
    var effectiveShadowOpacity: Float { shadowOpacity * visibility }
    var effectiveShadowOffset: SIMD2<Float> { shadowOffset * visibility }
    var effectiveShadowSpread: Float { shadowSpread * visibility }
    var effectiveShadowSoftness: Float { shadowSoftness * visibility }
    
    // MARK: - Copy With
    
    func copyWith(
        lensSize: CGSize? = nil,
        lensCornerRadius: CGFloat? = nil,
        visibility: Float? = nil,
        glassColor: SIMD4<Float>? = nil,
        thickness: Float? = nil,
        blur: Float? = nil,
        chromaticAberration: Float? = nil,
        lightAngle: Float? = nil,
        lightIntensity: Float? = nil,
        ambientStrength: Float? = nil,
        refractiveIndex: Float? = nil,
        saturation: Float? = nil,
        blend: Float? = nil,
        shadowRadius: Float? = nil,
        shadowOpacity: Float? = nil,
        shadowOffset: SIMD2<Float>? = nil,
        shadowSpread: Float? = nil,
        shadowSoftness: Float? = nil,
        shadowSampleQuality: Int? = nil,
        magnification: Float? = nil,
        parallaxCompensation: Float? = nil,
        lensGradientEnabled: Bool? = nil,
        lensGradientGrayValue: Float? = nil,
        lensGradientIntensity: Float? = nil,
        lensGradientStart: Float? = nil,
        lensGradientEnd: Float? = nil,
        highlightColor: SIMD3<Float>? = nil,
        stretchSettings: SliderStretchSettings? = nil
    ) -> SliderLensSettings {
        SliderLensSettings(
            lensSize: lensSize ?? self.lensSize,
            lensCornerRadius: lensCornerRadius ?? self.lensCornerRadius,
            visibility: visibility ?? self.visibility,
            glassColor: glassColor ?? self.glassColor,
            thickness: thickness ?? self.thickness,
            blur: blur ?? self.blur,
            chromaticAberration: chromaticAberration ?? self.chromaticAberration,
            lightAngle: lightAngle ?? self.lightAngle,
            lightIntensity: lightIntensity ?? self.lightIntensity,
            ambientStrength: ambientStrength ?? self.ambientStrength,
            refractiveIndex: refractiveIndex ?? self.refractiveIndex,
            saturation: saturation ?? self.saturation,
            blend: blend ?? self.blend,
            shadowRadius: shadowRadius ?? self.shadowRadius,
            shadowOpacity: shadowOpacity ?? self.shadowOpacity,
            shadowOffset: shadowOffset ?? self.shadowOffset,
            shadowSpread: shadowSpread ?? self.shadowSpread,
            shadowSoftness: shadowSoftness ?? self.shadowSoftness,
            shadowSampleQuality: shadowSampleQuality ?? self.shadowSampleQuality,
            magnification: magnification ?? self.magnification,
            parallaxCompensation: parallaxCompensation ?? self.parallaxCompensation,
            lensGradientEnabled: lensGradientEnabled ?? self.lensGradientEnabled,
            lensGradientGrayValue: lensGradientGrayValue ?? self.lensGradientGrayValue,
            lensGradientIntensity: lensGradientIntensity ?? self.lensGradientIntensity,
            lensGradientStart: lensGradientStart ?? self.lensGradientStart,
            lensGradientEnd: lensGradientEnd ?? self.lensGradientEnd,
            highlightColor: highlightColor ?? self.highlightColor,
            stretchSettings: stretchSettings ?? self.stretchSettings
        )
    }
    
    // MARK: - Presets
    
    static let `default` = SliderLensSettings()
}

// MARK: - Switch Lens Settings

/// Настройки линзы для свитчера
struct SwitchLensSettings {
    
    // MARK: - Layout
    
    var lensSize: CGSize
    var lensCornerRadius: CGFloat
    
    // MARK: - Glass Properties
    
    var visibility: Float
    var glassColor: SIMD4<Float>
    var thickness: Float
    var blur: Float
    var chromaticAberration: Float
    var lightAngle: Float
    var lightIntensity: Float
    var ambientStrength: Float
    var refractiveIndex: Float
    var saturation: Float
    var blend: Float
    var shadowRadius: Float
    var shadowOpacity: Float
    var shadowOffset: SIMD2<Float>
    var shadowSpread: Float
    var shadowSoftness: Float
    var shadowSampleQuality: Int
    
    // MARK: - Lens Properties
    
    var magnification: Float
    var parallaxCompensation: Float
    var lensGradientEnabled: Bool
    var lensGradientGrayValue: Float
    var lensGradientIntensity: Float
    var lensGradientStart: Float
    var lensGradientEnd: Float
    
    // MARK: - Highlight Properties
    
    /// Цвет блика (RGB). По умолчанию чёрный (0,0,0)
    var highlightColor: SIMD3<Float>
    
    // MARK: - Initialization
    
    init(
        lensSize: CGSize = CGSize(width: 56, height: 40),
        lensCornerRadius: CGFloat = 64,
        visibility: Float = 1.0,
        glassColor: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 0.1),
        thickness: Float = 25.0,
        blur: Float = 1.0,
        chromaticAberration: Float = 0.25,
        lightAngle: Float = .pi / 4,
        lightIntensity: Float = 1.01,
        ambientStrength: Float = 0.3,
        refractiveIndex: Float = 1.10,
        saturation: Float = 1.0,
        blend: Float = 40.0,
        shadowRadius: Float = 50.0,
        shadowOpacity: Float = 0.08,
        shadowOffset: SIMD2<Float> = SIMD2<Float>(0, 6),
        shadowSpread: Float = 0.05,
        shadowSoftness: Float = 0.3,
        shadowSampleQuality: Int = 5,
        magnification: Float = 0.8,
        parallaxCompensation: Float = 1.0,
        lensGradientEnabled: Bool = true,
        lensGradientGrayValue: Float = 0.0,
        lensGradientIntensity: Float = 0.20,
        lensGradientStart: Float = 0.0,
        lensGradientEnd: Float = 0.5,
        highlightColor: SIMD3<Float> = SIMD3<Float>(0, 0, 0)
    ) {
        self.lensSize = lensSize
        self.lensCornerRadius = lensCornerRadius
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
        self.magnification = magnification
        self.parallaxCompensation = parallaxCompensation
        self.lensGradientEnabled = lensGradientEnabled
        self.lensGradientGrayValue = lensGradientGrayValue
        self.lensGradientIntensity = lensGradientIntensity
        self.lensGradientStart = lensGradientStart
        self.lensGradientEnd = lensGradientEnd
        self.highlightColor = highlightColor
    }
    
    // MARK: - Effective Values
    
    var effectiveGlassColor: SIMD4<Float> {
        SIMD4<Float>(glassColor.x, glassColor.y, glassColor.z, glassColor.w * visibility)
    }

    var effectiveThickness: Float { thickness * visibility }
    var effectiveBlur: Float { blur * visibility }
    var effectiveChromaticAberration: Float { chromaticAberration * visibility }
    var effectiveLightIntensity: Float { lightIntensity * visibility }
    var effectiveAmbientStrength: Float { ambientStrength * visibility }
    var effectiveSaturation: Float { 1.0 + (saturation - 1.0) * visibility }
    var lightDirection: SIMD2<Float> { normalize(SIMD2<Float>(cos(lightAngle), sin(lightAngle))) }
    var effectiveShadowRadius: Float { shadowRadius * visibility }
    var effectiveShadowOpacity: Float { shadowOpacity * visibility }
    var effectiveShadowOffset: SIMD2<Float> { shadowOffset * visibility }
    var effectiveShadowSpread: Float { shadowSpread * visibility }
    var effectiveShadowSoftness: Float { shadowSoftness * visibility }
    
    // MARK: - Copy With
    
    func copyWith(
        lensSize: CGSize? = nil,
        lensCornerRadius: CGFloat? = nil,
        visibility: Float? = nil,
        glassColor: SIMD4<Float>? = nil,
        thickness: Float? = nil,
        blur: Float? = nil,
        chromaticAberration: Float? = nil,
        lightAngle: Float? = nil,
        lightIntensity: Float? = nil,
        ambientStrength: Float? = nil,
        refractiveIndex: Float? = nil,
        saturation: Float? = nil,
        blend: Float? = nil,
        shadowRadius: Float? = nil,
        shadowOpacity: Float? = nil,
        shadowOffset: SIMD2<Float>? = nil,
        shadowSpread: Float? = nil,
        shadowSoftness: Float? = nil,
        shadowSampleQuality: Int? = nil,
        magnification: Float? = nil,
        parallaxCompensation: Float? = nil,
        lensGradientEnabled: Bool? = nil,
        lensGradientGrayValue: Float? = nil,
        lensGradientIntensity: Float? = nil,
        lensGradientStart: Float? = nil,
        lensGradientEnd: Float? = nil,
        highlightColor: SIMD3<Float>? = nil
    ) -> SwitchLensSettings {
        SwitchLensSettings(
            lensSize: lensSize ?? self.lensSize,
            lensCornerRadius: lensCornerRadius ?? self.lensCornerRadius,
            visibility: visibility ?? self.visibility,
            glassColor: glassColor ?? self.glassColor,
            thickness: thickness ?? self.thickness,
            blur: blur ?? self.blur,
            chromaticAberration: chromaticAberration ?? self.chromaticAberration,
            lightAngle: lightAngle ?? self.lightAngle,
            lightIntensity: lightIntensity ?? self.lightIntensity,
            ambientStrength: ambientStrength ?? self.ambientStrength,
            refractiveIndex: refractiveIndex ?? self.refractiveIndex,
            saturation: saturation ?? self.saturation,
            blend: blend ?? self.blend,
            shadowRadius: shadowRadius ?? self.shadowRadius,
            shadowOpacity: shadowOpacity ?? self.shadowOpacity,
            shadowOffset: shadowOffset ?? self.shadowOffset,
            shadowSpread: shadowSpread ?? self.shadowSpread,
            shadowSoftness: shadowSoftness ?? self.shadowSoftness,
            shadowSampleQuality: shadowSampleQuality ?? self.shadowSampleQuality,
            magnification: magnification ?? self.magnification,
            parallaxCompensation: parallaxCompensation ?? self.parallaxCompensation,
            lensGradientEnabled: lensGradientEnabled ?? self.lensGradientEnabled,
            lensGradientGrayValue: lensGradientGrayValue ?? self.lensGradientGrayValue,
            lensGradientIntensity: lensGradientIntensity ?? self.lensGradientIntensity,
            lensGradientStart: lensGradientStart ?? self.lensGradientStart,
            lensGradientEnd: lensGradientEnd ?? self.lensGradientEnd,
            highlightColor: highlightColor ?? self.highlightColor
        )
    }
    
    // MARK: - Presets
    
    static let `default` = SwitchLensSettings()
}

// MARK: - InputBar Glass Settings

/// Настройки glass эффекта для input bar (без lens параметров)
struct InputBarGlassSettings {
    
    // MARK: - Properties
    
    var visibility: Float
    var glassColor: SIMD4<Float>
    var thickness: Float
    var blur: Float
    var chromaticAberration: Float
    var lightAngle: Float
    var lightIntensity: Float
    var ambientStrength: Float
    var refractiveIndex: Float
    var saturation: Float
    var blend: Float
    var shadowRadius: Float
    var shadowOpacity: Float
    var shadowOffset: SIMD2<Float>
    var shadowSpread: Float
    var shadowSoftness: Float
    var shadowSampleQuality: Int
    
    // MARK: - Initialization
    
    init(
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
        blend: Float = 40.0,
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
    
    // MARK: - Effective Values
    
    var effectiveGlassColor: SIMD4<Float> {
        SIMD4<Float>(glassColor.x, glassColor.y, glassColor.z, glassColor.w * visibility)
    }
    
    var effectiveThickness: Float { thickness * visibility }
    var effectiveBlur: Float { blur * visibility }
    var effectiveChromaticAberration: Float { chromaticAberration * visibility }
    var effectiveLightIntensity: Float { lightIntensity * visibility }
    var effectiveAmbientStrength: Float { ambientStrength * visibility }
    var effectiveSaturation: Float { 1.0 + (saturation - 1.0) * visibility }
    var lightDirection: SIMD2<Float> { normalize(SIMD2<Float>(cos(lightAngle), sin(lightAngle))) }
    var effectiveShadowRadius: Float { shadowRadius * visibility }
    var effectiveShadowOpacity: Float { shadowOpacity * visibility }
    var effectiveShadowOffset: SIMD2<Float> { shadowOffset * visibility }
    var effectiveShadowSpread: Float { shadowSpread * visibility }
    var effectiveShadowSoftness: Float { shadowSoftness * visibility }
    
    // MARK: - Copy With
    
    func copyWith(
        visibility: Float? = nil,
        glassColor: SIMD4<Float>? = nil,
        thickness: Float? = nil,
        blur: Float? = nil,
        chromaticAberration: Float? = nil,
        lightAngle: Float? = nil,
        lightIntensity: Float? = nil,
        ambientStrength: Float? = nil,
        refractiveIndex: Float? = nil,
        saturation: Float? = nil,
        blend: Float? = nil,
        shadowRadius: Float? = nil,
        shadowOpacity: Float? = nil,
        shadowOffset: SIMD2<Float>? = nil,
        shadowSpread: Float? = nil,
        shadowSoftness: Float? = nil,
        shadowSampleQuality: Int? = nil
    ) -> InputBarGlassSettings {
        InputBarGlassSettings(
            visibility: visibility ?? self.visibility,
            glassColor: glassColor ?? self.glassColor,
            thickness: thickness ?? self.thickness,
            blur: blur ?? self.blur,
            chromaticAberration: chromaticAberration ?? self.chromaticAberration,
            lightAngle: lightAngle ?? self.lightAngle,
            lightIntensity: lightIntensity ?? self.lightIntensity,
            ambientStrength: ambientStrength ?? self.ambientStrength,
            refractiveIndex: refractiveIndex ?? self.refractiveIndex,
            saturation: saturation ?? self.saturation,
            blend: blend ?? self.blend,
            shadowRadius: shadowRadius ?? self.shadowRadius,
            shadowOpacity: shadowOpacity ?? self.shadowOpacity,
            shadowOffset: shadowOffset ?? self.shadowOffset,
            shadowSpread: shadowSpread ?? self.shadowSpread,
            shadowSoftness: shadowSoftness ?? self.shadowSoftness,
            shadowSampleQuality: shadowSampleQuality ?? self.shadowSampleQuality
        )
    }
    
    // MARK: - Presets
    
    static let `default` = InputBarGlassSettings()
}

// MARK: - InputBar Stretch Settings

/// Настройки stretch для input bar
struct InputBarStretchSettings {
    
    var interactionScale: Float
    var stretchFactor: Float
    var resistance: Float
    var volumeFactor: Float
    var springStiffness: Float
    var springDamping: Float
    
    init(
        interactionScale: Float = 1.15,
        stretchFactor: Float = 1.00,
        resistance: Float = 0.10,
        volumeFactor: Float = 0.50,
        springStiffness: Float = 0.50,
        springDamping: Float = 0.50
    ) {
        self.interactionScale = interactionScale
        self.stretchFactor = stretchFactor
        self.resistance = resistance
        self.volumeFactor = volumeFactor
        self.springStiffness = springStiffness
        self.springDamping = springDamping
    }
    
    func copyWith(
        interactionScale: Float? = nil,
        stretchFactor: Float? = nil,
        resistance: Float? = nil,
        volumeFactor: Float? = nil,
        springStiffness: Float? = nil,
        springDamping: Float? = nil
    ) -> InputBarStretchSettings {
        InputBarStretchSettings(
            interactionScale: interactionScale ?? self.interactionScale,
            stretchFactor: stretchFactor ?? self.stretchFactor,
            resistance: resistance ?? self.resistance,
            volumeFactor: volumeFactor ?? self.volumeFactor,
            springStiffness: springStiffness ?? self.springStiffness,
            springDamping: springDamping ?? self.springDamping
        )
    }
    
    static let `default` = InputBarStretchSettings()
}

// MARK: - Tab Bar Types

/// Конфигурация одного таба в liquid glass таб-баре
/// Аналог LiquidGlassBottomBarTab из Flutter
struct LiquidGlassTab {
    /// Название таба (отображается под иконкой)
    let label: String
    
    /// SF Symbol иконка для неактивного состояния
    let icon: String
    
    /// SF Symbol иконка для активного состояния (опционально)
    /// Если nil, используется icon с .fill вариантом
    let selectedIcon: String?
    
    /// Цвет свечения вокруг активного таба (опционально)
    let glowColor: SIMD4<Float>?
    
    init(
        label: String,
        icon: String,
        selectedIcon: String? = nil,
        glowColor: SIMD4<Float>? = nil
    ) {
        self.label = label
        self.icon = icon
        self.selectedIcon = selectedIcon
        self.glowColor = glowColor
    }
}

/// Конфигурация дополнительной кнопки (справа от таб-бара)
/// Аналог LiquidGlassBottomBarExtraButton из Flutter
struct LiquidGlassTabBarExtraButton {
    /// SF Symbol иконка
    let icon: String
    
    /// Accessibility label
    let label: String
    
    /// Размер кнопки (ширина = высота)
    let size: CGFloat
    
    init(icon: String, label: String, size: CGFloat = 64) {
        self.icon = icon
        self.label = label
        self.size = size
    }
}
