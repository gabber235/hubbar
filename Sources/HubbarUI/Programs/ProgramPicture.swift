import AppKit
import HubbarProgram
import SwiftUI

/// Programs drawn as pictures. No window opens, nothing takes focus and the screen is never read.
@MainActor
public enum ProgramPicture {
    /// What a program shows in the menu bar, as the image of its item. Nil when it shows nothing.
    public static func bar(_ view: HubbarProgram.View, _ scheme: ColorScheme, scale: CGFloat) -> NSImage? {
        guard !view.isHidden else { return nil }
        let renderer = ImageRenderer(content: SurfaceView(view, in: .bar).environment(\.colorScheme, scheme))
        renderer.scale = scale
        let image = renderer.nsImage
        image?.isTemplate = false
        return image
    }

    /// Every surface of one moment in a stand-in for a desktop: the menu bar, and each menu under it.
    /// `size` gives pictures of a film one size, and `details` also draws what would open beside.
    public static func png(_ surfaces: [String: HubbarProgram.View], caption: String, _ scheme: ColorScheme, size: CGSize? = nil, details: Bool = false) -> Data? {
        // Dynamic colors ask AppKit which appearance is in force, not SwiftUI.
        var data: Data?
        NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            let renderer = ImageRenderer(content: scene(surfaces, caption, size, details).environment(\.colorScheme, scheme))
            renderer.scale = 2
            data = renderer.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
        }
        return data
    }

    /// The room that fits every one of these moments, so a film of them never jumps.
    public static func size(_ moments: [[String: HubbarProgram.View]]) -> CGSize {
        let sizes = moments.map { NSHostingView(rootView: scene($0, " ", nil, false)).fittingSize }
        // Even, as video needs.
        func even(_ length: CGFloat) -> CGFloat { (length / 2).rounded(.up) * 2 }
        return CGSize(width: even(sizes.map(\.width).max() ?? 2), height: even(sizes.map(\.height).max() ?? 2))
    }

    private static func scene(_ surfaces: [String: HubbarProgram.View], _ caption: String, _ size: CGSize?, _ details: Bool) -> some SwiftUI.View {
        Desktop(surfaces: surfaces, caption: caption, details: details).frame(width: size?.width, height: size?.height, alignment: .topLeading).background(Desktop.wall).environment(\.isPicture, true)
    }

    private struct Desktop: SwiftUI.View {
        static let wall = Color(nsColor: .underPageBackgroundColor)
        let surfaces: [String: HubbarProgram.View]
        let caption: String
        let details: Bool

        private func plate(_ view: some SwiftUI.View) -> some SwiftUI.View { view.background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .windowBackgroundColor))) }

        var body: some SwiftUI.View {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: caption).font(Scale.small).foregroundStyle(Palette.caption)
                ForEach(surfaces.keys.filter { $0.hasPrefix(Surface.bar) }.sorted(), id: \.self) { bar in
                    if let view = surfaces[bar] {
                        SurfaceView(view, in: .bar).padding(.horizontal, 10).frame(height: 24)
                            .background(Capsule().fill(Color(nsColor: .windowBackgroundColor)))
                    }
                    if let menu = surfaces[Surface.menu + bar.dropFirst(Surface.bar.count)] {
                        HStack(alignment: .top, spacing: 10) {
                            plate(ProgramMenu(menu))
                            if details, !menu.details.isEmpty {
                                VStack(alignment: .leading, spacing: 10) { ForEach(Array(menu.details.enumerated()), id: \.offset) { plate(BesideView(detail: $0.element)) } }
                            }
                        }
                    }
                }
            }
            .padding(20)
            .fixedSize()
        }
    }
}
