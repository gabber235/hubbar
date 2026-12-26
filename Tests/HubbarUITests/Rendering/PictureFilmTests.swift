import AVFoundation
import Foundation
import HubbarStage
import HubbarUI
import SwiftUI
import Testing

/// Films made of pictures, which prove changes to people who were not there.
@MainActor
struct PictureFilmTests {
    private let file = FileManager.default.temporaryDirectory.appending(path: "hubbar-film-\(UUID().uuidString).mp4")

    @Test func `a film holds each picture as long as asked, and plays`() async throws {
        defer { try? FileManager.default.removeItem(at: file) }
        let film = try PictureFilm(to: file, size: CGSize(width: 101, height: 60))
        for color in [Color.red, .blue] {
            let picture = try Screen(Rectangle().fill(color), size: CGSize(width: 50, height: 30)).picture()
            try await film.show(picture, for: 1.5)
        }
        try await film.finish()

        let asset = AVURLAsset(url: file)
        #expect(try await asset.load(.duration).seconds == 3)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        // An odd side becomes even, which H.264 needs.
        #expect(try await track.load(.naturalSize) == CGSize(width: 102, height: 60))
        let frames = AVAssetImageGenerator(asset: asset)
        (frames.requestedTimeToleranceBefore, frames.requestedTimeToleranceAfter) = (.zero, .zero)
        for (second, isRed) in [(0.5, true), (2.5, false)] {
            let color = try #require(NSBitmapImageRep(cgImage: try await frames.image(at: CMTime(seconds: second, preferredTimescale: 600)).image).colorAt(x: 20, y: 20))
            #expect((color.redComponent > color.blueComponent) == isRed)
        }
    }

    @Test func `a film without pictures is an error, not an empty file`() async throws {
        let film = try PictureFilm(to: file, size: CGSize(width: 100, height: 60))
        await #expect(throws: FilmError.self) { try await film.finish() }
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }
}
