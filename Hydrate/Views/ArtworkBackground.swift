//
//  ArtworkBackground.swift
//  Hydrate
//
//  Created by Closure on 12/13/26.
//

import Metal
import SwiftUI
import MetalPerformanceShaders

#if os(iOS)
struct ArtworkBackground: UIViewRepresentable {
    let artwork: CGImage?
    let behindLyrics: Bool
    let audioTap: PlaybackAudioTap?
    @AppStorage("PlaybackBackgroundRespondsToAudio") private var respondsToAudio = true
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    
    func makeUIView(context: Context) -> Surface {
        Surface()
    }
    
    func updateUIView(_ view: Surface, context: Context) {
        view.behindLyrics = behindLyrics
        view.reduceMotion = reduceMotion
        view.dark = colorScheme == .dark
        view.setAudioTap(scenePhase == .active && respondsToAudio ? audioTap : nil)
        view.setImage(artwork)
        view.active = scenePhase == .active
    }
    
    static func dismantleUIView(_ view: Surface, coordinator: ()) {
        view.active = false
        view.setAudioTap(nil)
        view.imageTask?.cancel()
    }
    
    final class Surface: UIView {
        override class var layerClass: AnyClass { CAMetalLayer.self }
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = UIColor(white: 0.23, alpha: 1)
            guard let device = MTLCreateSystemDefaultDevice(), MPSSupportsMTLDevice(device) else { return }
            surface.device = device
            #if !targetEnvironment(simulator)
            if device.supportsFamily(.apple3) { surface.pixelFormat = .bgra10_xr }
            #endif
            let format = surface.pixelFormat
            Task { [weak self] in
                guard let resources = await BackdropResources.make(device: device, format: format),
                      let self else { return }
                renderer = CompositeRenderer(resources: resources, surface: surface)
                updatePlayback()
            }
        }
        
        required init?(coder: NSCoder) { nil }
        
        var behindLyrics = false {
            didSet { if behindLyrics != oldValue { updateFrameRate() } }
        }
        var reduceMotion = false
        var dark = true
        var active = false {
            didSet { if active != oldValue { updatePlayback() } }
        }
        fileprivate var imageTask: Task<Void, Never>?
        private var renderer: CompositeRenderer?
        private var audioTap: PlaybackAudioTap?
        private var image: CGImage?
        private var artwork: MTLTexture?
        private var displayLink: CADisplayLink?
        private var lastTimestamp: CFTimeInterval?
        private var drawableSize = CGSize.zero
        private var surface: CAMetalLayer { layer as! CAMetalLayer }
        
        override func didMoveToWindow() {
            super.didMoveToWindow()
            updatePlayback()
        }
        
        override func layoutSubviews() {
            super.layoutSubviews()
            // Only the blurred backdrop is upscaled. Text and controls stay at native scale.
            let scale = traitCollection.displayScale / 2
            let size = CGSize(width: ceil(bounds.width * scale), height: ceil(bounds.height * scale))
            if size != drawableSize, size.width > 0, size.height > 0 {
                drawableSize = size
                surface.drawableSize = size
            }
        }
        
        func setAudioTap(_ newTap: PlaybackAudioTap?) {
            guard audioTap !== newTap else { return }
            audioTap?.enableSpectrum(false)
            audioTap = newTap
            audioTap?.enableSpectrum(true)
        }
        
        func setImage(_ image: CGImage?) {
            guard image !== self.image || imageTask == nil, let device = surface.device else { return }
            self.image = image
            imageTask?.cancel()
            imageTask = Task { [weak self] in
                let texture = await BackdropResources.texture(for: image, device: device)
                guard !Task.isCancelled, let self, let texture else { return }
                artwork = texture
                updatePlayback()
            }
        }
        
        private func updatePlayback() {
            guard active, window != nil, renderer != nil, artwork != nil else {
                displayLink?.invalidate()
                displayLink = nil
                lastTimestamp = nil
                return
            }
            if displayLink == nil {
                let link = CADisplayLink(target: self, selector: #selector(step))
                displayLink = link
                updateFrameRate()
                link.add(to: .main, forMode: .common)
            }
        }
        
        private func updateFrameRate() {
            let maximum = Float(window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
            let rate = min(maximum, behindLyrics ? 120 : 60)
            displayLink?.preferredFrameRateRange = .init(minimum: min(60, rate), maximum: rate, preferred: rate)
        }
        
        @objc private func step(_ link: CADisplayLink) {
            guard let renderer, let artwork, drawableSize != .zero else { return }
            let timestamp = link.targetTimestamp
            let delta = min(0.1, max(0, timestamp - (lastTimestamp ?? link.timestamp)))
            let rate = link.preferredFrameRateRange.preferred ?? 60
            let frame = CompositeRenderer.Frame(
                artwork: artwork, size: drawableSize, scale: Float(traitCollection.displayScale),
                behindLyrics: behindLyrics, dark: dark, reduceMotion: reduceMotion,
                elapsed: Float(delta), ticks: Float(delta) * rate, levels: audioTap?.spectrum() ?? .zero
            )
            if renderer.submit(frame) { lastTimestamp = timestamp }
        }
    }
}

#endif

// Only immutable snapshots cross the queue boundary. The serial queue owns all
// mutable GPU resources, including interrupted artwork transitions.
final class CompositeRenderer {
    private static let crossfadeCurve = UnitCurve.bezier(
        startControlPoint: .zero,
        endControlPoint: .init(x: 0.3, y: 1)
    )
    
