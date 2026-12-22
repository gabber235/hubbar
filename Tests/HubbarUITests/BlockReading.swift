@testable import HubbarCore
import HubbarSample
import HubbarStage
@testable import HubbarUI

@MainActor
extension Block {
    /// What the block's first metric says, about the first it is about.
    func reading(_ content: MenuContent, on surface: Surface = .menu) -> Reading? {
        content.entities(subject).first.flatMap { uses(on: surface).first?.readings(of: $0, content).first }
    }

    func reading(of entity: any BlockEntity) -> Reading? {
        uses(on: .menu).first?.readings(of: entity, Sample.small).first
    }

    func figure(_ content: MenuContent, on surface: Surface = .menu) -> Figure? {
        reading(content, on: surface).flatMap { uses(on: surface).first?.figure($0) }
    }

    func use(on surface: Surface) -> MetricUse { uses(on: surface)[0] }
}

@MainActor
func showsInBar(_ block: Block, _ content: MenuContent) -> Bool {
    BlockView.shows(block, content, on: .menuBar)
}
