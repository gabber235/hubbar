// Films one window with ScreenCaptureKit, even while other windows cover it. It needs the Screen
// Recording permission for the process that runs it.

import AppKit
import AVFoundation
import ScreenCaptureKit
import Synchronization

/// One window filmed into an mp4 at twice its size, 60 frames a second, without the pointer.
@MainActor
public final class FilmRecording {
    public let file: URL
    private let stream: SCStream
    /// ScreenCaptureKit holds its delegates weakly, so the recording keeps this alive.
    private let ending: FilmEnding
    private let began: ContinuousClock.Instant

    /// Starts filming `window` into `file`, replacing any file already there.
    public init(_ window: NSWindow, to file: URL) async throws {
        // Every window, not only those on screen: right after a window is ordered in, the window
        // server can list it before it marks it on screen (126 ms in one local run, longer on a
        // busy CI runner), and a film once failed there. The window number picks out exactly ours.
        let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        // A window the window server never got has no number yet (AppKit says -1).
        let number = CGWindowID(exactly: window.windowNumber)
        guard let target = shareable.windows.first(where: { $0.windowID == number }) else {
            let pid = ProcessInfo.processInfo.processIdentifier
            let ours = shareable.windows.filter { $0.owningApplication?.processID == pid }
                .map { "\($0.windowID) (\($0.isOnScreen ? "on screen" : "off screen"), \(Int($0.frame.width))x\(Int($0.frame.height)))" }
            let words = "Could not find the window of \(file.lastPathComponent) to record: window \(window.windowNumber), "
                + "\(window.isVisible ? "visible" : "not visible") to AppKit; ScreenCaptureKit listed \(shareable.windows.count) windows, "
                + "of this process: \(ours.isEmpty ? "none" : ours.joined(separator: ", "))."
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSLocalizedDescriptionKey: words])
        }
        let size = window.contentView?.frame.size ?? window.frame.size
        let configuration = SCStreamConfiguration()
        configuration.width = Int(size.width * 2)
        configuration.height = Int(size.height * 2)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.showsCursor = false

        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: file)
        let output = SCRecordingOutputConfiguration()
        output.outputURL = file
        output.outputFileType = .mp4
        output.videoCodecType = .h264

        let ending = FilmEnding()
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: target), configuration: configuration, delegate: ending)
        try stream.addRecordingOutput(SCRecordingOutput(configuration: output, delegate: ending))
        try await stream.startCapture()
        self.file = file
        self.stream = stream
        self.ending = ending
        began = .now
    }

    /// Ends the film, and returns only once its file is whole. Anything that went wrong since it
    /// began is thrown here.
    public func stop() async throws {
        let filmed = ContinuousClock.now - began
        do {
            // Not waited for: `ending` hears how it went, and gives up when nothing comes.
            Task { [stream, ending] in
                do { try await stream.stopCapture() } catch { ending.fail("could not stop", error) }
            }
            try await ending.wait()
            try await Self.check(file, filmed: filmed)
        } catch {
            throw StageError("recording \(file.lastPathComponent): \(error)")
        }
    }

    /// Checks that `file` is a film that plays and has all of what was `filmed`.
    public static func check(_ file: URL, filmed: Duration) async throws {
        guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { throw StageError("no file was written") }
        let length: Double
        do {
            let film = AVURLAsset(url: file)
            guard try await !film.loadTracks(withMediaType: .video).isEmpty else { throw StageError("it has no pictures") }
            length = try await film.load(.duration).seconds
        } catch {
            throw StageError("the file does not play: \(error)")
        }
        try check(length: length, filmed: filmed)
    }

    /// Checks a film's length in seconds. It is no `Duration`, since a broken file can say it has no
    /// number of seconds at all, or endless ones, and making a `Duration` of that crashes.
    ///
    /// A film misses a little: the system starts it at its first frame and leaves a still end off.
    /// Films of whole plays on CI's Macs were at most 3.25 s shorter than the play, with setting up
    /// and closing its window counted in. A short film may never miss half.
    public nonisolated static func check(length: Double, filmed: Duration) throws {
        let filmed = filmed / .seconds(1)
        guard length.isFinite, length > 0 else { throw StageError("the film has no length: \(length) s") }
        guard filmed - length <= min(3.5, filmed / 2) else { throw StageError("the film has \(length) s of the \(filmed) s that were filmed") }
    }
}

/// How a film ended, as ScreenCaptureKit tells it: finished, or stopped by the system (for example
/// `SCStreamError.insufficientStorage`, -3822, when the disk runs low, or a Mac that locks). The
/// first thing it says counts, since what fails after it (such as stopping a stream that already
/// stopped, -3808) would hide the reason.
public final class FilmEnding: NSObject, SCStreamDelegate, SCRecordingOutputDelegate, Sendable {
    private let outcome = Mutex<Result<Void, StageError>?>(nil)

    /// Returns when the film finished, and throws when it failed or `limit` passes without a word.
    public func wait(within limit: Duration = .seconds(20)) async throws {
        let end = ContinuousClock.now + limit
        while true {
            if let outcome = outcome.withLock({ $0 }) { return try outcome.get() }
            guard ContinuousClock.now < end else { throw StageError("the system never said that the film finished, in \(limit)") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: any Error) { fail("the system stopped it", error) }
    public func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) { fail("the system could not record", error) }
    public func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) { settle(.success(())) }

    func fail(_ what: String, _ error: any Error) {
        let error = error as NSError
        settle(.failure(StageError("\(what): \(error.localizedDescription) (\(error.domain) \(error.code))")))
    }

    private func settle(_ result: Result<Void, StageError>) {
        outcome.withLock { if $0 == nil { $0 = result } }
    }
}