    private let resources: BackdropResources
    private let surface: CAMetalLayer
    
    init(resources: BackdropResources, surface: CAMetalLayer) {
        self.resources = resources
        self.surface = surface
    }
    
    private let queue = DispatchQueue(label: "Hydrate.Backdrop", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let inFlight = DispatchSemaphore(value: 2)
    private var artwork: MTLTexture?
    private var previous: MTLTexture?
    private var blended: MTLTexture?
    private var crossfade: Float = 1
    private var rotation: MTLTexture?
    private var blurred: MTLTexture?
    private var blur: MPSImageGaussianBlur?
    private var blurRadius: Float = 0
    private var pinchMix: Float = 0
    private var power = SIMD3<Float>.zero
    private var time: Float = 0
    
    func submit(_ frame: Frame) -> Bool {
        // Never wait for a drawable or a GPU fence on the lyrics display link.
        guard inFlight.wait(timeout: .now()) == .success else { return false }
        queue.async { self.draw(frame) }
        return true
    }
    
    private func draw(_ frame: Frame) {
        var submitted = false
        defer { if !submitted { inFlight.signal() } }
        let size = frame.size
        let width = Int(size.width) / 2
        let height = Int(size.height) / 2
        guard width > 0, height > 0 else { return }
        let device = resources.queue.device
        let behindLyrics = frame.behindLyrics
        let target: Float = behindLyrics ? 1 : 0
        if artwork == nil { pinchMix = target }
        if artwork !== frame.artwork {
            #if os(macOS)
            // The inspector can replace the artwork while the animation clock is paused.
            previous = nil
            #else
            previous = blended ?? artwork
            #endif
            artwork = frame.artwork
            blended = nil
            crossfade = previous == nil ? 1 : 0
        }
        let artwork = frame.artwork
        if rotation?.width != width || rotation?.height != height || blurred == nil {
            rotation = resources.target(width: width, height: height)
            blurred = resources.target(width: width, height: height)
            blurRadius = 0
        }
        guard let rotation, let blurred, let command = resources.queue.makeCommandBuffer() else { return }
        let wide = size.width > size.height
        let tick = frame.ticks / (frame.reduceMotion ? 600 : 60)
        let step = tick / 0.4
        time += tick
        pinchMix = min(pinchMix + step, max(pinchMix - step, target))
        crossfade = min(1, crossfade + step)
        let desiredRadius: Float = wide ? (behindLyrics ? 120 : 200) : (behindLyrics ? 85 : 160)
        if blurRadius == 0 {
            blurRadius = desiredRadius
        } else {
            blurRadius += min(frame.ticks, max(-frame.ticks, desiredRadius - blurRadius))
        }
        let sigma = blurRadius.rounded() * frame.scale / 4
        if blur?.sigma != sigma {
            blur = MPSImageGaussianBlur(device: device, sigma: sigma)
        }
        guard let blur else { return }
        let levels = frame.levels
        let gain = 1 - exp(-frame.elapsed * (levels.x > power.x ? 24 : 6))
        power += gain * (levels - power)
        let aspect = Float(size.width / size.height)
        var uniforms = Uniforms(
            aspect: .init(max(1, 1 / aspect), max(1, aspect)),
            time: time,
            pinchMix: Float(UnitCurve.easeInOut.value(at: Double(pinchMix))),
            warpMix: (1 + sin(time / 3.5)) / 2,
            saturation: wide ? (behindLyrics ? 2.4 : 2.9) : (behindLyrics ? 2 : 2.4),
            blackScrimAlpha: frame.dark ? 0.5 : 0.35,
            textureMix: Float(Self.crossfadeCurve.value(at: Double(crossfade))),
            spectrumPower: power
        )
        #if os(macOS)
        let effects = frame.effects
        let instances = effects.layers ? 3 : 1
        let output = effects.blur ? blurred : rotation
        if !effects.shadow { uniforms.blackScrimAlpha = 0 }
        if !effects.saturation { uniforms.saturation = 1 }
        uniforms.options = .init(
            effects.rotation ? 1 : 0, effects.warp ? 1 : 0,
            effects.highlight ? 1 : 0, effects.lut ? 1 : 0
        )
        #else
        let instances = 3
        let output = blurred
        #endif
        if crossfade < 1, let previous {
            if blended == nil { blended = resources.target(width: artwork.width, height: artwork.height) }
            if let blended {
                encodeQuad(
                    command, to: blended, pipeline: resources.blend,
                    uniforms: &uniforms, source: previous, destination: artwork
                )
            }
        } else {
            previous = nil
            blended = nil
        }
        encodeQuad(
            command, to: rotation, pipeline: resources.rotation,
            uniforms: &uniforms, source: blended ?? artwork, instances: instances
        )
        if output === blurred {
            blur.encode(commandBuffer: command, sourceTexture: rotation, destinationTexture: blurred)
        }
        
        guard let drawable = surface.nextDrawable() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        let mesh = wide ? resources.wide : resources.compact
        encoder.setRenderPipelineState(resources.pinch)
        encoder.setVertexBuffer(mesh.vertices, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        #if os(macOS)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        #endif
        encoder.setFragmentTexture(output, index: 0)
        encoder.setFragmentTexture(resources.lut, index: 1)
        encoder.drawIndexedPrimitives(
            type: .triangle,
            indexCount: mesh.count,
            indexType: .uint16,
            indexBuffer: mesh.indices,
            indexBufferOffset: 0
        )
        encoder.endEncoding()
        command.present(drawable)
        command.addCompletedHandler { [inFlight] _ in inFlight.signal() }
        submitted = true
        command.commit()
    }
    
    private func encodeQuad(
        _ command: MTLCommandBuffer,
        to target: MTLTexture,
        pipeline: MTLRenderPipelineState,
        uniforms: inout Uniforms,
        source: MTLTexture,
        destination: MTLTexture? = nil,
        instances: Int = 1
    ) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentTexture(destination, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: instances)
        encoder.endEncoding()
    }
    
    struct Frame {
        let artwork: MTLTexture
        let size: CGSize
        let scale: Float
        let behindLyrics: Bool
        let dark: Bool
        let reduceMotion: Bool
        let elapsed: Float
        let ticks: Float
        let levels: SIMD3<Float>
        #if os(macOS)
        let effects: BackdropEffects
        #endif
    }
    
    private struct Uniforms {
        var aspect: SIMD2<Float>
        var time: Float
        var pinchMix: Float
        var warpMix: Float
        var saturation: Float
        var blackScrimAlpha: Float
        var textureMix: Float
        var spectrumPower: SIMD3<Float>
        #if os(macOS)
        var options = SIMD4<UInt32>.zero
        #endif
    }
}

struct BackdropResources {
    @concurrent
    static func make(device: MTLDevice, format: MTLPixelFormat) async -> Self? {
        guard let library = device.makeDefaultLibrary(), let queue = device.makeCommandQueue(),
              let compact = BackdropMesh(device: device, wide: false),
              let wide = BackdropMesh(device: device, wide: true),
              let lut = lookupTable(device: device) else { return nil }
        
        func pipeline(_ vertex: String, _ fragment: String, format: MTLPixelFormat) -> MTLRenderPipelineState? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = fragment
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            descriptor.colorAttachments[0].pixelFormat = format
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        guard let blend = pipeline("blend_vertex", "blended_fragment", format: .rgba16Float),
              let rotation = pipeline("rotation_vertex", "rotation_fragment", format: .rgba16Float),
              let pinch = pipeline("pinch_vertex", "pinch_fragment", format: format) else { return nil }
        return .init(queue: queue, compact: compact, wide: wide, blend: blend, rotation: rotation, pinch: pinch, lut: lut)
    }
    
