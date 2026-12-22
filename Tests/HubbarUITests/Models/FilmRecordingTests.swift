import AVFoundation
import Foundation
import HubbarStage
import ScreenCaptureKit
import Testing

/// A film that failed never passes for one that worked. Nothing here records the screen: the
/// system's own callbacks are called by hand, and the films are made from plain frames.
struct FilmRecordingTests {
    private let failure = NSError(domain: "com.apple.ReplayKit.RPRecordingErrorDomain", code: -5822)

    private func output(_ ending: FilmEnding) -> SCRecordingOutput {
        SCRecordingOutput(configuration: SCRecordingOutputConfiguration(), delegate: ending)
    }

    private func message(_ work: () async throws -> Void) async -> String {
        do { try await work() } catch { return "\(error)" }
        return "nothing was thrown"
    }

    @Test func aFinishedFilmEnds() async throws {
        let ending = FilmEnding()
        ending.recordingOutputDidFinishRecording(output(ending))
        try await ending.wait(within: .zero)
    }

    /// Both callbacks that say it failed count, and whatever comes after does not hide the reason.
    @Test(arguments: [true, false]) func aFailedFilmSaysWhy(theStreamStopped: Bool) async throws {
        let ending = FilmEnding()
        if theStreamStopped {
            ending.stream(SCStream(filter: SCContentFilter(), configuration: SCStreamConfiguration(), delegate: nil), didStopWithError: failure)
        } else {
            ending.recordingOutput(output(ending), didFailWithError: failure)
        }
        ending.recordingOutputDidFinishRecording(output(ending))
        #expect(await message { try await ending.wait(within: .zero) }.contains("RPRecordingErrorDomain -5822"))
    }

    /// The system may never call back at all. That ends too, and as a failure.
    @Test(.timeLimit(.minutes(1))) func aSilentSystemIsAFailure() async {
        #expect(await message { try await FilmEnding().wait(within: .milliseconds(100)) }.contains("never said"))
    }

    @Test func onlyAWholeFilmPasses() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "films-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let film = folder.appending(path: "whole.mp4"), cut = folder.appending(path: "cut.mp4"), empty = folder.appending(path: "empty.mp4")
        try await makeFilm(film, seconds: 2)
        let bytes = try Data(contentsOf: film)
        try bytes.prefix(bytes.count / 2).write(to: cut)
        try Data().write(to: empty)

        try await FilmRecording.check(film, filmed: .seconds(2.5))
        for broken in [cut, empty] { #expect(await message { try await FilmRecording.check(broken, filmed: .seconds(2)) }.contains("does not play")) }
        #expect(await message { try await FilmRecording.check(folder.appending(path: "none.mp4"), filmed: .seconds(2)) }.contains("no file"))
    }

    /// A film that plays but lacks its end fails, however long it is.
    @Test(arguments: [(6, 10), (25, 40), (1, 3)]) func aPlayableFilmWithoutItsEndFails(seconds: Int, filmed: Int) async throws {
        let film = FileManager.default.temporaryDirectory.appending(path: "film-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: film) }
        try await makeFilm(film, seconds: seconds)
        try await FilmRecording.check(film, filmed: .seconds(seconds))
        #expect(await message { try await FilmRecording.check(film, filmed: .seconds(filmed)) }.contains("that were filmed"))
    }

    /// What CI's films lack passes, and a length that is no number fails instead of crashing.
    @Test func theLengthOfAFilm() async throws {
        for (length, filmed) in [(9.2, 10.2), (26.95, 30.2), (9.56, 12.8)] { try FilmRecording.check(length: length, filmed: .seconds(filmed)) }
        for length in [Double.nan, .infinity, -.infinity, 0, -1] {
            #expect(await message { try FilmRecording.check(length: length, filmed: .seconds(10)) }.contains("no length"))
        }
    }

    private func makeFilm(_ file: URL, seconds: Int) async throws {
        let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0 ... seconds * 10 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
            #expect(frames.append(try #require(buffer), withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        try #require(writer.status == .completed, "\(String(describing: writer.error))")
    }
}
