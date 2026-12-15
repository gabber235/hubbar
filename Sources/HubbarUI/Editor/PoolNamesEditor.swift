import HubbarCore
import SwiftUI

/// One pool's name and short name, kept once a field loses focus or Return is pressed.
struct PoolNameRow: View {
    let pool: Pool
    let rename: (Pool, String, String) -> Void
    @State private var name: String
    @State private var short: String
    @FocusState private var focused: Bool

    init(pool: Pool, rename: @escaping (Pool, String, String) -> Void) {
        self.pool = pool
        self.rename = rename
        _name = State(initialValue: pool.name)
        _short = State(initialValue: pool.short == Pool.initials(pool.name) ? "" : pool.short)
    }

    var body: some View {
        HStack(spacing: 12) {
            TextField("Name", text: $name, prompt: Text(pool.name))
                .labelsHidden()
            TextField("Short", text: $short, prompt: Text(Pool.initials(name)))
                .labelsHidden()
                .frame(width: 56)
                .onChange(of: short) { _, value in
                    if value.count > 3 { short = String(value.prefix(3)) }
                }
        }
        .focused($focused)
        .onSubmit(save)
        .onChange(of: focused) { _, now in
            if !now { save() }
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let letters = short.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            name = pool.name
            return
        }
        guard trimmed != pool.name || letters != (pool.short == Pool.initials(pool.name) ? "" : pool.short) else { return }
        rename(pool, trimmed, letters)
    }
}
