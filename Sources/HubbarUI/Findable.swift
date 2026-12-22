import SwiftUI

extension View {
    /// Names this part of the view, with everything inside it, so a test or a play can find it
    /// without knowing where it is drawn. It changes nothing a person sees or hears.
    func findable(_ id: String) -> some View {
        accessibilityElement(children: .contain).accessibilityIdentifier(id)
    }
}
