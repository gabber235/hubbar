// Films one window with ScreenCaptureKit, even while other windows cover it. It needs the Screen
// Recording permission for the process that runs it.

import AppKit
import ScreenCaptureKit

/// One window filmed into an mp4 at twice its size, 60 frames a second, without the pointer.
final class FilmRecording {
    let file: URL
    private let stream: SCStream
    /// ScreenCaptureKit holds its delegates weakly, so the recording keeps its watcher alive.
    private let watcher: FilmStreamWatcher

    /// Starts filming `window` into `file`, replacing any file already there.
    init(_ window: NSWindow, to file: URL) async throws {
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

        let watcher = FilmStreamWatcher(file: file)
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: target), configuration: configuration, delegate: watcher)
        try stream.addRecordingOutput(SCRecordingOutput(configuration: output, delegate: watcher))
        try await stream.startCapture()
        self.file = file
        self.stream = stream
        self.watcher = watcher
    }

    /// Ends the film and finishes its file.
    func stop() async throws {
        try await stream.stopCapture()
    }
}

/// Hears from ScreenCaptureKit while a film records. When the system ends the recording itself
/// (for example `SCStreamError.insufficientStorage`, -3822, when the disk runs low), the film
/// fails at once with that error. Without this, the film went on unrecorded, and its own stop
/// later failed with -3808 ("already stopped"), which hid the reason.
private nonisolated final class FilmStreamWatcher: NSObject, SCStreamDelegate, SCRecordingOutputDelegate, Sendable {
    let file: URL

    init(file: URL) { self.file = file }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        let error = error as NSError
        let words = "FAIL the system stopped recording \(file.lastPathComponent): \(error.localizedDescription) (\(error.domain) \(error.code))\n"
        FileHandle.standardOutput.write(Data(words.utf8))
        FileHandle.standardError.write(Data("HubbarLook: \(words)".utf8))
        exit(1)
    }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        FileHandle.standardError.write(Data("HubbarLook: recording failed: \(error)\n".utf8))
    }
}
