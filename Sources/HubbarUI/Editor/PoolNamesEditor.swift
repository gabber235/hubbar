import HubbarCore
import SwiftUI

/// Each pool's name, and the one to three letters that stand for it in the menu bar. A change is
/// kept once the field loses focus or Return is pressed.
public struct PoolNamesEditor: View {
    let pools: [Pool]
    let rename: (Pool, String, String) -> Void

    public init(pools: [Pool], rename: @escaping (Pool, String, String) -> Void) {
        self.pools = pools
        self.rename = rename
    }

    public var body: some View {
        Form {
            Section {
                if pools.isEmpty {
                    Text("Budgets show up here once hubbar reaches the hub.").foregroundStyle(.secondary)
                }
                ForEach(pools) { pool in
                    PoolNameRow(pool: pool, rename: rename)
                }
            } header: {
                Text("Budgets")
            } footer: {
                Text("The short name stands for the budget where room is tight, like the menu bar. Leave it empty to use the name's first letters.")
            }
        }
        .formStyle(.grouped)
    }
}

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
