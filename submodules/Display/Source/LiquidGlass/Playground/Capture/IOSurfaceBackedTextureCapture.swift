//
//  IOSurfaceBackedTextureCapture.swift
//  MetalPlaygroud
//
//  Zero-copy texture capture using IOSurface.
//  Allows rendering CALayer directly into shared memory that Metal can read as a texture.
//

import Foundation
import IOSurface
import Metal
import CoreGraphics
import CoreVideo
import QuartzCore
import UIKit

/// Manages an IOSurface-backed texture for zero-copy layer capture.
/// The IOSurface memory is shared between Core Graphics (for rendering) and Metal (for sampling).
public final class IOSurfaceBackedTextureCapture {
    
    // MARK: - Properties
    
    /// The IOSurface backing store
    private var ioSurface: IOSurface?
    
    /// CGContext for rendering into the IOSurface
    private var cgContext: CGContext?
    
    /// Metal texture view into the IOSurface (zero-copy)
    public private(set) var texture: MTLTexture?
    
    /// Current dimensions
    private var currentWidth: Int = 0
    private var currentHeight: Int = 0
    
    /// The Metal device used to create textures
    private weak var device: MTLDevice?
    
    /// Color space for rendering
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    
    // MARK: - Initialization
    
    public init() {}
    
    deinit {
        texture = nil
        cgContext = nil
        ioSurface = nil
    }
    
    // MARK: - Public Methods
    
    /// Ensures the IOSurface and texture are sized correctly.
    /// Call this when the drawable size changes.
    /// - Parameters:
    ///   - width: Width in pixels
    ///   - height: Height in pixels
    ///   - device: Metal device to create the texture
    /// - Returns: true if resize occurred, false if size was already correct
    @discardableResult
    public func resize(width: Int, height: Int, device: MTLDevice) -> Bool {
        guard width > 0, height > 0 else { return false }
        guard width != currentWidth || height != currentHeight || self.device == nil else {
            return false
        }
        
        self.device = device
        currentWidth = width
        currentHeight = height
        
        // Release old resources
        texture = nil
        cgContext = nil
        ioSurface = nil
        
        // Create new IOSurface with proper bytesPerRow alignment (required by Metal)
        let alignment = device.minimumLinearTextureAlignment(for: .bgra8Unorm)
        let bytesPerRow = ((width * 4) + alignment - 1) & ~(alignment - 1)
        let properties: [IOSurfacePropertyKey: Any] = [
            .width: width,
            .height: height,
            .bytesPerElement: 4,
            .bytesPerRow: bytesPerRow,
            .pixelFormat: UInt32(kCVPixelFormatType_32BGRA)
        ]
        
        guard let surface = IOSurface(properties: properties) else {
            assertionFailure("Failed to create IOSurface")
            return false
        }
        ioSurface = surface
        
        // Create CGContext backed by IOSurface memory
        // Lock the surface to get the base address
        surface.lock(options: [], seed: nil)
        let baseAddress = surface.baseAddress
        
        // BGRA with premultiplied alpha, little-endian byte order
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        
        cgContext = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: surface.bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        )
        
        surface.unlock(options: [], seed: nil)
        
        guard cgContext != nil else {
            assertionFailure("Failed to create CGContext")
            return false
        }
        
        // Create Metal texture from IOSurface (zero-copy!)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared
        
        texture = device.makeTexture(
            descriptor: descriptor,
            iosurface: surface as IOSurfaceRef,
            plane: 0
        )
        
        guard texture != nil else {
            assertionFailure("Failed to create MTLTexture from IOSurface")
            return false
        }
        
        return true
    }
    
    /// Renders a layer into the IOSurface.
    /// The Metal texture is automatically updated (zero-copy).
    /// - Parameters:
    ///   - layer: The CALayer to render
    ///   - rect: The rectangle in the layer's coordinate space to capture
    ///   - scale: The scale factor (typically UIScreen.main.scale)
    ///   - hideViews: Optional views to temporarily hide during capture
    public func render(
        _ layer: CALayer,
        in rect: CGRect,
        scale: CGFloat = 1.0,
        hidingViews: [UIView] = []
    ) {
        guard let surface = ioSurface,
              let context = cgContext else {
            return
        }
        
        // Hide views temporarily
        let previousAlphas = hidingViews.map { $0.alpha }
        hidingViews.forEach { $0.alpha = 0 }
        
        // Lock the surface for CPU access
        surface.lock(options: [], seed: nil)
        
        // Clear the context
        context.clear(CGRect(x: 0, y: 0, width: currentWidth, height: currentHeight))
        
        // Save graphics state
        context.saveGState()
        
        // Flip coordinate system (Core Graphics is bottom-up, UIKit is top-down)
        context.translateBy(x: 0, y: CGFloat(currentHeight))
        context.scaleBy(x: scale, y: -scale)
        
        // Translate to capture the correct region
        context.translateBy(x: -rect.origin.x, y: -rect.origin.y)
        
        // Render the layer
        layer.render(in: context)
        
        // Restore graphics state
        context.restoreGState()
        
        // Unlock the surface
        surface.unlock(options: [], seed: nil)
        
        // Restore view alphas
        for (view, alpha) in zip(hidingViews, previousAlphas) {
            view.alpha = alpha
        }
    }
    
    /// Convenience method to render a view's layer.
    /// - Parameters:
    ///   - view: The view whose layer to render
    ///   - rect: The rectangle in the view's superview coordinate space
    ///   - scale: The scale factor
    public func render(
        viewLayer view: UIView,
        in rect: CGRect,
        scale: CGFloat = UIScreen.main.scale,
        hidingViews: [UIView] = []
    ) {
        guard let superview = view.superview else { return }
        render(superview.layer, in: rect, scale: scale, hidingViews: hidingViews)
    }
}

