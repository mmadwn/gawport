import Foundation
import GRPC
import NIO
import SwiftProtobuf
import NemuCore

/// Thin client for the emulator's on-device gRPC service.
/// Frames arrive as raw RGBA8888 and are handed to the caller on a background queue.
public final class EmulatorLink {
    /// One streamed frame. `mapped` is the zero-copy mmap region; `rgba` is
    /// the protobuf fallback used when MMAP transport is unavailable.
    public struct Frame {
        public let mapped: MappedFrameBuffer?
        public let rgba: Data?
        public let width: Int
        public let height: Int
    }

    public typealias FrameHandler = (_ frame: Frame) -> Void

    public let port: Int
    /// The engine went away. Not called after `shutdown`.
    public var onDisconnect: (@Sendable () -> Void)?
    private let group: EventLoopGroup
    private let channel: ClientConnection
    private let client: Android_Emulation_Control_EmulatorControllerNIOClient
    private var stream: ServerStreamingCall<Android_Emulation_Control_ImageFormat, Android_Emulation_Control_Image>?
    private var input: ClientStreamingCall<Android_Emulation_Control_InputEvent, Google_Protobuf_Empty>?
    private var clipboard: ServerStreamingCall<Google_Protobuf_Empty, Android_Emulation_Control_ClipData>?

    public init(_ access: Engine.GrpcAccess) {
        self.port = access.port
        self.group = PlatformSupport.makeEventLoopGroup(loopCount: 1)
        self.channel = ClientConnection.insecure(group: group)
            .withConnectionTimeout(minimum: .seconds(2))
            .withMaximumReceiveMessageLength(64 * 1024 * 1024)
            .connect(host: "127.0.0.1", port: port)
        var options = CallOptions()
        if let token = access.token { options.customMetadata.add(name: "authorization", value: "Bearer \(token)") }
        self.client = Android_Emulation_Control_EmulatorControllerNIOClient(
            channel: channel, defaultCallOptions: options)
    }

    /// Streams the panel at this size, replacing an earlier stream.
    public func start(width: Int, height: Int, onFrame: @escaping FrameHandler) {
        stream?.cancel(promise: nil)
        var format = Android_Emulation_Control_ImageFormat()
        format.format = .rgba8888
        format.width = UInt32(width)
        format.height = UInt32(height)

        var buffer: MappedFrameBuffer?
        let mmap = ProcessInfo.processInfo.environment["NEMU_NO_MMAP"] == nil
        if mmap, let mapped = MappedFrameBuffer(size: width * height * 4) {
            buffer = mapped
            var transport = Android_Emulation_Control_ImageTransport()
            transport.channel = .mmap
            transport.handle = mapped.handle
            format.transport = transport
        }

        stream = client.streamScreenshot(format) { image in
            let w = image.format.width > 0 ? Int(image.format.width) : width
            let h = image.format.height > 0 ? Int(image.format.height) : height
            onFrame(Frame(mapped: buffer, rgba: buffer == nil ? image.image : nil,
                          width: w, height: h))
        }
        stream?.status.whenFailure { error in
            NSLog("NemuGRPC stream failed: %@", String(describing: error))
        }
    }

    public func stop() {
        stream?.cancel(promise: nil)
        stream = nil
    }

    /// Puts a finger on the panel, moves it, or lifts it. A held finger stays
    /// down until it is lifted here.
    public func touch(x: Int, y: Int, down: Bool, finger: Int32) {
        var t = Android_Emulation_Control_Touch()
        t.x = Int32(x)
        t.y = Int32(y)
        t.identifier = finger
        t.pressure = down ? 1024 : 0
        t.touchMajor = 5
        t.touchMinor = 5
        t.expiration = .neverExpire
        send { $0.touchEvent.touches = [t] }
    }

    /// Presses and releases a key.
    public func key(_ code: Int32) { send(code, .keypress) }

    /// Holds or releases a key, the way a hardware keyboard does.
    public func key(_ code: Int32, down: Bool) { send(code, down ? .keydown : .keyup) }

    private func send(_ code: Int32, _ type: Android_Emulation_Control_KeyboardEvent.KeyEventType) {
        send {
            $0.keyEvent.codeType = .evdev
            $0.keyEvent.eventType = type
            $0.keyEvent.keyCode = code
        }
    }

    /// Input shares one stream, so events arrive in the order they were made.
    private func send(_ fill: (inout Android_Emulation_Control_InputEvent) -> Void) {
        var event = Android_Emulation_Control_InputEvent()
        fill(&event)
        let call = input ?? client.streamInputEvent()
        input = call
        call.sendMessage(event, promise: nil)
    }

    /// Puts text on the guest's clipboard; `then` runs once it is there.
    public func setClipboard(_ text: String, then: @escaping @Sendable () -> Void) {
        var clip = Android_Emulation_Control_ClipData()
        clip.text = text
        client.setClipboard(clip).response.whenSuccess { _ in then() }
    }

    /// Reports text copied in the guest. On connecting, the engine repeats a
    /// clipboard it already had; that is not a copy and is left out.
    public func watchClipboard(_ onCopy: @escaping @Sendable (String) -> Void) {
        client.getClipboard(Google_Protobuf_Empty()).response.whenComplete { [weak self] current in
            guard let self else { return }
            var old = (try? current.get())?.text
            let call = self.client.streamClipboard(Google_Protobuf_Empty()) { clip in
                if clip.text != old { onCopy(clip.text) }
                old = nil
            }
            self.clipboard = call
            // This stream lasts as long as the engine does.
            call.status.whenComplete { [weak self] _ in self?.onDisconnect?() }
        }
    }

    public func shutdown() {
        onDisconnect = nil
        stop()
        clipboard?.cancel(promise: nil)
        input?.sendEnd(promise: nil)
    }

    deinit {
        stream?.cancel(promise: nil)
        let group = group
        channel.close().whenComplete { _ in group.shutdownGracefully { _ in } }
    }
}
