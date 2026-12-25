import SwiftUI

struct SavedFilterItems: View {
    let log: LogModel
    let savedFilters: SavedFilters
    let onSave: () -> Void

    var body: some View {
        ForEach(savedFilters.filters) { filter in
            Toggle(filter.name, isOn: Binding(
                get: { log.isApplying(filter) },
                set: { $0 ? log.apply(filter) : log.clearFilter() }
            ))
        }
        if !savedFilters.filters.isEmpty {
            Divider()
        }
        Button("Save Current Filter…", action: onSave)
            .disabled(!log.canSaveFilter)
        if !savedFilters.filters.isEmpty {
            Menu("Delete") {
                ForEach(savedFilters.filters) { filter in
                    Button(filter.name) { savedFilters.remove(filter) }
                }
            }
        }
    }
}

struct SavedFilterMenu: View {
    let log: LogModel
    let savedFilters: SavedFilters
    @State private var isNaming = false
    @State private var name = ""

    var body: some View {
        Menu("Filters", systemImage: "line.3.horizontal.decrease.circle") {
            SavedFilterItems(log: log, savedFilters: savedFilters) {
                name = log.suggestedFilterName
                isNaming = true
            }
        }
        .fixedSize()
        .help("Use or save a combination of levels, keyword and condition")
        .alert("Save Filter", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Save") { savedFilters.save(log.filterToSave(named: name)) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The levels, keyword and condition are saved. A saved filter with the same name is replaced.")
        }
    }
}
