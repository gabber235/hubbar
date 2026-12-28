import HubbarProgram
import SwiftUI

/// Goes through the moments that were recorded.
struct TimeStrip: SwiftUI.View {
    @Bindable var model: ProgramsModel

    var body: some SwiftUI.View {
        HStack(spacing: Scale.gap + 4) {
            if model.isLookingBack, let step = model.step {
                Button { model.place = max(0, model.place - 1) } label: { Image(systemName: "chevron.left") }.disabled(model.place == 0).accessibilityLabel("The moment before")
                Slider(value: Binding { Double(model.place) } set: { model.place = Int($0.rounded()) }, in: 0 ... Double(max(1, model.past.count - 1))).accessibilityLabel("Moment")
                Button { model.place = min(model.past.count - 1, model.place + 1) } label: { Image(systemName: "chevron.right") }.disabled(model.place >= model.past.count - 1).accessibilityLabel("The moment after")
                VStack(alignment: .leading, spacing: 1) {
                    Text(Date(timeIntervalSince1970: step.moment.at), format: .dateTime.weekday().hour().minute().second()).font(Scale.small.weight(.semibold)).monospacedDigit()
                    Text(verbatim: step.happened).font(Scale.small).foregroundStyle(Palette.caption).lineLimit(1)
                }
                .frame(width: 200, alignment: .leading)
                Button("Back to now") { model.backToNow() }
            } else {
                Circle().fill(Palette.used).frame(width: 7, height: 7)
                Text("Now").font(Scale.small.weight(.semibold))
                Spacer()
                if model.isLoading { ProgressView().controlSize(.small) }
                Button("Look back") { Task { await model.lookBack() } }.disabled(model.isLoading || model.program?.graph == nil)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, Scale.block).frame(height: 38)
    }
}

private extension Simulation.Step {
    var happened: String {
        if let press = moment.press { return "pressed \(press.button)\(press.about.map { " for \($0)" } ?? "")\(frame.refused == nil ? "" : ", which did nothing")" }
        let words = moment.same.union(moment.replies.keys).sorted().map { "\($0) replied" } + moment.failures.keys.sorted().map { "\($0) could not be read" } + (moment.results.isEmpty ? [] : ["an action was answered"])
        return words.isEmpty ? "time passed" : words.joined(separator: ", ")
    }
}
