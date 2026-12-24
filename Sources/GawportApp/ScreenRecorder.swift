import AVFoundation
import CoreVideo
import GawportCore
import GawportGRPC

/// Records a player with the guest's sound, on the Mac's own video encoder, so
/// the guest does not pay for it.
@MainActor
final class ScreenRecorder {
    let file: URL
    private let movie: Movie
    private let renderer: FrameRenderer
    private var cache: CVMetalTextureCache?

    init(_ size: PixelSize, renderer: FrameRenderer, link: EmulatorLink, name: String) throws {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Gawport Recordings")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent(Screenshots.fileName(name, "mp4"))
        movie = try Movie(size, file)
        self.renderer = renderer
        guard let device = renderer.device else { throw GawportError.failed(tr("Gawport cannot use the graphics of this Mac.")) }
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        let movie = movie
        link.watchAudio { movie.add(sound: $0) }
        renderer.onDraw = { [weak self] in self?.capture() }
    }

    /// Draws the current frame once more, into a picture for the encoder.
    private func capture() {
        guard let cache, let picture = movie.newPicture() else { return }
        var wrapped: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, picture, nil, .bgra8Unorm, CVPixelBufferGetWidth(picture),
                                                  CVPixelBufferGetHeight(picture), 0, &wrapped)
        guard let wrapped, let target = CVMetalTextureGetTexture(wrapped) else { return }
        let movie = movie, now = CMClockGetTime(.hostTimeClock)
        let box = Movie.Picture(buffer: picture)
        renderer.draw(into: target) { movie.add(box, at: now) }
    }

    func finish(_ link: EmulatorLink?) async throws -> URL {
        renderer.onDraw = nil
        link?.stopAudio()
        try await movie.finish()
        return file
    }
}

/// The file being written. Its writer is only touched on `queue`.
private final class Movie: @unchecked Sendable {
    struct Picture: @unchecked Sendable { let buffer: CVPixelBuffer }

    private let queue = DispatchQueue(label: "gawport.recorder")
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let audio: AVAssetWriterInput
    private let pictures: AVAssetWriterInputPixelBufferAdaptor
    private let started = CMClockGetTime(.hostTimeClock)
    private let format: CMAudioFormatDescription
    private var last: (picture: Picture, at: CMTime)?
    /// Where the next sound belongs; sound comes in pieces without gaps.
    private var soundEnd: CMTime?

    init(_ size: PixelSize, _ file: URL) throws {
        writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        // Encoders want even sides.
        let width = size.width / 2 * 2, height = size.height / 2 * 2
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: width * height * 8],
        ])
        audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: EmulatorLink.soundRate,
            AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 160_000,
        ])
        video.expectsMediaDataInRealTime = true
        audio.expectsMediaDataInRealTime = true
        pictures = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        var layout = AudioStreamBasicDescription(
            mSampleRate: Double(EmulatorLink.soundRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        var description: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &layout, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                       magicCookie: nil, extensions: nil, formatDescriptionOut: &description)
        guard let description else { throw GawportError.failed(tr("The recording could not be set up.")) }
        format = description
        writer.add(video)
        writer.add(audio)
        guard writer.startWriting() else { throw writer.error ?? GawportError.failed(tr("The recording could not be started.")) }
        writer.startSession(atSourceTime: started)
    }

    func newPicture() -> CVPixelBuffer? {
        guard let pool = pictures.pixelBufferPool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        return buffer
    }

    func add(_ picture: Picture, at time: CMTime) {
        queue.async { [self] in
            guard video.isReadyForMoreMediaData, last.map({ time > $0.at }) ?? true else { return }
            pictures.append(picture.buffer, withPresentationTime: time)
            last = (picture, time)
        }
    }

    /// 16-bit stereo samples.
    func add(sound: Data) {
        let now = CMClockGetTime(.hostTimeClock), frames = sound.count / 4
        guard frames > 0 else { return }
        queue.async { [self] in
            guard audio.isReadyForMoreMediaData else { return }
            var at = soundEnd ?? now
            // After a silence the guest sends nothing, so start from the clock again.
            if (now - at).seconds > 0.3 { at = now }
            var block: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: frames * 4, blockAllocator: nil,
                                               customBlockSource: nil, offsetToData: 0, dataLength: frames * 4, flags: 0, blockBufferOut: &block)
            guard let block else { return }
            sound.withUnsafeBytes {
                _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: frames * 4)
            }
            var sample: CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: frames,
                presentationTimeStamp: at, packetDescriptions: nil, sampleBufferOut: &sample)
            if let sample { audio.append(sample) }
            soundEnd = at + CMTime(value: CMTimeValue(frames), timescale: CMTimeScale(EmulatorLink.soundRate))
        }
    }

    func finish() async throws {
        await withCheckedContinuation { done in
            queue.async { [self] in
                // A still screen sends no frames; hold the last one to the end.
                let now = CMClockGetTime(.hostTimeClock)
                if let last, video.isReadyForMoreMediaData, now > last.at {
                    pictures.append(last.picture.buffer, withPresentationTime: now)
                }
                video.markAsFinished()
                audio.markAsFinished()
                writer.finishWriting { done.resume() }
            }
        }
        if writer.status != .completed { throw writer.error ?? GawportError.failed(tr("The recording could not be saved.")) }
    }
}
