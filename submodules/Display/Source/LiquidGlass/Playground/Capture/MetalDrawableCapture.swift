//
//  MetalDrawableCapture.swift
//  MetalPlaygroud
//
//  Captures the latest MTKView drawable texture into a persistent texture
//  so other views can sample/copy it (e.g. for “glass” background capture).
//

import MetalKit
import ObjectiveC

enum MetalDrawableCapture {
    
    private final class Storage {
        var texture: MTLTexture?
        var width: Int = 0
        var height: Int = 0
        var pixelFormat: MTLPixelFormat = .invalid
    }
    
    private static var storageKey: UInt8 = 0
    
    private static func storage(for view: MTKView) -> Storage {
        if let existing = objc_getAssociatedObject(view, &storageKey) as? Storage {
            return existing
        }
        let new = Storage()
        objc_setAssociatedObject(view, &storageKey, new, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return new
    }
    
    static func cachedTexture(for view: MTKView) -> MTLTexture? {
        storage(for: view).texture
    }
    
    /// Copies the whole `drawable.texture` into a persistent texture associated with this `MTKView`.
    /// Call this near the end of the MTKView `draw(in:)` cycle, before presenting the drawable.
    static func storeDrawable(
        from view: MTKView,
        drawable: CAMetalDrawable,
        commandBuffer: MTLCommandBuffer
    ) {
        let src = drawable.texture
        
        // `MTKView` drawable textures are often `framebufferOnly` by default.
        // Copying from a framebuffer-only texture is not allowed and will crash in debug.
        guard !src.isFramebufferOnly else { return }
        let width = src.width
        let height = src.height
        let pixelFormat = src.pixelFormat
        
        guard width > 0, height > 0, pixelFormat != .invalid else { return }
        guard let device = view.device else { return }
        
        let storage = storage(for: view)
        
        if storage.texture == nil
            || storage.width != width
            || storage.height != height
            || storage.pixelFormat != pixelFormat {
            
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: pixelFormat,
                width: width,
                height: height,
                mipmapped: false
            )
            descriptor.usage = [.shaderRead]
            descriptor.storageMode = .private
            
            storage.texture = device.makeTexture(descriptor: descriptor)
            storage.width = width
            storage.height = height
            storage.pixelFormat = pixelFormat
        }
        
        guard let dst = storage.texture else { return }
        guard let blit = commandBuffer.makeBlitCommandEncoder() else { return }
        
        blit.copy(
            from: src,
            sourceSlice: 0,
            sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: width, height: height, depth: 1),
            to: dst,
            destinationSlice: 0,
            destinationLevel: 0,
            destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
        )
        
        blit.endEncoding()
    }
}


