//
//  SolidSmoothUnionShaders.metal
//  MetalPlaygroud
//
//  Шейдеры для рендеринга smooth union форм со сплошным цветом (без glass эффекта)
//  Stretch применяется через инверсную трансформацию координат в SDF
//  для корректного масштабирования cornerRadius
//

#include <metal_stdlib>
using namespace metal;

// MARK: - Constants

#define MAX_SHAPES 16
#define FLOATS_PER_SHAPE 10  // type, centerX, centerY, sizeW, sizeH, cornerRadius, stretchScaleX, stretchScaleY, stretchOffsetX, stretchOffsetY

// MARK: - Vertex Structures

struct SolidVertexOut {
    float4 position [[position]];
    float2 texCoord;
};

// MARK: - Uniform Structures

struct SolidFillUniforms {
    float2 uSize;           // Размер view в пикселях
    float4 uFillColor;      // Цвет заливки (RGBA)
    float uBlend;           // Blend фактор для smooth union
    float uNumShapes;       // Количество форм
    float2 _padding;        // Padding для выравнивания
};

/// Uniforms для geometry pass (вычисление SDF и displacement)
struct SolidGeometryUniforms {
    float2 uSize;
    float uRefractiveIndex;
    float uChromaticAberration;
    float uThickness;
    float uBlend;
    float uNumShapes;
    float _padding;
};

/// Uniforms для final render pass (применение glass эффекта)
struct SolidRenderUniforms {
    float2 uSize;
    float2 uGeometryOffset;
    float2 uGeometrySize;
    float4 uGlassColor;
    float uRefractiveIndex;
    float uChromaticAberration;
    float uThickness;
    float _padding1;
    float uLightIntensity;
    float uAmbientStrength;
    float uSaturation;
    float uBlur;              // Размытие фона (sigma для Gaussian blur)
    float2 uLightDirection;
    float uShadowRadius;      // Радиус размытия тени
    float uShadowOpacity;     // Прозрачность тени (0-1)
    float2 uShadowOffset;     // Смещение тени в пикселях
    float uShadowSpread;      // Множитель разброса сэмплов (0.1-1.0)
    float uShadowSoftness;    // Мягкость затухания краёв (0.1-1.0)
    float uShadowSampleQuality; // Качество сэмплирования (3, 5, или 7)
    float _padding4;
    float uNumShapes;         // Количество форм для SDF
    float uBlend;             // Blend фактор для smooth union
    float uMagnification;     // Коэффициент увеличения (1.0 = без увеличения, >1.0 = zoom in)
    float uParallaxCompensation; // Сила компенсации параллакса (0.0 - 1.0)
    float2 uLensCenter;       // Центр линзы в UV координатах (для magnification)
    float2 uNeutralCenter;    // Нейтральная позиция (центр выбранного таба) для компенсации параллакса
    float uLensGradientEnabled; // Включен ли градиент линзы (0.0 = false, 1.0 = true)
    float uLensGradientGrayValue; // Значение серого цвета для градиента (0.0 - 1.0)
    float uLensGradientIntensity; // Интенсивность смешивания градиента (0.0 - 1.0)
    float uLensGradientStart;   // Начальная точка градиента (0.0 - 1.0)
    float uLensGradientEnd;     // Конечная точка градиента (0.0 - 1.0)
    float _padding6;
    float2 _padding7;
    float3 uHighlightColor;     // Цвет блика (RGB)
    float _padding8;
};

// MARK: - Constants for Glass Effect

constant float3 SOLID_LUMA_WEIGHTS = float3(0.299, 0.587, 0.114);

// MARK: - Encoding/Decoding Functions

/// Encode displacement data into RGBA
/// R: X displacement offset (0.5 = no offset)
/// G: Y displacement offset (0.5 = no offset)
/// B: Height (normalized to thickness)
/// A: Alpha for anti-aliasing
float4 solidEncodeDisplacementData(float2 displacement, float maxDisplacement, float height, float thickness, float alpha) {
    float2 normalizedDisp = (displacement / maxDisplacement) * 0.5 + 0.5;
    normalizedDisp = clamp(normalizedDisp, 0.0, 1.0);
    
    float normalizedHeight = thickness > 0.0 ? clamp(height / thickness, 0.0, 1.0) : 0.0;
    
    return float4(normalizedDisp.x, normalizedDisp.y, normalizedHeight, alpha);
}