    @concurrent
    static func texture(for image: CGImage?, device: MTLDevice) async -> MTLTexture? {
        let side = 512
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: side, height: side, mipmapped: false
        )
        guard let texture = device.makeTexture(descriptor: descriptor),
              let bitmap = bitmap(width: side, height: side), let pixels = bitmap.data else { return nil }
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        bitmap.setFillColor(gray: 0.3, alpha: 1)
        bitmap.fill(rect)
        if let image { bitmap.draw(image, in: rect) }
        texture.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: pixels, bytesPerRow: side * 4)
        return texture
    }
    
    private static func bitmap(width: Int, height: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }
    
    private static func lookupTable(device: MTLDevice) -> MTLTexture? {
        let side = 32
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type3D
        descriptor.pixelFormat = .rgba8Unorm
        descriptor.width = side
        descriptor.height = side
        descriptor.depth = side
        #if os(macOS)
        let image = NSImage(named: "BackdropLUT")?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #else
        let image = UIImage(named: "BackdropLUT")?.cgImage
        #endif
        guard let image, image.width == side, image.height == side * side,
              let bitmap = bitmap(width: side, height: side * side), let pixels = bitmap.data,
              let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        bitmap.draw(image, in: .init(x: 0, y: 0, width: side, height: side * side))
        texture.replace(
            region: MTLRegionMake3D(0, 0, 0, side, side, side), mipmapLevel: 0, slice: 0,
            withBytes: pixels, bytesPerRow: side * 4, bytesPerImage: side * side * 4
        )
        return texture
    }
    
    let queue: MTLCommandQueue
    let compact: BackdropMesh
    let wide: BackdropMesh
    let blend: MTLRenderPipelineState
    let rotation: MTLRenderPipelineState
    let pinch: MTLRenderPipelineState
    let lut: MTLTexture
    
    func target(width: Int, height: Int) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        return queue.device.makeTexture(descriptor: descriptor)
    }
}
