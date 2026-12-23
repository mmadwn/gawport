import AppKit
import Metal
import GawportCore
import GawportGRPC
import QuartzCore

/// Holds the newest frame between the engine's thread and the main thread.
final class FrameInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var latest: EmulatorLink.Frame?
    private var drawPending = false
    private let draw: @MainActor @Sendable () -> Void

    init(draw: @escaping @MainActor @Sendable () -> Void) { self.draw = draw }

    /// Takes a frame from any thread; frames that come faster than they are
    /// drawn replace each other.
    func submit(_ frame: EmulatorLink.Frame) {
        lock.withLock { latest = frame }
        drawSoon()
    }

    func drawSoon() {
        let isFirst = lock.withLock {
            defer { drawPending = true }
            return !drawPending
        }
        if isFirst { DispatchQueue.main.async { self.draw() } }
    }

    func take() -> EmulatorLink.Frame? {
        lock.withLock {
            drawPending = false
            return latest
        }
    }

    func clear() { lock.withLock { latest = nil } }
}

/// Draws the emulator's frames through Metal. The shared memory is wrapped in
/// a texture without copying, so pixels go from the engine straight to the GPU.
@MainActor
final class FrameRenderer {
    let layer = CAMetalLayer()
    private(set) lazy var inbox = FrameInbox { [weak self] in self?.draw() }
    /// How the picture lies on the streamed panel.
    var geometry: DisplayGeometry { didSet { if geometry != oldValue { inbox.drawSoon() } } }
    private(set) var hasFrame = false
    var onFirstFrame: (() -> Void)?

    let device = MTLCreateSystemDefaultDevice()
    /// Called after each frame, for a recording.
    var onDraw: (() -> Void)?
    private var queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?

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

    func resize(_ size: CGSize, scale: CGFloat) {
        layer.contentsScale = scale
        layer.drawableSize = CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
        // The layer stretches its old contents until something is drawn, and a
        // static guest sends no frames.
        inbox.drawSoon()
    }

    /// Forgets the stream, so the last picture of a stopped guest is not kept.
    func reset() {
        inbox.clear()
        (viewed, view, upload) = (nil, nil, nil)
        hasFrame = false
    }

    private func draw() {
        guard let frame = inbox.take(), let drawable = layer.nextDrawable(),
              render(frame, to: drawable.texture, then: { $0.present(drawable) }) else { return }
        if !hasFrame {
            hasFrame = true
            onFirstFrame?()
        }
        onDraw?()
    }

    /// Draws the current frame into any texture and reports when it is there.
    func draw(into target: MTLTexture, _ done: @escaping @Sendable () -> Void) {
        guard let frame = inbox.take() else { return }
        _ = render(frame, to: target) { $0.addCompletedHandler { _ in done() } }
    }

    /// Fits the picture into `target`. `then` gets the commands before they run.
    private func render(_ frame: EmulatorLink.Frame, to target: MTLTexture, then: (MTLCommandBuffer) -> Void) -> Bool {
        guard let pipeline, let texture = texture(for: frame), let commands = queue?.makeCommandBuffer() else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return false }
        let area = Self.picture(geometry.upright, in: CGSize(width: target.width, height: target.height))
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
        then(commands)
        commands.commit()
        return true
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