/// Decode displacement from RG channels
float2 solidDecodeDisplacement(float4 encoded, float maxDisplacement) {
    float2 normalized = encoded.rg;
    float2 displacement = (normalized - 0.5) * 2.0 * maxDisplacement;
    return displacement;
}

// MARK: - Render Helper Functions

/// Calculate height/depth of the liquid surface
float solidGetHeight(float sd, float thickness) {
    if (sd >= 0.0 || thickness <= 0.0) {
        return 0.0;
    }
    if (sd < -thickness) {
        return thickness;
    }
    
    float x = thickness + sd;
    return sqrt(max(0.0, thickness * thickness - x * x));
}

/// Apply saturation adjustment to a color
float3 solidApplySaturation(float3 color, float saturation) {
    float luminance = dot(color, SOLID_LUMA_WEIGHTS);
    float3 saturatedColor = mix(float3(luminance), color, saturation);
    return clamp(saturatedColor, 0.0, 1.0);
}

/// Apply glass color tinting
float4 solidApplyGlassColor(float4 liquidColor, float4 glassColor) {
    float4 finalColor = liquidColor;
    
    if (glassColor.a > 0.0) {
        float glassLuminance = dot(glassColor.rgb, SOLID_LUMA_WEIGHTS);
        
        if (glassLuminance < 0.5) {
            float3 darkened = liquidColor.rgb * (glassColor.rgb * 2.0);
            finalColor.rgb = mix(liquidColor.rgb, darkened, glassColor.a);
        } else {
            float3 invLiquid = float3(1.0) - liquidColor.rgb;
            float3 invGlass = float3(1.0) - glassColor.rgb;
            float3 screened = float3(1.0) - (invLiquid * invGlass);
            finalColor.rgb = mix(liquidColor.rgb, screened, glassColor.a);
        }
        
        finalColor.a = liquidColor.a;
    }
    
    return finalColor;
}

// MARK: - SDF Functions

