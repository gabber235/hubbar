import AppKit
import AVFoundation

/// A film made of pictures drawn off screen, each shown for a while. Nothing on the desktop is
/// recorded, so it needs no permission, no screen and no waiting.
@MainActor
public final class PictureFilm {
    /// The widest H.264 reaches everywhere it is played.
    private static let mostPixels: CGFloat = 4096
    private static let clock: CMTimeScale = 600

    public let file: URL
    private let size: CGSize
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let frames: AVAssetWriterInputPixelBufferAdaptor
    private var length = CMTime.zero

    /// Starts a film in `file`, replacing any there. `size` is in pixels; smaller pictures lie at
    /// its top left.
    public init(to file: URL, size: CGSize) throws {
        self.file = file
        let scale = min(1, Self.mostPixels / max(size.width, size.height))
        // H.264 takes even sizes only.
        func even(_ side: CGFloat) -> Int { max(2, Int((side * scale / 2).rounded(.up)) * 2) }
        let (width, height) = (even(size.width), even(size.height))
        self.size = size
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) { try FileManager.default.removeItem(at: file) }
        writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw FilmError("the film can't be written: \(Self.reason(writer))") }
        writer.startSession(atSourceTime: .zero)
    }

    /// Shows a picture for `seconds`, after those before it.
    public func show(_ png: Data, for seconds: Double) async throws {
        guard let picture = NSBitmapImageRep(data: png)?.cgImage else { throw FilmError("a picture of the film is empty") }
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing else { throw FilmError("the film stopped: \(Self.reason(writer))") }
            try await Task.sleep(for: .milliseconds(2))
        }
        guard let pool = frames.pixelBufferPool else { throw FilmError("the film has no room for pictures") }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let buffer = made else { throw FilmError("the film has no room for a picture") }
        draw(picture, into: buffer)
        guard frames.append(buffer, withPresentationTime: length) else { throw FilmError("the film stopped: \(Self.reason(writer))") }
        length = length + CMTime(seconds: seconds, preferredTimescale: Self.clock)
    }

    public func finish() async throws {
        guard length > .zero else {
            writer.cancelWriting()
            throw FilmError("the film has no pictures")
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: length)
        await writer.finishWriting()
        guard writer.status == .completed else { throw FilmError("the film can't be finished: \(Self.reason(writer))") }
    }

    private func draw(_ picture: CGImage, into buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let (width, height) = (CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer))
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return }
        context.setFillColor(.black)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        let scale = CGFloat(width) / size.width
        let shown = CGSize(width: CGFloat(picture.width) * scale, height: CGFloat(picture.height) * scale)
        context.draw(picture, in: CGRect(x: 0, y: CGFloat(height) - shown.height, width: shown.width, height: shown.height))
    }

    private static func reason(_ writer: AVAssetWriter) -> String { writer.error?.localizedDescription ?? "no reason given" }
}

public struct FilmError: Error, CustomStringConvertible {
    public let description: String
    init(_ description: String) { self.description = description }
}
