import SwiftUI

public extension View {
    /// Draws with the sample's locale, time zone and calendar, never this Mac's own.
    func pinnedToSample() -> some View {
        environment(\.locale, Sample.locale)
            .environment(\.timeZone, Sample.utc)
            .environment(\.calendar, Sample.calendar)
    }
}