/// Signed distance function for rounded rectangle
float solidSdfRRect(float2 p, float2 b, float r) {
    float shortest = min(b.x, b.y);
    r = min(r, shortest);
    float2 q = abs(p) - b + r;
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

/// Signed distance function for squircle (superellipse)
float solidSdfSquircle(float2 p, float2 b, float r) {
    float shortest = min(b.x, b.y);
    r = min(r, shortest);
    
    float2 q = abs(p) - b + r;
    
    float2 maxQ = max(q, 0.0);
    return min(max(q.x, q.y), 0.0) + sqrt(maxQ.x * maxQ.x + maxQ.y * maxQ.y) - r;
}

/// Signed distance function for ellipse
float solidSdfEllipse(float2 p, float2 r) {
    r = max(r, float2(1e-4));
    
    float2 invR = 1.0 / r;
    float2 invR2 = invR * invR;
    
    float2 pInvR = p * invR;
    float k1 = length(pInvR);
    
    float2 pInvR2 = p * invR2;
    float k2 = length(pInvR2);
    
    return (k1 * (k1 - 1.0)) / max(k2, 1e-4);
}

/// Smooth union of two SDFs
float solidSmoothUnion(float d1, float d2, float k) {
    if (k <= 0.0) {
        return min(d1, d2);
    }
    float e = max(k - abs(d1 - d2), 0.0);
    return min(d1, d2) - e * e * 0.25 / k;
}

/// Get SDF for a single shape with stretch deformation
/// Type: 0 = none, 1 = squircle, 2 = ellipse, 3 = rounded rect
///
/// Stretch применяется через инверсную трансформацию координат:
/// 1. Сдвигаем координаты на stretchOffset
/// 2. Делим на stretchScale (инверсия)
/// 3. Вычисляем SDF в "нерастянутых" координатах
/// 4. Масштабируем результат SDF для корректных расстояний
///
/// Это позволяет cornerRadius корректно масштабироваться при растяжении.
float solidGetShapeSDF(float type, float2 p, float2 center, float2 size, float r,
                       float2 stretchScale, float2 stretchOffset) {
    // Применяем инверсную stretch трансформацию к координатам
    // Сначала учитываем смещение от stretch, потом центр формы
    float2 localP = p - center - stretchOffset;
    
    // Инверсное масштабирование (деление вместо умножения)
    // Когда stretchScale > 1, форма визуально растягивается
    float2 safeScale = max(stretchScale, float2(0.01));  // Защита от деления на 0
    localP /= safeScale;
    
    // Вычисляем базовый SDF в локальных (нерастянутых) координатах
    // cornerRadius автоматически корректно масштабируется!
    float baseSDF;
    if (type == 1.0) { // squircle
        baseSDF = solidSdfSquircle(localP, size / 2.0, r);
    } else if (type == 2.0) { // ellipse
        baseSDF = solidSdfEllipse(localP, size / 2.0);
    } else if (type == 3.0) { // rounded rectangle
        baseSDF = solidSdfRRect(localP, size / 2.0, r);
    } else {
        return 1e9; // none
    }
    
    // Масштабируем результат SDF для корректных расстояний в smooth union
    // Используем минимальный scale чтобы сохранить поведение blend
    float minScale = min(safeScale.x, safeScale.y);
    return baseSDF * minScale;
}

/// Get SDF from shape data array (with stretch parameters)
float solidGetShapeSDFFromArray(int index, float2 p, constant float* shapeData) {
    int baseIndex = index * FLOATS_PER_SHAPE;
    
    // Базовые параметры формы
    float type = shapeData[baseIndex];
    float2 center = float2(shapeData[baseIndex + 1], shapeData[baseIndex + 2]);
    float2 size = float2(shapeData[baseIndex + 3], shapeData[baseIndex + 4]);
    float cornerRadius = shapeData[baseIndex + 5];
    
    // Stretch параметры
    float2 stretchScale = float2(shapeData[baseIndex + 6], shapeData[baseIndex + 7]);
    float2 stretchOffset = float2(shapeData[baseIndex + 8], shapeData[baseIndex + 9]);
    
    return solidGetShapeSDF(type, p, center, size, cornerRadius, stretchScale, stretchOffset);
}

/// Combined SDF for all shapes with smooth union
float solidSceneSDF(float2 p, int numShapes, constant float* shapeData, float blend) {
    if (numShapes == 0) {
        return 1e9;
    }
    
    float result = solidGetShapeSDFFromArray(0, p, shapeData);
    
    for (int i = 1; i < min(numShapes, MAX_SHAPES); i++) {
        float shapeSDF = solidGetShapeSDFFromArray(i, p, shapeData);
        result = solidSmoothUnion(result, shapeSDF, blend);
    }
    
    return result;
}

// MARK: - Gradient Helper Functions

/// Вычисляет градиент фактор (0.0 = верх, 1.0 = низ) для линзы
/// Использует данные первой формы из shapeData для определения границ линзы
float calculateLensGradientFactor(float2 fragCoord, constant float* shapeData) {
    if (shapeData == nullptr) return 0.0;
    
    // Получаем параметры первой формы (линзы)
    int baseIndex = 0 * FLOATS_PER_SHAPE;
    float2 center = float2(shapeData[baseIndex + 1], shapeData[baseIndex + 2]);
    float2 size = float2(shapeData[baseIndex + 3], shapeData[baseIndex + 4]);
    float2 stretchScale = float2(shapeData[baseIndex + 6], shapeData[baseIndex + 7]);
    float2 stretchOffset = float2(shapeData[baseIndex + 8], shapeData[baseIndex + 9]);
    
    // Учитываем stretch для корректного размера
    float2 effectiveSize = size * stretchScale;
    
    // Вычисляем относительную Y позицию (0 = верх, 1 = низ)
    float topY = center.y - effectiveSize.y / 2.0;
    float gradientFactor = (fragCoord.y - topY) / effectiveSize.y;
    
    return clamp(gradientFactor, 0.0, 1.0);
}

// MARK: - Vertex Shader

vertex SolidVertexOut solidUnionVertex(uint vertexID [[vertex_id]]) {
    // Generate fullscreen triangle vertices
    float2 positions[3] = {
        float2(-1.0, -1.0),
        float2( 3.0, -1.0),
        float2(-1.0,  3.0)
    };
    
    float2 texCoords[3] = {
        float2(0.0, 1.0),
        float2(2.0, 1.0),
        float2(0.0, -1.0)
    };
    
    SolidVertexOut out;
    out.position = float4(positions[vertexID], 0.0, 1.0);
    out.texCoord = texCoords[vertexID];
    
    return out;
}

// MARK: - Fragment Shader (Solid Fill)

fragment float4 solidUnionFragment(
    SolidVertexOut in [[stage_in]],
    constant SolidFillUniforms& uniforms [[buffer(0)]],
    constant float* shapeData [[buffer(1)]]
) {
    float2 fragCoord = in.texCoord * uniforms.uSize;
    
    // Вычисляем SDF для всех форм с smooth union
    float sd = solidSceneSDF(fragCoord, int(uniforms.uNumShapes), shapeData, uniforms.uBlend);
    
    // Мягкий edge для anti-aliasing
    // smoothstep от -1 до 1 даёт плавный переход на границе
    float alpha = 1.0 - smoothstep(-1.5, 0.5, sd);
    
    // Early exit если полностью прозрачно
    if (alpha < 0.001) {
        return float4(0.0);
    }
    
    // Возвращаем цвет с premultiplied alpha
    return float4(uniforms.uFillColor.rgb * alpha, uniforms.uFillColor.a * alpha);
}

// MARK: - Geometry Pass Fragment Shader (Glass Effect)

/// Geometry pass: вычисляет SDF и кодирует displacement/height/alpha для glass эффекта
/// Использует существующий solidSceneSDF с поддержкой stretch
fragment float4 solidGeometryPassFragment(
    SolidVertexOut in [[stage_in]],
    constant SolidGeometryUniforms& uniforms [[buffer(0)]],
    constant float* shapeData [[buffer(1)]]
) {
    float2 fragCoord = in.texCoord * uniforms.uSize;
    
    // Вычисляем SDF с поддержкой stretch
    float sd = solidSceneSDF(fragCoord, int(uniforms.uNumShapes), shapeData, uniforms.uBlend);
    
    // Anti-aliased alpha
    float foregroundAlpha = 1.0 - smoothstep(-2.0, 0.0, sd);
    if (foregroundAlpha < 0.01) {
        return float4(0.0);
    }
    
    // Вычисляем производные для нормалей
    float dx = dfdx(sd);
    float dy = dfdy(sd);
    
    // Вычисляем нормаль поверхности
    float n_cos = max(uniforms.uThickness + sd, 0.0) / uniforms.uThickness;
    float n_sin = sqrt(max(0.0, 1.0 - n_cos * n_cos));
    
    float3 normal = normalize(float3(dx * n_cos, dy * n_cos, n_sin));
    
    if (sd >= 0.0 || uniforms.uThickness <= 0.0) {
        return float4(0.0);
    }
    
    // Вычисляем высоту
    float x = uniforms.uThickness + sd;
    float sqrtTerm = sqrt(max(0.0, uniforms.uThickness * uniforms.uThickness - x * x));
    float height = mix(sqrtTerm, uniforms.uThickness, float(sd < -uniforms.uThickness));
    
    // Вычисляем refraction displacement
    float baseHeight = uniforms.uThickness * 8.0;
    float3 incident = float3(0.0, 0.0, -1.0);
    
    float invRefractiveIndex = 1.0 / uniforms.uRefractiveIndex;
    float3 baseRefract = refract(incident, normal, invRefractiveIndex);
    float baseRefractLength = (height + baseHeight) / max(0.001, abs(baseRefract.z));
    float2 displacement = baseRefract.xy * baseRefractLength;
    
    float maxDisplacement = uniforms.uThickness * 10.0;
    
    return solidEncodeDisplacementData(displacement, maxDisplacement, height, uniforms.uThickness, foregroundAlpha);
}

// MARK: - Shadow Helper Functions

/// Вычисляет мягкую размытую тень используя множественные сэмплы geometry текстуры
/// @param shadowSpread Множитель разброса сэмплов (0.1-1.0)
/// @param shadowSoftness Мягкость затухания краёв (0.1-1.0)
/// @param sampleQuality Качество сэмплирования (3=9, 5=25, 7=49 сэмплов)
float calculateAmbientShadow(
    float2 geometryUV,
    float2 geometrySize,
    float shadowRadius,
    float shadowOpacity,
    float2 shadowOffset,
    float shadowSpread,
    float shadowSoftness,
    int sampleQuality,
    texture2d<float> geometryTexture,
    sampler textureSampler
) {
    if (shadowOpacity < 0.001 || shadowRadius < 0.1) {
        return 0.0;
    }
    
    // Смещение для тени (нормализованное к размеру geometry текстуры)
    float2 offsetUV = shadowOffset / geometrySize;
    
    // Сэмплируем в нескольких точках для создания мягкой тени
    float shadowAccum = 0.0;
    float totalWeight = 0.0;
    
    // Радиус сэмплирования в UV координатах
    float sampleRadius = shadowRadius / min(geometrySize.x, geometrySize.y);
    
    // Параметр Gaussian weight зависит от softness (меньше = более резкое)
    float gaussianFactor = 0.1 + (1.0 - shadowSoftness) * 0.5;
    
    // Половина размера сетки сэмплов
    int halfSize = sampleQuality / 2;
    
    // Динамический паттерн сэмплов в зависимости от quality
    for (int y = -halfSize; y <= halfSize; y++) {
        for (int x = -halfSize; x <= halfSize; x++) {
            float2 sampleOffset = float2(float(x), float(y)) * sampleRadius * shadowSpread;
            float2 sampleUV = geometryUV + offsetUV + sampleOffset;
            
            float4 sampleData = geometryTexture.sample(textureSampler, sampleUV);
            
            // Gaussian-like weight: больше веса в центре, плавное затухание к краям
            float dist = length(float2(float(x), float(y)));
            float weight = exp(-dist * dist * gaussianFactor);
            
            shadowAccum += sampleData.a * weight;
            totalWeight += weight;
        }
    }
    
    float shadowAlpha = shadowAccum / totalWeight;
    
    // Мягкость затухания на краях зависит от shadowSoftness
    float smoothThreshold = 0.1 + (1.0 - shadowSoftness) * 0.4;
    shadowAlpha = smoothstep(0.0, smoothThreshold, shadowAlpha);
    
    // Дополнительное смягчение для плавного перехода (Hermite interpolation)
    if (shadowSoftness > 0.5) {
        shadowAlpha = shadowAlpha * shadowAlpha * (3.0 - 2.0 * shadowAlpha);
    }
    
    return shadowAlpha * shadowOpacity;
}

// MARK: - Final Render Pass Fragment Shader (Glass Effect)

/// Final render pass: применяет glass эффект используя geometry текстуру
/// shapeData используется для вычисления тени через SDF
fragment float4 solidFinalRenderFragment(
    SolidVertexOut in [[stage_in]],
    constant SolidRenderUniforms& uniforms [[buffer(0)]],
    constant float* shapeData [[buffer(1)]],
    texture2d<float> backgroundTexture [[texture(0)]],
    texture2d<float> geometryTexture [[texture(1)]],
    texture2d<float> blurredBackgroundTexture [[texture(2)]],
    sampler textureSampler [[sampler(0)]]
) {
    float2 fragCoord = in.texCoord * uniforms.uSize;
    float2 screenUV = fragCoord / uniforms.uSize;
    
    // Применяем увеличение/уменьшение (magnification) относительно центра линзы
    // При magnification > 1.0 контент под линзой выглядит увеличенным (zoom in)
    // При 0 < magnification < 1.0 контент уменьшается (zoom out)
    // При magnification < 0 инвертируется направление зума (fish-eye эффект)
    float2 zoomedUV = screenUV;
    
    if (abs(uniforms.uMagnification) > 0.001 && abs(uniforms.uMagnification) != 1.0) {
        // Универсальная формула: делим смещение от центра на magnification
        // Работает для всех значений: положительных, отрицательных, >1, <1
        float2 offsetFromCenter = screenUV - uniforms.uLensCenter;
        zoomedUV = uniforms.uLensCenter + offsetFromCenter / uniforms.uMagnification;
        
        // Компенсация параллакса
        float2 lensOffset = uniforms.uLensCenter - uniforms.uNeutralCenter;
        float absMag = abs(uniforms.uMagnification);
        float compensationFactor;
        
        if (absMag > 1.0) {
            // Для увеличения: стандартная компенсация
            compensationFactor = (1.0 - 1.0 / absMag) * uniforms.uParallaxCompensation;
        } else {
            // Для уменьшения: обратная компенсация
            compensationFactor = (1.0 - absMag) * uniforms.uParallaxCompensation;
        }
        
        // Для отрицательных значений инвертируем компенсацию
        if (uniforms.uMagnification < 0.0) {
            compensationFactor = -compensationFactor;
        }
        
        zoomedUV += lensOffset * compensationFactor;
    }
    
    float2 geometryUV = (fragCoord - uniforms.uGeometryOffset) / uniforms.uGeometrySize;
    
    float4 geometryData = geometryTexture.sample(textureSampler, geometryUV);
    
    // Вычисляем тень для пикселей вне стекла
    if (geometryData.a < 0.01) {
        // Вычисляем тень напрямую через SDF для корректной формы
        if (uniforms.uShadowOpacity > 0.001 && uniforms.uNumShapes > 0) {
            // Смещаем координаты для тени (тень падает в противоположном направлении от offset)
            float2 shadowPos = fragCoord - uniforms.uShadowOffset;
            
            // Вычисляем SDF в смещённой позиции
            float sd = solidSceneSDF(shadowPos, int(uniforms.uNumShapes), shapeData, uniforms.uBlend);
            
            // Тень существует где sd < shadowRadius (близко к форме или внутри)
            // sd < 0 = внутри формы, sd > 0 = снаружи
            // shadowRadius определяет как далеко от края формы распространяется тень
            if (sd < uniforms.uShadowRadius) {
                // Плавный falloff от края формы наружу
                // При sd = 0 (на границе) = максимальная тень
                // При sd = shadowRadius = тень исчезает
                float shadowFalloff = 1.0 - smoothstep(0.0, uniforms.uShadowRadius, sd);
                
                // Применяем softness для контроля резкости края
                // Меньше softness = более резкий край тени
                float softnessPower = 1.0 / max(uniforms.uShadowSoftness, 0.1);
                shadowFalloff = pow(shadowFalloff, softnessPower);
                
                float shadowAlpha = shadowFalloff * uniforms.uShadowOpacity;
                
                if (shadowAlpha > 0.001) {
                    // Возвращаем затемнение (чёрный цвет с альфой тени)
                    return float4(0.0, 0.0, 0.0, shadowAlpha);
                }
            }
        }
        
        return float4(0.0);
    }
    
    float maxDisplacement = uniforms.uThickness * 10.0;
    float2 displacement = solidDecodeDisplacement(geometryData, maxDisplacement);
    
    float2 invUSize = 1.0 / uniforms.uSize;
    
    // Выбираем текстуру для сэмплирования: размытую если blur > 0, иначе оригинальную
    // Внутри glass области используем размытую текстуру для эффекта frosted glass
    bool useBlur = uniforms.uBlur > 0.01;
    
    // Вычисляем refracted color с опциональной хроматической аберрацией
    // Используем zoomedUV для эффекта увеличительного стекла
    float4 refractColor;
    if (uniforms.uChromaticAberration < 0.01) {
        float2 refractedUV = zoomedUV + displacement * invUSize;
        if (useBlur) {
            refractColor = blurredBackgroundTexture.sample(textureSampler, refractedUV);
        } else {
            refractColor = backgroundTexture.sample(textureSampler, refractedUV);
        }
    } else {
        float dispersionStrength = uniforms.uChromaticAberration * 0.5;
        float2 redOffset = displacement * (1.0 + dispersionStrength);
        float2 blueOffset = displacement * (1.0 - dispersionStrength);
        
        float2 redUV = zoomedUV + redOffset * invUSize;
        float2 greenUV = zoomedUV + displacement * invUSize;
        float2 blueUV = zoomedUV + blueOffset * invUSize;
        
        float red, green, blue;
        float4 greenSample;
        
        if (useBlur) {
            red = blurredBackgroundTexture.sample(textureSampler, redUV).r;
            greenSample = blurredBackgroundTexture.sample(textureSampler, greenUV);
            blue = blurredBackgroundTexture.sample(textureSampler, blueUV).b;
        } else {
            red = backgroundTexture.sample(textureSampler, redUV).r;
            greenSample = backgroundTexture.sample(textureSampler, greenUV);
            blue = backgroundTexture.sample(textureSampler, blueUV).b;
        }
        
        refractColor = float4(red, greenSample.g, blue, greenSample.a);
    }
    
    // Применяем градиент от серого к прозрачному (только внутри линзы)
    // Градиент применяется ДО других эффектов (glass color tinting, saturation)
    if (uniforms.uLensGradientEnabled > 0.5) {
        float gradientFactor = calculateLensGradientFactor(fragCoord, shapeData);
        
        // Применяем точки перехода: ремапим gradientFactor из [start, end] в [0, 1]
        float startPoint = uniforms.uLensGradientStart;
        float endPoint = uniforms.uLensGradientEnd;
        float range = endPoint - startPoint;
        float remappedFactor = (range > 0.001) ? clamp((gradientFactor - startPoint) / range, 0.0, 1.0) : 0.0;
        
        // Градиент от слегка серого (верх/start) к прозрачному (низ/end)
        float grayValue = uniforms.uLensGradientGrayValue;
        float3 grayColor = float3(grayValue, grayValue, grayValue);
        float gradientStrength = 1.0 - remappedFactor; // 1.0 на start, 0.0 на end
        // Смешиваем с серым цветом: start = больше серого, end = оригинальный цвет
        refractColor.rgb = mix(refractColor.rgb, grayColor, gradientStrength * uniforms.uLensGradientIntensity);
    }
    
    // Применяем glass color tinting
    float4 finalColor = solidApplyGlassColor(refractColor, uniforms.uGlassColor);
    finalColor.rgb = solidApplySaturation(finalColor.rgb, uniforms.uSaturation);
    
    // Вычисляем edge lighting
    float normalizedHeight = geometryData.b;
    
    float thicknessScale = clamp(40.0 / max(uniforms.uThickness, 1.0), 1.0, 4.0);
    float edgeThreshold = mix(0.8, 0.5, 1.0 / thicknessScale);
    float edgeFactor = 1.0 - smoothstep(0.0, edgeThreshold, normalizedHeight);
    
    if (edgeFactor > 0.01) {
        float2 normalXY = normalize(displacement);
        
        float mainLight = max(0.0, dot(normalXY, uniforms.uLightDirection));
//        float oppositeLight = max(0.0, dot(normalXY, -uniforms.uLightDirection));
//        
//        float totalInfluence = mainLight + oppositeLight * 0.8;
        
        float totalInfluence = mainLight;
        
        float directional = pow(totalInfluence, 1.5) * uniforms.uLightIntensity * 3.0;
        float ambient = uniforms.uAmbientStrength * 0.5;
        
        float brightness = (directional + ambient) * edgeFactor * thicknessScale * 0.8;
        
        float3 bgColor = refractColor.rgb;
        float bgLuminance = dot(bgColor, SOLID_LUMA_WEIGHTS);
        
        float3 saturatedBg = bgColor / max(bgLuminance, 0.001);
        saturatedBg = mix(bgColor, saturatedBg, 0.8);
        float colorfulness = length(bgColor - float3(bgLuminance));
        float colorMix = clamp(colorfulness * 1.0 + 0.5, 0.5, 1.0);
        float3 highlightColor = mix(uniforms.uHighlightColor, saturatedBg, colorMix);
        
        finalColor.rgb = mix(finalColor.rgb, highlightColor, brightness);
    }
    
    float alpha = geometryData.a;
    return float4(finalColor.rgb * alpha, alpha);
}

// MARK: - Background Shaders

/// Vertex shader для отрисовки фона
vertex SolidVertexOut solidBackgroundVertex(uint vertexID [[vertex_id]]) {
    float2 positions[3] = {
        float2(-1.0, -1.0),
        float2( 3.0, -1.0),
        float2(-1.0,  3.0)
    };
    
    float2 texCoords[3] = {
        float2(0.0, 1.0),
        float2(2.0, 1.0),
        float2(0.0, -1.0)
    };
    
    SolidVertexOut out;
    out.position = float4(positions[vertexID], 0.0, 1.0);
    out.texCoord = texCoords[vertexID];
    
    return out;
}

/// Fragment shader для отрисовки фона
fragment float4 solidBackgroundFragment(
    SolidVertexOut in [[stage_in]],
    texture2d<float> backgroundTexture [[texture(0)]],
    sampler textureSampler [[sampler(0)]]
) {
    return backgroundTexture.sample(textureSampler, in.texCoord);
}

// MARK: - Gaussian Blur Compute Shaders

/// Структура для параметров blur
/// Должна соответствовать BlurParams в Swift
struct BlurParams {
    float sigma;           // Стандартное отклонение для Gaussian
    uint textureSizeX;     // Ширина текстуры
    uint textureSizeY;     // Высота текстуры
    uint _padding;         // Padding для выравнивания
};

/// Вычисляет Gaussian weight для заданного offset
inline float gaussianWeight(int offset, float sigma) {
    float x = float(offset);
    return exp(-(x * x) / (2.0 * sigma * sigma));
}

/// Horizontal Gaussian blur pass
/// Размывает текстуру по горизонтали
kernel void gaussianBlurHorizontal(
    texture2d<float, access::read> inputTexture [[texture(0)]],
    texture2d<float, access::write> outputTexture [[texture(1)]],
    constant BlurParams& params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    // Проверяем границы
    if (gid.x >= params.textureSizeX || gid.y >= params.textureSizeY) {
        return;
    }
    
    float sigma = params.sigma;
    
    // Для sigma=0 просто копируем пиксель
    if (sigma < 0.01) {
        outputTexture.write(inputTexture.read(gid), gid);
        return;
    }
    
    // Определяем радиус ядра (3 sigma покрывает 99.7% распределения)
    int radius = int(ceil(sigma * 3.0));
    radius = min(radius, 64); // Ограничиваем максимальный радиус
    
    float4 sum = float4(0.0);
    float weightSum = 0.0;
    
    // Суммируем взвешенные сэмплы по горизонтали
    for (int i = -radius; i <= radius; i++) {
        int sampleX = int(gid.x) + i;
        
        // Clamp к границам текстуры
        sampleX = clamp(sampleX, 0, int(params.textureSizeX) - 1);
        
        float weight = gaussianWeight(i, sigma);
        sum += inputTexture.read(uint2(sampleX, gid.y)) * weight;
        weightSum += weight;
    }
    
    // Нормализуем результат
    outputTexture.write(sum / weightSum, gid);
}

/// Vertical Gaussian blur pass
/// Размывает текстуру по вертикали (применяется после horizontal pass)
kernel void gaussianBlurVertical(
    texture2d<float, access::read> inputTexture [[texture(0)]],
    texture2d<float, access::write> outputTexture [[texture(1)]],
    constant BlurParams& params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    // Проверяем границы
    if (gid.x >= params.textureSizeX || gid.y >= params.textureSizeY) {
        return;
    }
    
    float sigma = params.sigma;
    
    // Для sigma=0 просто копируем пиксель
    if (sigma < 0.01) {
        outputTexture.write(inputTexture.read(gid), gid);
        return;
    }
    
    // Определяем радиус ядра
    int radius = int(ceil(sigma * 3.0));
    radius = min(radius, 64);
    
    float4 sum = float4(0.0);
    float weightSum = 0.0;
    
    // Суммируем взвешенные сэмплы по вертикали
    for (int i = -radius; i <= radius; i++) {
        int sampleY = int(gid.y) + i;
        
        // Clamp к границам текстуры
        sampleY = clamp(sampleY, 0, int(params.textureSizeY) - 1);
        
        float weight = gaussianWeight(i, sigma);
        sum += inputTexture.read(uint2(gid.x, sampleY)) * weight;
        weightSum += weight;
    }
    
    // Нормализуем результат
    outputTexture.write(sum / weightSum, gid);
}
