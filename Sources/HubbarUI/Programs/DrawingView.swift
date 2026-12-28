import AppKit
import HubbarProgram
import SwiftUI

/// A drawing in one color, so it sits in a row like a symbol.
struct DrawingView: SwiftUI.View {
    let drawing: Drawing
    /// A little more than the text beside it, which it has to hold its own against.
    @ScaledMetric private var usual: CGFloat = 12

    init(_ drawing: Drawing) { self.drawing = drawing }

    var body: some SwiftUI.View {
        let side = drawing.height.map { CGFloat($0) } ?? usual
        Image(nsImage: Self.image(drawing)).resizable().renderingMode(.template).frame(width: side, height: side)
    }

    private static let images = NSCache<NSString, NSImage>()

    private static func image(_ drawing: Drawing) -> NSImage {
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="\#(drawing.size)" height="\#(drawing.size)" viewBox="0 0 \#(drawing.size) \#(drawing.size)" fill-rule="evenodd"><path d="\#(drawing.path)"/></svg>"#
        if let image = images.object(forKey: svg as NSString) { return image }
        let image = NSImage(data: Data(svg.utf8)) ?? NSImage()
        images.setObject(image, forKey: svg as NSString)
        return image
    }
}
