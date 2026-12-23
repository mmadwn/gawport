import AppKit
import Metal
import NemuCore
import NemuGRPC
import QuartzCore

/// Draws the emulator's frames through Metal. The shared memory is wrapped in
/// a texture without copying, so pixels go from the engine straight to the GPU.
final class FrameRenderer {
    let layer = CAMetalLayer()
    /// How the picture lies on the streamed panel. Main thread only.
    var geometry: DisplayGeometry { didSet { if geometry != oldValue { drawSoon() } } }
    private(set) var hasFrame = false
    var onFirstFrame: (() -> Void)?

    private let device = MTLCreateSystemDefaultDevice()
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?

    private let lock = NSLock()
    private var latest: EmulatorLink.Frame?
    private var drawPending = false

    /// The mapping behind `view`, held because the texture does not own it.
    private var viewed: MappedFrameBuffer?
    private var view: MTLTexture?
    private var upload: MTLTexture?

    private static let shaders = """
    #include <metal_stdlib>
    using namespace metal;
    struct VOut { float4 position [[position]]; float2 uv; };
    // map: where the picture's top left, right edge and bottom edge lie on the panel.
    vertex VOut vertexMain(uint id [[vertex_id]], constant float2 *map [[buffer(0)]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        VOut out;
        out.position = float4(p.x * 2.0 - 1.0, 1.0 - p.y * 2.0, 0.0, 1.0);
        out.uv = map[0] + p.x * (map[1] - map[0]) + p.y * (map[2] - map[0]);
        return out;
    }
    fragment float4 fragmentMain(VOut in [[stage_in]], texture2d<float> tex [[texture(0)]]) {
        constexpr sampler s(coord::normalized, filter::linear, address::clamp_to_edge);
        return tex.sample(s, in.uv);
    }
    """

    init(geometry: DisplayGeometry) {
        self.geometry = geometry
        layer.isOpaque = true
        layer.framebufferOnly = true
        layer.pixelFormat = .bgra8Unorm
        layer.device = device
        guard let device else {
            NSLog("FrameRenderer: no Metal device")
            return
        }
        queue = device.makeCommandQueue()
        do {
            let library = try device.makeLibrary(source: Self.shaders, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "vertexMain")
            descriptor.fragmentFunction = library.makeFunction(name: "fragmentMain")
            descriptor.colorAttachments[0].pixelFormat = layer.pixelFormat
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            NSLog("FrameRenderer: Metal setup failed: %@", String(describing: error))
        }
    }

    /// Takes a frame from any thread; only the newest one is drawn.
    func submit(_ frame: EmulatorLink.Frame) {
        lock.lock()
        latest = frame
        lock.unlock()
        drawSoon()
    }

    func resize(_ size: CGSize, scale: CGFloat) {
        layer.contentsScale = scale
        layer.drawableSize = CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
        // The layer stretches its old contents until something is drawn, and a
        // static guest sends no frames.
        drawSoon()
    }

    /// Forgets the stream, so the last picture of a stopped guest is not kept.
    func reset() {
        lock.lock()
        latest = nil
        lock.unlock()
        (viewed, view, upload) = (nil, nil, nil)
        hasFrame = false
    }

    private func drawSoon() {
        lock.lock()
        defer { lock.unlock() }
        guard !drawPending else { return }
        drawPending = true
        DispatchQueue.main.async { [weak self] in self?.draw() }
    }

    private func draw() {
        lock.lock()
        let frame = latest
        drawPending = false
        lock.unlock()
        guard let frame, let pipeline, let texture = texture(for: frame),
              let drawable = layer.nextDrawable(),
              let commands = queue?.makeCommandBuffer() else { return }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        let area = Self.picture(geometry.upright, in: layer.drawableSize)
        encoder.setViewport(MTLViewport(originX: area.minX, originY: area.minY, width: area.width,
                                        height: area.height, znear: 0, zfar: 1))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(texture, index: 0)
        let map = [(0.0, 0.0), (1.0, 0.0), (0.0, 1.0)].map { x, y in
            let p = geometry.panelPoint(x, y)
            return SIMD2<Float>(Float(p.x), Float(p.y))
        }
        encoder.setVertexBytes(map, length: MemoryLayout<SIMD2<Float>>.stride * map.count, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        // The GPU still reads the mapping after this function returns.
        let mapped = frame.mapped
        commands.addCompletedHandler { _ in withExtendedLifetime(mapped) {} }
        commands.present(drawable)
        commands.commit()
        if !hasFrame {
            hasFrame = true
            onFirstFrame?()
        }
    }

    /// The largest centered rectangle with the picture's shape.
    static func picture(_ size: PixelSize, in bounds: CGSize) -> CGRect {
        let scale = min(bounds.width / CGFloat(size.width), bounds.height / CGFloat(size.height))
        let width = CGFloat(size.width) * scale, height = CGFloat(size.height) * scale
        return CGRect(x: (bounds.width - width) / 2, y: (bounds.height - height) / 2, width: width, height: height)
    }

    private func texture(for frame: EmulatorLink.Frame) -> MTLTexture? {
        guard let device else { return nil }
        let rowBytes = frame.width * 4
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: frame.width, height: frame.height, mipmapped: false)
        descriptor.usage = .shaderRead
        descriptor.storageMode = .shared

        // A texture can only view memory whose rows are multiples of 16 bytes.
        if let mapped = frame.mapped, rowBytes % 16 == 0 {
            if viewed !== mapped || view?.width != frame.width || view?.height != frame.height {
                view = mapped.makeBuffer(device: device)?
                    .makeTexture(descriptor: descriptor, offset: 0, bytesPerRow: rowBytes)
                viewed = mapped
            }
            return view
        }
        if upload?.width != frame.width || upload?.height != frame.height {
            upload = device.makeTexture(descriptor: descriptor)
        }
        let region = MTLRegionMake2D(0, 0, frame.width, frame.height)
        if let mapped = frame.mapped {
            upload?.replace(region: region, mipmapLevel: 0, withBytes: mapped.bytes, bytesPerRow: rowBytes)
        } else if let data = frame.rgba, data.count >= rowBytes * frame.height {
            data.withUnsafeBytes {
                upload?.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: rowBytes)
            }
        }
        return upload
    }
}
